import Foundation
import Synchronization

protocol OriginalSongDownloading: MusicCatalogServing {
  func downloadOriginal(_ track: MusicItem) async throws -> SongExport
}

protocol SongDownloadRequests: OriginalSongDownloading {
  func originalSongRequest(_ track: MusicItem) async throws -> URLRequest
}

extension JellyfinClient: SongDownloadRequests {
  func originalSongRequest(_ track: MusicItem) throws -> URLRequest {
    guard track.kind == "Audio", JellyfinID.valid(track.id) else { throw ClientError.invalidResponse }
    return try authorizedRequest("Items/\(track.id)/Download")
  }

  func downloadOriginal(_ track: MusicItem) async throws -> SongExport {
    try await MediaDownload.fetch(originalSongRequest(track)) { url, response in
      let format = try SongExport.format(response)
      return try SongExport(track, source: url, format: format, copy: false)
    }
  }
}

extension FixtureCatalog: OriginalSongDownloading {
  func downloadOriginal(_ track: MusicItem) async throws -> SongExport {
    try Task.checkCancellation()
    guard source.isFileURL, track.kind == "Audio",
      CatalogFixtures.song(track.id, longAlbum: longAlbum) != nil
    else { throw ClientError.forbidden }
    try MediaDownload.checkSize(source)
    return try SongExport(track, source: source, format: source.pathExtension.lowercased(), copy: true)
  }
}

final class SongExport: Identifiable, Sendable {
  let id = UUID()
  let url: URL
  private let temporaryDirectory: URL?

  private static let audioTypes = [
    "mp3": ["audio/mpeg", "audio/mp3", "audio/x-mp3"],
    "flac": ["audio/flac", "audio/x-flac"],
    "wav": ["audio/wav", "audio/wave", "audio/x-wav", "audio/vnd.wave"],
    "m4a": ["audio/mp4", "audio/m4a", "audio/x-m4a"],
    "aac": ["audio/aac", "audio/x-aac"],
    "aiff": ["audio/aiff", "audio/x-aiff"],
    "ogg": ["audio/ogg", "application/ogg"],
    "opus": ["audio/opus", "audio/ogg"],
    "wma": ["audio/x-ms-wma"],
  ]

  static func supportsFormat(_ suffix: String) -> Bool { audioTypes[suffix] != nil }

  static func format(_ response: HTTPURLResponse) throws -> String {
    let type = response.mimeType?.lowercased() ?? ""
    if response.value(forHTTPHeaderField: "Content-Disposition") != nil,
      let suffix = (response.suggestedFilename as NSString?)?.pathExtension.lowercased(),
      !suffix.isEmpty
    {
      guard let allowed = audioTypes[suffix],
        type == "application/octet-stream" || allowed.contains(type)
      else { throw ClientError.invalidResponse }
      return suffix
    }
    if type == "audio/ogg" { return "ogg" }
    guard let format = audioTypes.first(where: { $0.value.contains(type) })?.key else {
      throw ClientError.invalidResponse
    }
    return format
  }

  private static func filename(_ item: MusicItem) -> String {
    let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
    let parts = [item.artist, item.title].compactMap { text -> String? in
      let clean = text.components(separatedBy: forbidden).joined(separator: " ")
        .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
      return clean.isEmpty ? nil : clean
    }
    let name = parts.joined(separator: " - ")
    var result = ""
    for character in name {
      guard result.utf8.count + character.utf8.count <= 200 else { break }
      result.append(character)
    }
    return result.isEmpty ? "Song" : result
  }

  init(staged url: URL) {
    self.url = url
    temporaryDirectory = nil
  }

