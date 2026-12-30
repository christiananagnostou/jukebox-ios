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
  private let transfers: MusicTransferSession?
  @ObservationIgnored private var jobs: [ID: MusicDownloadJob] = [:]
  @ObservationIgnored private var registering = Set<UUID>()
  @ObservationIgnored private var interrupted: [MusicDownloadJob]
  private let expired: @MainActor () -> Void
  private let admitted: @MainActor (String) -> Bool
  private let cover: @MainActor (MusicItem, String) -> Data?
  private(set) var collections: [DownloadCollection]
  private(set) var bytes: Int64
  private(set) var activity: [ID: Activity] = [:]
  private(set) var completed: [ID: Int] = [:]
  private(set) var failureID = UUID()
  private(set) var failure: String? {
    didSet { failureID = UUID() }
  }
  private var audio: [DownloadKey: DownloadedFile]
  @ObservationIgnored private var references: [DownloadKey: [ID: Int]] = [:]
  @ObservationIgnored private var totals: [ID: Int] = [:]
  @ObservationIgnored private var pending: [ID] = []
  @ObservationIgnored private var pendingRevocations = Set<ID>()
  @ObservationIgnored private var revoking = Set<ID>()
  private var blocked: Set<ID>?
  @ObservationIgnored private var retry: UUID?
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var active: ID?
  @ObservationIgnored private var pendingCovers: [ID: [MusicItem]] = [:]
  @ObservationIgnored private var coverWorker: (id: ID, task: Task<Void, Never>)?
  @ObservationIgnored private var retired = false

  #if DEBUG
    var workerForCheck: Task<Void, Never>? { worker }
    var coversPendingForCheck: Bool { coverWorker != nil || !pendingCovers.isEmpty }
    var revokingForCheck: Bool { !revoking.isEmpty || retry != nil }
  #endif

  init(
    inventory: DownloadInventory, access: CatalogSnapshotAccess,
    service: (any OriginalSongDownloading)?, transfers: MusicTransferSession? = nil,
    admitted: @escaping @MainActor (String) -> Bool,
    cover: @escaping @MainActor (MusicItem, String) -> Data?,
    expired: @escaping @MainActor () -> Void
  ) {
    self.access = access
    self.service = service
    self.transfers = service == nil || service is any SongDownloadRequests ? transfers : nil
    blocked = inventory.blockedMusic
    interrupted = inventory.jobs
    self.expired = expired
    self.admitted = admitted
    self.cover = cover
    collections = inventory.collections
    audio = inventory.audio
    bytes = inventory.audio.values.reduce(0) { $0 + $1.bytes }
    for group in collections { register(group) }
  }

  var canDownload: Bool { !retired && blocked == nil && service != nil }
  var songCount: Int { audio.count }
  func clearFailure() { failure = nil }

  func offlineCatalog(hasBooks: Bool = false) -> OfflineCatalog? {
    guard !retired, hasBooks || !collections.isEmpty, worker == nil else { return nil }
    cancelAllCovers()
    service = nil
    return OfflineCatalog(collections)
  }

  func reconnect(_ service: any OriginalSongDownloading, libraries: Set<String>) {
    guard !retired, self.service == nil else { return }
    self.service = service
    retainLibraries(libraries)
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
    guard canDownload, admitted(id.library), activity[id] == nil, !pendingRevocations.contains(id),
      group.valid else { return }
    if worker == nil { transfers?.prepare() }
    activity[id] = .queued
    Task {
      defer { if worker == nil && pending.isEmpty { transfers?.checkpoint() } }
      do {
        guard activity[id] != nil else { return }
        try await access.storage.writeDownload(group, access: access)
        guard !retired, activity[id] != nil else { return }
        let wasPaused = activity[id] == .paused
        collections.insert(group, at: 0)
        register(group)
        if !admitted(id.library) {
          await remove(id)
        } else if !wasPaused {
          if activity[id] == .ready {
            enqueueCovers(for: id)
          } else {
            resume(id)
          }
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
      if let transfers {
        if worker == nil { transfers.prepare() }
        let job = MusicDownloadJob(id)
        jobs[id] = job
        registering.insert(job.id)
        Task {
          do {
            try await access.storage.enqueueDownload(job, access: access)
            guard jobs[id] == job else {
              try? await access.storage.finishDownload(job, access: access)
              return
            }
          } catch {
            guard jobs[id] == job else { return }
            pending.removeAll { $0 == id }
            jobs[id] = nil
            let message = Self.describe(error)
            activity[id] = .failed(message)
            failure = message
          }
          registering.remove(job.id)
          startNext()
        }
        return
      }
      startNext()
    default: break
    }
  }

  func pause(_ id: ID) {
    guard activity[id] == .queued || activity[id] == .downloading else { return }
    pending.removeAll { $0 == id }
    if active == id { worker?.cancel() }
    cancelCovers(for: id)
    finishJob(id)
    activity[id] = .paused
    startNext()
  }

  private func finishJob(_ id: ID) {
    guard let job = jobs.removeValue(forKey: id) else { return }
    transfers?.cancel(job.id)
    registering.remove(job.id)
    Task { [access] in try? await access.storage.finishDownload(job, access: access) }
  }

  private func startNext() {
    guard !retired, worker == nil, let service else { return }
    while let id = pending.first {
      if let job = jobs[id], registering.contains(job.id) { return }
      pending.removeFirst()
      guard activity[id] == .queued else {
        finishJob(id)
        continue
      }
      guard let group = collections.first(where: { $0.id == id }), admitted(id.library) else {
        finishJob(id)
        activity[id] = .paused
        continue
      }
      start(group, using: service)
      break
    }
    if worker == nil { transfers?.checkpoint() }
  }

  private func start(_ group: DownloadCollection, using service: any OriginalSongDownloading) {
    let id = group.id
    active = id
    activity[id] = .downloading
    let job = jobs[id]
    worker = Task(priority: .utility) {
      defer {
        if jobs[id] == job { finishJob(id) }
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
    let occurrences = Dictionary(grouping: group.tracks.indices) { group.tracks[$0].id }
    var versions = Set<String>()
    func enqueueAvailableCovers(_ song: String) {
      for index in occurrences[song] ?? [] {
        let track = group.tracks[index]
        guard let key = track.downloadCoverKey, versions.insert(key).inserted else { continue }
        enqueueCovers(for: group.id, tracks: [track])
      }
    }
    var missing = [MusicItem]()
    for index in group.tracks.indices {
      let track = group.tracks[index]
      guard occurrences[track.id]?.first == index else { continue }
      if contains(track, library: library) { enqueueAvailableCovers(track.id) }
      else { missing.append(track) }
    }
    var skipped: Error?
    let size = transfers?.batchSize ?? 40
    for offset in stride(from: 0, to: missing.count, by: size) {
      try Task.checkCancellation()
      let batch = missing[offset...].prefix(size)
      let verified = try await api.catalog(
        CatalogQuery(library: library, category: .songs, ids: batch.map(\.id)))
      let allowed = Set(verified.filter { $0.kind == "Audio" }.map(\.id))
      let tracks = batch.filter { allowed.contains($0.id) }
      if tracks.count != batch.count { skipped = ClientError.forbidden }
      if tracks.isEmpty { continue }
      if let transfers, let job = jobs[group.id], let provider = api as? any SongDownloadRequests {
        var requests: [(MusicItem, URLRequest)] = []
        for track in tracks {
          try Task.checkCancellation()
          requests.append((track, try await provider.originalSongRequest(track)))
        }
        guard admitted(library) else { throw CancellationError() }
        let delivery = try await transfers.begin(
          job: job, account: access.account, requests: requests)
        defer { transfers.cancel(job.id) }
        for await (track, result) in delivery.deliveries {
          try await accept(track) { try SongExport(staged: result.get()) }
        }
        try Task.checkCancellation()
      } else {
        for track in tracks {
          try await accept(track) { try await api.downloadOriginal(track) }
        }
      }
    }
    if let skipped { throw skipped }
    if activity[group.id] == .downloading { activity[group.id] = .paused }

    func accept(_ track: MusicItem, load: @MainActor () async throws -> SongExport) async throws {
      try Task.checkCancellation()
      guard admitted(library) else { throw CancellationError() }
      let key = group.key(track)
      let song: SongExport
      do {
        song = try await load()
        try Task.checkCancellation()
        try await song.checkPlayable()
      } catch DownloadError.unsupported, ClientError.invalidResponse {
        skipped = DownloadError.unsupported
        return
      } catch URLError.dataLengthExceedsMaximum {
        skipped = URLError(.dataLengthExceedsMaximum)
        return
      }
      try Task.checkCancellation()
      guard admitted(library) else { throw CancellationError() }
      let file = try await access.storage.installDownload(song, key: key, access: access)
      guard !retired, references[key] != nil else { return }
      audio[key] = file
      bytes += file.bytes
      if !Task.isCancelled { enqueueAvailableCovers(track.id) }
      for (id, count) in references[key] ?? [:] {
        completed[id, default: 0] += count
        if completed[id] == totals[id],
          activity[id] != .removing
        {
          if id != group.id, activity[id] == .queued { enqueueCovers(for: id) }
          activity[id] = .ready
        }
      }
    }
  }

  private func enqueueCovers(for id: ID, tracks: [MusicItem]? = nil) {
    guard !retired, activity[id] != .removing, admitted(id.library),
      let tracks = tracks ?? collections.first(where: { $0.id == id })?.tracks
    else { return }
    pendingCovers[id, default: []].append(contentsOf: tracks)
    startNextCovers()
  }

  private func startNextCovers() {
    guard !retired, coverWorker == nil, let service, let (id, tracks) = pendingCovers.first else { return }
    pendingCovers[id] = nil
    let task = Task(priority: .utility) {
      defer {
        coverWorker = nil
        startNextCovers()
      }
      var seen = Set<String>()
      for track in tracks {
        guard !Task.isCancelled, admitted(id.library) else { return }
        guard contains(track, library: id.library), let key = track.downloadCoverKey,
          seen.insert(key).inserted
        else { continue }
        await saveCover(track, library: id.library, using: service)
      }
    }
    coverWorker = (id, task)
  }

  private func cancelCovers(for id: ID) {
    pendingCovers[id] = nil
    if coverWorker?.id == id { coverWorker?.task.cancel() }
  }

  private func cancelAllCovers() {
    pendingCovers.removeAll()
    coverWorker?.task.cancel()
  }

  private func saveCover(
    _ track: MusicItem, library: String, using api: any OriginalSongDownloading
  ) async {
    guard (try? await access.storage.downloadCover(track, access: access)) == nil,
      !Task.isCancelled, admitted(library) else { return }
    var data = cover(track, library)
    if data == nil { data = try? await api.artwork(item: track) }
    guard let data, !Task.isCancelled, admitted(library) else { return }
    try? await access.storage.saveDownloadCover(data, track: track, access: access)
  }

  func remove(_ id: ID) async {
    guard !retired, activity[id] != .removing,
      let group = collections.first(where: { $0.id == id })
    else { return }
    pause(id)
    cancelCovers(for: id)
    let previous = activity[id]
    activity[id] = .removing
    if active == id { await worker?.value }
    guard !retired, activity[id] == .removing else { return }
    let keys = Set(group.tracks.map(group.key))
    let discard = keys.filter { key in
      references[key]?.keys.allSatisfy { activity[$0] == .removing } == true
    }
    var images = Set(
      collections.lazy.filter { self.activity[$0.id] != .removing }
        .flatMap(\.tracks).compactMap(\.downloadCoverKey))
    let covers = group.tracks.filter { track in
      guard let key = track.downloadCoverKey else { return false }
      return images.insert(key).inserted
    }
    do {
      let stopped = interrupted.filter { $0.group == id }
      transfers?.cancelDetached(Set(stopped.map(\.id)))
      for job in stopped {
        try await access.storage.finishDownload(job, access: access)
      }
      interrupted.removeAll { $0.group == id }
      guard activity[id] == .removing else { return }
      try await access.storage.removeDownload(
        id, discarding: discard.compactMap { audio[$0] }, covers: covers, access: access)
      guard activity[id] == .removing else { return }
      forgetCollection(group)
      for key in discard { forgetAudio(key) }
    } catch {
      guard activity[id] == .removing else { return }
      activity[id] = previous
      failure = Self.describe(error)
      for key in discard {
        guard let file = audio[key] else { continue }
        do {
          let source = try await access.storage.localSource(file, duration: 0, access: access)
          if source == nil, audio[key]?.url == file.url { forgetAudio(key) }
        } catch { break }
      }
    }
  }

  private func forgetCollection(_ group: DownloadCollection) {
    let id = group.id
    for key in Set(group.tracks.map(group.key)) {
      references[key]?[id] = nil
      if references[key]?.isEmpty == true {
        references[key] = nil
        forgetAudio(key)
      }
    }
    collections.removeAll { $0.id == id }
    completed[id] = nil
    totals[id] = nil
    activity[id] = nil
  }

  func retainLibraries(_ libraries: Set<String>) {
    guard !retired else { return }
    if let blocked {
      guard service != nil else { return }
      pendingRevocations.formUnion(blocked.filter { !libraries.contains($0.library) })
      let token = UUID()
      retry = token
      Task {
        guard retry == token else { return }
        defer { if retry == token { retry = nil } }
        do {
          var recovered = try? await access.storage.retryDownloadInventory(access)
          guard !retired, retry == token else { return }
          if let recovered {
            let visible = recovered.blockedMusic ?? Set(recovered.collections.map(\.id))
            pendingRevocations.formUnion(visible.filter { !libraries.contains($0.library) })
          }
          if !pendingRevocations.isEmpty {
            try await access.storage.revokeDownloads(pendingRevocations, access: access)
            recovered = try await access.storage.retryDownloadInventory(access)
            guard !retired, retry == token else { return }
            pendingRevocations.removeAll()
          }
          guard let inventory = recovered, inventory.blockedMusic == nil else { throw DownloadError.storage }
          self.blocked = nil
          collections = inventory.collections
          audio = inventory.audio
          bytes = audio.values.reduce(0) { $0 + $1.bytes }
          interrupted = inventory.jobs
          for group in collections { register(group) }
          failure = nil
          retainLibraries(libraries)
        } catch {
          if !retired, retry == token { failure = "Couldn’t open offline music. Refresh to try again." }
        }
      }
      return
    }
    if service != nil, let transfers, !interrupted.isEmpty {
      var stopped = Set<UUID>()
      for job in interrupted {
        let id = job.group
        if libraries.contains(id.library), activity[id] == .paused, jobs[id] == nil {
          jobs[id] = job
          activity[id] = .queued
          pending.append(id)
        } else {
          stopped.insert(job.id)
          Task { [access] in try? await access.storage.finishDownload(job, access: access) }
        }
      }
      interrupted = []
      transfers.cancelDetached(stopped)
      startNext()
    }
    let removed = Set(activity.keys.filter { !libraries.contains($0.library) })
    pendingRevocations.formUnion(removed)
    let revoked = pendingRevocations.subtracting(revoking)
    guard !revoked.isEmpty else { return }
    revoking.formUnion(revoked)
    for id in removed {
      cancelCovers(for: id)
      pause(id)
      activity[id] = nil
    }
    for group in collections where removed.contains(group.id) { forgetCollection(group) }
    Task {
      defer { revoking.subtract(revoked) }
      do {
        try await access.storage.revokeDownloads(revoked, access: access)
        pendingRevocations.subtract(revoked)
      } catch {
        if !retired { failure = "Couldn’t remove all offline music. Refresh to try again." }
      }
    }
  }

  func retire() {
    retired = true
    cancelAllCovers()
    pending.removeAll()
    worker?.cancel()
    transfers?.cancelDetached(Set(interrupted.map(\.id) + jobs.values.map(\.id)))
    for id in Array(jobs.keys) { finishJob(id) }
    transfers?.checkpoint()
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

  init(restoring previous: Self, membershipRevision: UUID) {
    saved = previous.saved
    indices = previous.indices
    playable = QueueState(restoring: previous.playable, membershipRevision: membershipRevision)
  }

  func checkpoint(_ current: QueueState, playing: Bool = false) -> QueueState {
    guard current.membershipRevision == playable.membershipRevision else { return current }
    var result = saved
    let untouched =
      !playing && playable.current?.id != saved.current?.id
      && current.index == playable.index && current.position == playable.position
    if !untouched, indices.indices.contains(current.index) {
      result.index = indices[current.index]
      result.position = current.position
    }
    result.quality = current.quality
    return result
  }
}
