import Foundation
import Observation

@MainActor @Observable final class MusicDownloads {
  typealias ID = DownloadCollection.ID
  enum Activity: Equatable {
    case queued, downloading, paused
    case failed(String)
    case ready, removing
  }

  private let access: CatalogSnapshotAccess
  private var service: (any OriginalSongDownloading)?
  private let expired: @MainActor () -> Void
  private let admitted: @MainActor (String) -> Bool
  private let cover: @MainActor (MusicItem, String) -> Data?
  private(set) var collections: [DownloadCollection]
  private(set) var bytes: Int64
  private(set) var activity: [ID: Activity] = [:]
  private(set) var completed: [ID: Int] = [:]
  private(set) var failure: String?
  private var audio: [DownloadKey: DownloadAudio]
  @ObservationIgnored private var references: [DownloadKey: [ID: Int]] = [:]
  @ObservationIgnored private var totals: [ID: Int] = [:]
  @ObservationIgnored private var pending: [ID] = []
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var active: ID?
  @ObservationIgnored private var retired = false

  init(
    inventory: DownloadInventory, access: CatalogSnapshotAccess,
    service: (any OriginalSongDownloading)?, admitted: @escaping @MainActor (String) -> Bool,
    cover: @escaping @MainActor (MusicItem, String) -> Data?,
    expired: @escaping @MainActor () -> Void
  ) {
    self.access = access
    self.service = service
    self.expired = expired
    self.admitted = admitted
    self.cover = cover
    collections = inventory.collections
    audio = inventory.audio
    bytes = inventory.audio.values.reduce(0) { $0 + $1.bytes }
    for group in collections { register(group) }
  }

  var canDownload: Bool { !retired && service != nil }
  var songCount: Int { audio.count }
  func clearFailure() { failure = nil }

  func offlineCatalog() -> OfflineCatalog? {
    guard !retired, !collections.isEmpty, worker == nil else { return nil }
    service = nil
    return OfflineCatalog(collections)
  }

  private func register(_ group: DownloadCollection) {
    var count = 0
    totals[group.id] = group.tracks.count
    for track in group.tracks {
      let key = group.key(track)
      references[key, default: [:]][group.id, default: 0] += 1
      if audio[key] != nil { count += 1 }
    }
    completed[group.id] = count
    activity[group.id] = count == group.tracks.count ? .ready : .paused
  }

  func contains(_ track: MusicItem, library: String) -> Bool {
    audio[DownloadKey(library: library, track: track.id)] != nil
  }

  func playable(_ id: ID, startAt index: Int?) -> (songs: [MusicItem], start: Int)? {
    guard !retired, admitted(id.library), activity[id] != .removing,
      let group = collections.first(where: { $0.id == id })
    else { return nil }
    if id.kind == .song {
      let singles = collections.compactMap { item -> MusicItem? in
        guard item.id.kind == .song, item.id.library == id.library,
          activity[item.id] == .ready
        else { return nil }
        return item.tracks.first
      }
      guard let offset = singles.firstIndex(where: { $0.id == id.item }) else { return nil }
      return (singles, offset)
    }
    if let index {
      guard group.tracks.indices.contains(index), contains(group.tracks[index], library: id.library)
      else { return nil }
    }
    if activity[id] == .ready { return (group.tracks, index ?? 0) }
    var start = 0
    var songs: [MusicItem] = []
    for (position, song) in group.tracks.enumerated() where contains(song, library: id.library) {
      if position == index { start = songs.count }
      songs.append(song)
    }
    return songs.isEmpty ? nil : (songs, start)
  }

  func source(_ track: MusicItem, library: String) async throws -> MediaSource? {
    let key = DownloadKey(library: library, track: track.id)
    guard let file = audio[key] else { return nil }
    let source = try await access.storage.localSource(
      file, duration: track.duration, access: access)
    try Task.checkCancellation()
    guard !retired, admitted(library), audio[key]?.url == file.url else { return nil }
    if source == nil { forgetAudio(key) }
    return source
  }

  private func forgetAudio(_ key: DownloadKey) {
    guard let file = audio.removeValue(forKey: key) else { return }
    bytes -= file.bytes
    for (id, count) in references[key] ?? [:] {
      completed[id, default: 0] -= count
      if activity[id] == .ready { activity[id] = .paused }
    }
  }

