import AVFoundation
import Foundation

struct DownloadCollection: Identifiable, Codable, Sendable {
  enum Kind: String, Codable { case song, album, playlist }

  struct ID: Hashable, Codable, Sendable {
    let library: String
    let kind: Kind
    let item: String
    fileprivate var filename: String { storageKey([library, kind.rawValue, item]) + ".json" }
  }

  let id: ID
  let title: String
  let tracks: [MusicItem]
  let saved: Date
  var valid: Bool {
    JellyfinID.valid(id.library) && JellyfinID.valid(id.item) && !tracks.isEmpty
      && (id.kind != .song || (tracks.count == 1 && tracks[0].id == id.item))
      && tracks.allSatisfy { $0.kind == "Audio" && JellyfinID.valid($0.id) }
  }
  func key(_ song: MusicItem) -> DownloadKey { DownloadKey(library: id.library, track: song.id) }
}

struct DownloadKey: Hashable, Sendable {
  let library: String
  let track: String
  var stem: String { storageKey([library, track]) }
}

struct DownloadedFile: Sendable {
  let url: URL
  let bytes: Int64

  func available(refresh: Bool = false) -> Bool {
    var path = url
    if refresh { path.removeAllCachedResourceValues() }
    guard let info = try? path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else {
      return false
    }
    return info.isRegularFile == true && info.fileSize.map(Int64.init) == bytes
  }
}

struct DownloadInventory: Sendable {
  var collections: [DownloadCollection] = []
  var audio: [DownloadKey: DownloadedFile] = [:]
  var jobs: [MusicDownloadJob] = []
  var books: [DownloadedBook] = []
  var blockedMusic: Set<DownloadCollection.ID>?
  var blockedBooks: Set<DownloadedBook.ID>?

  var isEmpty: Bool { collections.isEmpty && books.isEmpty }
}

struct MusicDownloadJob: Codable, Equatable, Sendable {
  let id: UUID
  let group: DownloadCollection.ID
  let started: Date

  init(_ group: DownloadCollection.ID) {
    id = UUID()
    self.group = group
    started = Date()
  }

  func directory(in downloads: URL) -> URL {
    downloads.appendingPathComponent(id.uuidString + ".job", isDirectory: true)
  }
}

enum DownloadError: Error, LocalizedError {
  case unsupported, missing, storage
  var errorDescription: String? {
    switch self {
    case .unsupported: "This audio format can’t be played offline on this device."
    case .missing: "This song isn’t on this device. Reconnect to download it again."
    case .storage: "Couldn’t save this download. Check the available storage on this device."
    }
  }
}

extension SongExport {
  func checkPlayable() async throws {
    let asset = AVURLAsset(url: url)
    do {
      guard try await asset.load(.isPlayable),
        try await !asset.loadTracks(withMediaType: .audio).isEmpty,
        try await asset.load(.duration).seconds > 0
      else { throw DownloadError.unsupported }
    } catch {
      try Task.checkCancellation()
      throw DownloadError.unsupported
    }
  }
}

extension LibraryStorage {
  enum DownloadManifest: String {
    case music = "revoked-music"
    case books = "revoked-books"

    static let byteLimit = 4_000_000
  }

  func revokedDownloads(_ manifest: DownloadManifest, account: String) throws -> Set<String> {
    let file = try readingDirectory(account).appendingPathComponent(manifest.rawValue)
    guard let data = try durableData(file, maximum: DownloadManifest.byteLimit) else { return [] }
    return try JSONDecoder().decode(Set<String>.self, from: data)
  }

  func saveRevocations(_ names: Set<String>, for manifest: DownloadManifest, account: String) throws {
    let directory = try readingDirectory(account)
    let data = try JSONEncoder().encode(names)
    guard data.count <= DownloadManifest.byteLimit else { throw DownloadError.storage }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try writeProtected(data, to: directory.appendingPathComponent(manifest.rawValue))
  }

  func recordRevocations(_ names: Set<String>, for manifest: DownloadManifest, account: String) throws
    -> Set<String>
  {
    let all = try revokedDownloads(manifest, account: account).union(names)
    try saveRevocations(all, for: manifest, account: account)
    return all
  }

  func revokeDownloads(_ ids: Set<DownloadCollection.ID>, access: CatalogSnapshotAccess) throws {
    let folder = try checkedDownloadDirectory(access)
    let names = Set(ids.map(\.filename))
    let recorded = try? recordRevocations(names, for: .music, account: access.account)
    let files = try downloadFiles(in: folder)
    var inventory = DownloadInventory()
    let remaining = try musicInventory(files, folder: folder, revoked: recorded ?? names, into: &inventory)
    if let recorded, remaining != recorded {
      try saveRevocations(remaining, for: .music, account: access.account)
    }
    guard remaining.isDisjoint(with: names) else { throw DownloadError.storage }
  }