  fileprivate init(_ track: MusicItem, source: URL, format: String, copy: Bool) throws {
    guard Self.audioTypes[format] != nil else { throw ClientError.invalidResponse }
    let files = FileManager.default
    let directory = files.temporaryDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
    temporaryDirectory = directory
    url = directory.appendingPathComponent(Self.filename(track)).appendingPathExtension(format)
    try files.createDirectory(at: directory, withIntermediateDirectories: false)
    do {
      if copy {
        try files.copyItem(at: source, to: url)
      } else {
        try files.moveItem(at: source, to: url)
      }
    } catch {
      try? files.removeItem(at: directory)
      throw error
    }
  }

  deinit {
    if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
  }
}

final class MediaDownload: NSObject, URLSessionDownloadDelegate, Sendable {
  static let maximumBytes: Int64 = 512 * 1024 * 1024
  private let exceededLimit = Mutex(false)
  private static let bookFormats: Set<String> = [
    "pdf", "epub", "cbz", "cbr", "cb7", "cbt", "mobi", "azw", "azw3", "zip", "rar", "7z",
  ]

  static func bookFormat(_ response: HTTPURLResponse, hint: String? = nil) throws -> String {
    let suffix = (response.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
    switch response.mimeType?.lowercased() {
    case "application/pdf": return "pdf"
    case "application/epub+zip": return "epub"
    case "application/vnd.comicbook+zip", "application/x-cbz": return "cbz"
    case "text/html", "application/json": throw ClientError.invalidResponse
    default:
      let hasName = response.value(forHTTPHeaderField: "Content-Disposition") != nil
      let format = hasName && !suffix.isEmpty ? suffix : hint?.lowercased() ?? suffix
      guard bookFormats.contains(format) else { throw ClientError.invalidResponse }
      return format
    }
  }

  static func book(_ request: URLRequest, format hint: String? = nil) async throws -> URL {
    try await fetch(request) { url, response in
      try stage(url, format: bookFormat(response, hint: hint))
    }
  }

  static func audiobook(_ request: URLRequest, format: String?) async throws -> URL {
    try await fetch(request) { url, response in
      let suffix = (response.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
      let container = format?.lowercased() ?? suffix
      if DownloadedBook.audioFormats.contains(container),
        response.mimeType == "application/octet-stream" || response.mimeType?.hasPrefix("audio/") == true
      {
        return try stage(url, format: container)
      }
      return try stage(url, format: SongExport.format(response))
    }
  }

  private static func stage(_ url: URL, format: String) throws -> URL {
    let target = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString
    ).appendingPathExtension(format)
    try FileManager.default.moveItem(at: url, to: target)
    return target
  }

  static func checkSize(_ url: URL) throws {
    let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard values.isRegularFile == true, let size = values.fileSize, size > 0 else {
      throw ClientError.invalidResponse
    }
    try checkLimit(Int64(size))
  }

  static func checkLimit(_ bytes: Int64) throws {
    guard bytes <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
  }

  static func validate(_ response: URLResponse) throws -> HTTPURLResponse {
    guard let http = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
    try JellyfinClient.status(http.statusCode)
    guard http.statusCode == 200 else { throw ClientError.invalidResponse }
    try checkLimit(http.expectedContentLength)
    return http
  }

  fileprivate static func fetch<Result: Sendable>(
    _ request: URLRequest, consume: @Sendable (URL, HTTPURLResponse) throws -> Result
  ) async throws -> Result {
    try Task.checkCancellation()
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 600
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let delegate = MediaDownload()
    do {
      let (url, response) = try await session.download(for: request, delegate: delegate)
      defer { try? FileManager.default.removeItem(at: url) }
      try Task.checkCancellation()
      let http = try validate(response)
      try checkSize(url)
      return try consume(url, http)
    } catch {
      try Task.checkCancellation()
      if delegate.exceededLimit.withLock({ $0 }) { throw URLError(.dataLengthExceedsMaximum) }
      throw error
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    if totalBytesWritten > Self.maximumBytes || totalBytesExpectedToWrite > Self.maximumBytes {
      exceededLimit.withLock { $0 = true }
      downloadTask.cancel()
    }
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {}
}