  func add(_ group: DownloadCollection) {
    let id = group.id
    guard canDownload, admitted(id.library), activity[id] == nil, group.valid else { return }
    activity[id] = .queued
    Task {
      do {
        try await access.storage.writeDownload(group, access: access)
        guard !retired else { return }
        let wasPaused = activity[id] == .paused
        collections.insert(group, at: 0)
        register(group)
        if !admitted(id.library) {
          await remove(id)
        } else if !wasPaused {
          resume(id)
        }
      } catch {
        activity[id] = nil
        if !retired { failure = Self.describe(error) }
      }
    }
  }

  func resume(_ id: ID) {
    guard canDownload, admitted(id.library), totals[id] != nil, let state = activity[id] else {
      return
    }
    switch state {
    case .paused, .failed:
      failure = nil
      activity[id] = .queued
      pending.append(id)
      startNext()
    default: break
    }
  }

  func pause(_ id: ID) {
    guard activity[id] == .queued || activity[id] == .downloading else { return }
    pending.removeAll { $0 == id }
    if active == id { worker?.cancel() }
    activity[id] = .paused
  }

  private func startNext() {
    guard !retired, worker == nil, let service else { return }
    while let id = pending.first {
      pending.removeFirst()
      guard activity[id] == .queued else { continue }
      guard let group = collections.first(where: { $0.id == id }), admitted(id.library) else {
        activity[id] = .paused
        continue
      }
      start(group, using: service)
      break
    }
  }

  private func start(_ group: DownloadCollection, using service: any OriginalSongDownloading) {
    let id = group.id
    active = id
    activity[id] = .downloading
    worker = Task(priority: .utility) {
      defer {
        active = nil
        worker = nil
        startNext()
      }
      do {
        try await transfer(group, using: service)
      } catch {
        guard !retired, activity[id] == .downloading else { return }
        if error as? ClientError == .unauthorized {
          retire()
          expired()
          return
        }
        let message = Self.describe(error)
        activity[id] = .failed(message)
        failure = message
      }
    }
  }

  private func transfer(_ group: DownloadCollection, using api: any OriginalSongDownloading)
    async throws
  {
    let library = group.id.library
    var seen = Set<String>()
    let missing = group.tracks.filter {
      seen.insert($0.id).inserted && !contains($0, library: library)
    }
    var covers = Set<String>()
    var skipped: Error?
    for offset in stride(from: 0, to: missing.count, by: 40) {
      try Task.checkCancellation()
      let batch = missing[offset...].prefix(40)
      let verified = try await api.catalog(
        CatalogQuery(library: library, category: .songs, ids: batch.map(\.id)))
      let allowed = Set(verified.filter { $0.kind == "Audio" }.map(\.id))
      for track in batch {
        try Task.checkCancellation()
        guard admitted(library) else { throw CancellationError() }
        guard allowed.contains(track.id) else {
          skipped = ClientError.forbidden
          continue
        }
        let key = group.key(track)
        let song: SongExport
        do {
          song = try await api.downloadOriginal(track)
          try Task.checkCancellation()
          try await song.checkPlayable()
        } catch DownloadError.unsupported, ClientError.invalidResponse {
          skipped = DownloadError.unsupported
          continue
        } catch URLError.dataLengthExceedsMaximum {
          skipped = URLError(.dataLengthExceedsMaximum)
          continue
        }
        try Task.checkCancellation()
        guard admitted(library) else { throw CancellationError() }
        let file = try await access.storage.installDownload(song, key: key, access: access)
        guard !retired else { return }
        audio[key] = file
        bytes += file.bytes
        for (id, count) in references[key] ?? [:] {
          completed[id, default: 0] += count
          if completed[id] == totals[id],
            activity[id] != .removing
          {
            activity[id] = .ready
          }
        }
        if let image = track.imageID, covers.insert(image).inserted {
          try Task.checkCancellation()
          if let cached = cover(track, library) {
            try? await access.storage.saveDownloadCover(cached, track: track, access: access)
          } else if let bytes = try? await api.artwork(item: track) {
            try? await access.storage.saveDownloadCover(bytes, track: track, access: access)
          }
        }
      }
    }
    if let skipped { throw skipped }
    if activity[group.id] == .downloading { activity[group.id] = .paused }
  }