  private func downloadFiles(in folder: URL) throws -> [URL] {
    do {
      return try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
        options: [.skipsHiddenFiles])
    } catch CocoaError.fileReadNoSuchFile { return [] }
  }

  func retryDownloadInventory(_ access: CatalogSnapshotAccess) throws -> DownloadInventory {
    _ = try checkedDownloadDirectory(access)
    return try downloadInventory(account: access.account)
  }

  func downloadInventory(account: String) throws -> DownloadInventory {
    guard let folder = try downloadsDirectory(account) else { return DownloadInventory() }
    let files = try downloadFiles(in: folder)
    var inventory = DownloadInventory()
    try bookInventory(files, account: account, into: &inventory)
    let revoked = try? revokedDownloads(.music, account: account)
    let remaining = try musicInventory(files, folder: folder, revoked: revoked, into: &inventory)
    if let revoked, remaining != revoked {
      try? saveRevocations(remaining, for: .music, account: account)
    }
    return inventory
  }

  private func musicInventory(
    _ files: [URL], folder: URL, revoked: Set<String>?, into inventory: inout DownloadInventory
  ) throws -> Set<String> {
    var keys: [String: DownloadKey] = [:]
    let decoder = JSONDecoder()
    for file in files where file.pathExtension == "json" {
      try Task.checkCancellation()
      guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
        info.isRegularFile == true, let size = info.fileSize, size <= Self.maxDownloadMetadata,
        let collection = try? decoder.decode(DownloadCollection.self, from: Data(contentsOf: file)),
        collection.valid, collection.id.filename == file.lastPathComponent
      else { continue }
      inventory.collections.append(collection)
      for song in collection.tracks {
        let key = collection.key(song)
        keys[key.stem] = key
      }
    }
    guard let revoked else {
      inventory.blockedMusic = Set(inventory.collections.map(\.id))
      inventory.collections.removeAll()
      return []
    }
    var candidates = [DownloadKey: [DownloadedFile]]()
    for file in files {
      let parts = file.lastPathComponent.split(separator: ".", omittingEmptySubsequences: false)
      guard parts.count == 3, let key = keys[String(parts[0])],
        let bytes = Int64(parts[1]), (1...MediaDownload.maximumBytes).contains(bytes),
        String(bytes) == parts[1], SongExport.supportsFormat(String(parts[2]))
      else { continue }
      let audio = DownloadedFile(url: file, bytes: bytes)
      if !revoked.isEmpty { candidates[key, default: []].append(audio) }
      if audio.available() { inventory.audio[key] = audio }
    }
    inventory.collections.sort { $0.saved > $1.saved }
    let groups = Set(inventory.collections.map(\.id))
    for directory in files where directory.pathExtension == "job" {
      let marker = directory.appendingPathComponent("intent")
      guard let data = try? Data(contentsOf: marker),
        let job = try? decoder.decode(MusicDownloadJob.self, from: data),
        directory.lastPathComponent == job.id.uuidString + ".job", groups.contains(job.group)
      else { continue }
      inventory.jobs.append(job)
    }
    inventory.jobs.sort { $0.started < $1.started }
    guard !revoked.isEmpty else { return [] }
    return try cleanRevokedMusic(revoked, from: &inventory, files: files, folder: folder, candidates: candidates)
  }

  private func cleanRevokedMusic(
    _ revoked: Set<String>, from inventory: inout DownloadInventory, files: [URL], folder: URL,
    candidates: [DownloadKey: [DownloadedFile]]
  ) throws -> Set<String> {
    let discarded = inventory.collections.filter { revoked.contains($0.id.filename) }
    inventory.collections.removeAll { revoked.contains($0.id.filename) }
    let kept = Set(inventory.collections.flatMap { $0.tracks.map($0.key) })
    let covers = Set(inventory.collections.lazy.flatMap(\.tracks).compactMap(\.downloadCoverKey))
    let jobs = Dictionary(grouping: inventory.jobs, by: \.group)
    inventory.jobs.removeAll { revoked.contains($0.group.filename) }
    var remaining = revoked.intersection(files.map(\.lastPathComponent))
    for group in discarded {
      try Task.checkCancellation()
      let keys = Set(group.tracks.map(group.key)).subtracting(kept)
      for key in keys { inventory.audio[key] = nil }
      let audio = keys.flatMap { candidates[$0] ?? [] }
      let images = Set(group.tracks.compactMap(\.downloadCoverKey)).subtracting(covers)
      do {
        for job in jobs[group.id] ?? [] { try removeIfPresent(job.directory(in: folder)) }
        try removeDownload(group.id, discarding: audio, coverKeys: images, folder: folder)
        remaining.remove(group.id.filename)
      } catch {}
    }
    return remaining
  }

  func enqueueDownload(_ job: MusicDownloadJob, access: CatalogSnapshotAccess) throws {
    let directory = job.directory(in: try checkedDownloadDirectory(access))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let data = try JSONEncoder().encode(job)
    let marker = directory.appendingPathComponent("intent")
    try writeProtected(data, to: marker)
  }

  func finishDownload(_ job: MusicDownloadJob, access: CatalogSnapshotAccess) throws {
    let directory = job.directory(in: try checkedDownloadDirectory(access))
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  private static let maxDownloadMetadata = 64 * 1024 * 1024

  func writeDownload(_ collection: DownloadCollection, access: CatalogSnapshotAccess) throws {
    var folder = try checkedDownloadDirectory(access)
    guard collection.valid else { throw ClientError.invalidResponse }
    let data = try JSONEncoder().encode(collection)
    guard data.count <= Self.maxDownloadMetadata else { throw DownloadError.storage }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if try revokedDownloads(.music, account: access.account).contains(collection.id.filename) {
      try revokeDownloads([collection.id], access: access)
      guard try !revokedDownloads(.music, account: access.account).contains(collection.id.filename)
      else { throw DownloadError.storage }
    }
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try folder.setResourceValues(attributes)
    try Task.checkCancellation()
    let destination = folder.appendingPathComponent(collection.id.filename)
    try writeProtected(data, to: destination)
  }

  func installDownload(_ song: SongExport, key: DownloadKey, access: CatalogSnapshotAccess) throws
    -> DownloadedFile
  {
    let folder = try checkedDownloadDirectory(access)
    let format = song.url.pathExtension.lowercased()
    guard SongExport.supportsFormat(format),
      let size = try song.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0
    else { throw ClientError.invalidResponse }
    try MediaDownload.checkLimit(Int64(size))
    let files = FileManager.default
    let url = folder.appendingPathComponent("\(key.stem).\(size).\(format)")
    #if os(iOS)
      try files.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: song.url.path)
    #endif
    if files.fileExists(atPath: url.path) {
      _ = try files.replaceItemAt(url, withItemAt: song.url)
    } else {
      try files.moveItem(at: song.url, to: url)
    }
    return DownloadedFile(url: url, bytes: Int64(size))
  }

  func localSource(_ audio: DownloadedFile, duration: Double, access: CatalogSnapshotAccess) throws
    -> MediaSource?
  {
    _ = try checkedDownloadDirectory(access)
    guard audio.available(refresh: true) else { return nil }
    return MediaSource(
      url: audio.url, quality: .original, preferPreciseTiming: true,
      serverDuration: duration > 0 ? duration : nil)
  }

  func removeDownload(
    _ id: DownloadCollection.ID, discarding audio: [DownloadedFile],
    covers: [MusicItem], access: CatalogSnapshotAccess
  ) throws {
    let folder = try checkedDownloadDirectory(access)
    try removeDownload(id, discarding: audio, coverKeys: Set(covers.compactMap(\.downloadCoverKey)), folder: folder)
  }

  private func removeIfPresent(_ url: URL) throws {
    do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
  }

  private func removeDownload(
    _ id: DownloadCollection.ID, discarding audio: [DownloadedFile], coverKeys: Set<String>, folder: URL
  ) throws {
    for file in audio
    where file.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
      do {
        guard try file.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw DownloadError.storage }
        try removeIfPresent(file.url)
      } catch CocoaError.fileReadNoSuchFile {}
    }
    for key in coverKeys { try removeIfPresent(folder.appendingPathComponent(key + ".cover")) }
    try removeIfPresent(folder.appendingPathComponent(id.filename))
  }
}

extension MusicItem {
  var downloadCoverKey: String? { imageID.map { storageKey([$0, imageTag ?? ""]) } }
}

extension LibraryStorage {
  private func downloadCoverURL(_ track: MusicItem, access: CatalogSnapshotAccess) throws -> URL? {
    guard let key = track.downloadCoverKey else { return nil }
    return try checkedDownloadDirectory(access).appendingPathComponent(key + ".cover")
  }

  func downloadCover(_ track: MusicItem, access: CatalogSnapshotAccess) throws -> Data? {
    guard let url = try downloadCoverURL(track, access: access) else { return nil }
    return try? Data(contentsOf: url)
  }

  func saveDownloadCover(_ data: Data, track: MusicItem, access: CatalogSnapshotAccess) throws {
    guard let url = try downloadCoverURL(track, access: access),
      !FileManager.default.fileExists(atPath: url.path),
      let thumbnail = MusicCoverThumbnail.make(data)
    else { return }
    try thumbnail.write(to: url, options: .atomic)
  }
}
