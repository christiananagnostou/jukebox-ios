import AVFoundation
import CryptoKit
import Foundation

struct DownloadCollection: Identifiable, Codable, Sendable {
  enum Kind: String, Codable { case song, album, playlist }

  struct ID: Hashable, Codable, Sendable {
    let library: String
    let kind: Kind
    let item: String
    fileprivate var filename: String { digest([library, kind.rawValue, item]) + ".json" }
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
  var stem: String { digest([library, track]) }
}

private func digest(_ parts: [String]) -> String {
  let digits = Array("0123456789abcdef".utf8)
  var result: [UInt8] = []
  result.reserveCapacity(64)
  for byte in SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8)) {
    result.append(digits[Int(byte >> 4)])
    result.append(digits[Int(byte & 15)])
  }
  return String(decoding: result, as: UTF8.self)
}

struct DownloadAudio: Sendable {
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
  var audio: [DownloadKey: DownloadAudio] = [:]
  var jobs: [MusicDownloadJob] = []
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
  func downloadInventory(account: String) throws -> DownloadInventory {
    guard let folder = try downloadsDirectory(account),
      FileManager.default.fileExists(atPath: folder.path)
    else { return DownloadInventory() }
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
      options: [.skipsHiddenFiles])
    var inventory = DownloadInventory()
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
    for file in files {
      let parts = file.lastPathComponent.split(separator: ".")
      guard parts.count == 3, let key = keys[String(parts[0])],
        let bytes = Int64(parts[1]), (1...MediaDownload.maximumBytes).contains(bytes),
        SongExport.supportsFormat(String(parts[2]))
      else { continue }
      let audio = DownloadAudio(url: file, bytes: bytes)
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
    return inventory
  }

  func enqueueDownload(_ job: MusicDownloadJob, access: CatalogSnapshotAccess) throws {
    let directory = job.directory(in: try checkedDownloadDirectory(access))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let data = try JSONEncoder().encode(job)
    let marker = directory.appendingPathComponent("intent")
    #if os(iOS)
      try data.write(
        to: marker, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: marker, options: .atomic)
    #endif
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
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try folder.setResourceValues(attributes)
    try Task.checkCancellation()
    let destination = folder.appendingPathComponent(collection.id.filename)
    #if os(iOS)
      try data.write(
        to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: destination, options: .atomic)
    #endif
  }

  func installDownload(_ song: SongExport, key: DownloadKey, access: CatalogSnapshotAccess) throws
    -> DownloadAudio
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
    return DownloadAudio(url: url, bytes: Int64(size))
  }

  func localSource(_ audio: DownloadAudio, duration: Double, access: CatalogSnapshotAccess) throws
    -> MediaSource?
  {
    _ = try checkedDownloadDirectory(access)
    guard audio.available(refresh: true) else { return nil }
    return MediaSource(
      url: audio.url, quality: .original, preferPreciseTiming: true,
      serverDuration: duration > 0 ? duration : nil)
  }

  func removeDownload(
    _ id: DownloadCollection.ID, discarding audio: [DownloadAudio],
    covers: [MusicItem], access: CatalogSnapshotAccess
  ) throws {
    let folder = try checkedDownloadDirectory(access)
    let files = FileManager.default
    let metadata = folder.appendingPathComponent(id.filename)
    if files.fileExists(atPath: metadata.path) { try files.removeItem(at: metadata) }
    for file in audio
    where file.url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL {
      try? files.removeItem(at: file.url)
    }
    for track in covers {
      if let url = try? downloadCoverURL(track, access: access) { try? files.removeItem(at: url) }
    }
  }
}

extension LibraryStorage {
  private func downloadCoverURL(_ track: MusicItem, access: CatalogSnapshotAccess) throws -> URL? {
    guard let image = track.imageID else { return nil }
    let key = digest([image, track.imageTag ?? ""])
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