  func remove(_ id: ID) async {
    guard !retired, activity[id] != .removing,
      let group = collections.first(where: { $0.id == id })
    else { return }
    pause(id)
    let previous = activity[id]
    activity[id] = .removing
    if active == id { await worker?.value }
    guard !retired else { return }
    let keys = Set(group.tracks.map(group.key))
    let discard = keys.filter { key in
      references[key]?.keys.allSatisfy { activity[$0] == .removing } == true
    }
    var images = Set(
      collections.lazy.filter { self.activity[$0.id] != .removing }
        .flatMap(\.tracks).compactMap(\.imageID))
    let covers = group.tracks.filter { track in
      guard let image = track.imageID else { return false }
      return images.insert(image).inserted
    }
    do {
      try await access.storage.removeDownload(
        id, discarding: discard.compactMap { audio[$0] }, covers: covers, access: access)
      for key in keys {
        references[key]?[id] = nil
        if references[key]?.isEmpty == true { references[key] = nil }
      }
      for key in discard { forgetAudio(key) }
      collections.removeAll { $0.id == id }
      completed[id] = nil
      totals[id] = nil
      activity[id] = nil
    } catch {
      activity[id] = previous
      failure = Self.describe(error)
    }
  }

  func retainLibraries(_ libraries: Set<String>) {
    for group in collections where !libraries.contains(group.id.library) {
      pause(group.id)
      Task { await remove(group.id) }
    }
  }

  func retire() {
    retired = true
    pending.removeAll()
    worker?.cancel()
  }

  private static func describe(_ error: Error) -> String {
    switch error {
    case ClientError.forbidden: "Check download permission and song access on your server."
    case let problem as DownloadError: problem.localizedDescription
    case URLError.dataLengthExceedsMaximum: "A song exceeds the 512 MB download limit."
    case is URLError, ClientError.unavailable: "Connection lost. Resume in Library → Downloads."
    default: "Download interrupted. Check device storage and resume in Library → Downloads."
    }
  }
}

struct OfflineCatalog: MusicCatalogServing {
  let libraries: [MusicLibrary]

  init(_ collections: [DownloadCollection]) {
    libraries = Set(collections.map(\.id.library)).sorted().map {
      MusicLibrary(id: $0, title: "Downloads")
    }
  }

  static func allowsFallback(_ error: Error) -> Bool {
    if let client = error as? ClientError {
      return [.unavailable, .serverNameNotFound].contains(client)
    }
    if case PlaybackProblem.httpStatus(let code) = error { return (500...599).contains(code) }
    guard let url = error as? URLError else { return false }
    return [
      .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost,
      .dnsLookupFailed, .timedOut, .dataNotAllowed, .internationalRoamingOff,
    ].contains(url.code)
  }

  func musicLibraries(refresh: Bool) -> [MusicLibrary] { libraries }
  func artwork(item: MusicItem) -> Data? { nil }
  func verifyIdentity() throws { throw ClientError.unavailable }
  func validate(ids: [String]) throws -> [MusicItem] { throw ClientError.unavailable }
  func catalog(_ query: CatalogQuery) throws -> [MusicItem] { throw ClientError.unavailable }
  func albumTracks(library: String, album: String) throws -> [MusicItem] {
    throw ClientError.unavailable
  }
  func media(
    library: String, trackID: String, quality: StreamQuality,
    isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) throws -> MediaSource { throw DownloadError.missing }
}

struct OfflineQueue {
  private let saved: QueueState
  private let indices: [Int]
  let playable: QueueState

  init(_ queue: QueueState, available: (QueueEntry) -> Bool) {
    saved = queue
    var kept = [Int]()
    var unavailable = Set<UUID>()
    for (index, entry) in queue.entries.enumerated() {
      if available(entry) { kept.append(index) } else { unavailable.insert(entry.id) }
    }
    indices = kept
    var value = queue
    if !unavailable.isEmpty { value.remove(unavailable) }
    playable = value
  }

  func checkpoint(_ current: QueueState) -> QueueState {
    guard current.membershipRevision == playable.membershipRevision else { return current }
    var result = saved
    let untouched =
      playable.current?.id != saved.current?.id
      && current.index == playable.index && current.position == playable.position
    if !untouched, indices.indices.contains(current.index) {
      result.index = indices[current.index]
      result.position = current.position
    }
    result.quality = current.quality
    return result
  }
}
