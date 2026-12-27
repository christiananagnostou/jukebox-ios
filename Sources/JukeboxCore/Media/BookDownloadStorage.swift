import Foundation

struct DownloadedBook: Identifiable, Codable, Sendable {
  struct ID: Hashable, Sendable {
    let library: String
    let item: String

    init(_ media: LibraryMedia) {
      library = media.libraryID ?? ""
      item = media.id
    }

    var valid: Bool { JellyfinID.valid(library) && JellyfinID.valid(item) }
    var directory: String { storageKey([library, item]) + ".book" }
  }

  static let audioFormats: Set<String> = ["m4b", "m4a", "mp4", "mp3", "flac", "aac", "aiff", "wav"]
  static let documents: Set<String> = ["pdf", "epub", "cbz", "zip"]
  let item: LibraryMedia
  let bytes: Int64
  let saved: Date
  var id: ID { ID(item) }

  static func supports(_ media: LibraryMedia) -> Bool {
    guard ID(media).valid, media.canDownload != false else { return false }
    let formats: Set<String>
    switch media.kind {
    case .book: formats = documents
    case .audioBook: formats = audioFormats
    default: return false
    }
    guard let format = media.format, !format.isEmpty else { return true }
    return formats.contains(format.lowercased())
  }

  fileprivate func file(in folder: URL) -> URL? {
    guard Self.supports(item), (1...MediaDownload.maximumBytes).contains(bytes),
      let format = item.format, !format.isEmpty,
      format == format.lowercased(), folder.lastPathComponent == id.directory
    else { return nil }
    let url = folder.appendingPathComponent("original").appendingPathExtension(format)
    return DownloadedFile(url: url, bytes: bytes).available() ? url : nil
  }
}

extension LibraryStorage {
  private static let bookMetadataLimit = 256 * 1024

  private func bookMetadata(in directory: URL) -> DownloadedBook? {
    let url = directory.appendingPathComponent("info")
    guard let data = try? boundedData(url, maximum: Self.bookMetadataLimit),
      let book = try? JSONDecoder().decode(DownloadedBook.self, from: data),
      book.id.directory == directory.lastPathComponent
    else { return nil }
    return book
  }

  func bookInventory(_ files: [URL]) throws -> [DownloadedBook] {
    var books = [DownloadedBook]()
    for directory in files where directory.pathExtension == "book" {
      try Task.checkCancellation()
      guard let book = bookMetadata(in: directory), book.file(in: directory) != nil else { continue }
      books.append(book)
    }
    return books.sorted { $0.saved > $1.saved }
  }

  func downloadedBookFile(
    _ item: LibraryMedia, access: CatalogSnapshotAccess, matchingRevision: Bool = false
  ) throws -> URL? {
    let id = DownloadedBook.ID(item)
    guard id.valid, item.isBook, item.canDownload != false else { return nil }
    let folder = try checkedDownloadDirectory(access).appendingPathComponent(id.directory)
    guard let book = bookMetadata(in: folder), book.item.kind == item.kind,
      !matchingRevision || book.item.revision == item.revision else { return nil }
    return book.file(in: folder)
  }

  func bookCover(_ item: LibraryMedia, access: CatalogSnapshotAccess) throws -> Data? {
    guard item.imageTag != nil else { return nil }
    let folder = try checkedDownloadDirectory(access)
      .appendingPathComponent(DownloadedBook.ID(item).directory)
    guard let book = bookMetadata(in: folder), book.item.kind == item.kind,
      book.item.imageTag == item.imageTag else { return nil }
    return try boundedData(folder.appendingPathComponent("cover"), maximum: 3_000_000)
  }

  func installBook(
    _ item: LibraryMedia, staged: URL, cover: Data?, access: CatalogSnapshotAccess
  ) throws -> DownloadedBook {
    let root = try checkedDownloadDirectory(access)
    var media = item
    media.format = staged.pathExtension.lowercased()
    guard DownloadedBook.supports(media), media.format?.isEmpty == false,
      let bytes = try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize
    else { throw ClientError.invalidResponse }
    try MediaDownload.checkSize(staged)
    if let expected = media.fileSize, expected > 0, expected != Int64(bytes) {
      throw ClientError.invalidResponse
    }
    let book = DownloadedBook(item: media, bytes: Int64(bytes), saved: .now)
    let metadata = try JSONEncoder().encode(book)
    guard metadata.count <= Self.bookMetadataLimit else { throw DownloadError.storage }
    let files = FileManager.default
    let destination = root.appendingPathComponent(book.id.directory, isDirectory: true)
    var package = root.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: package, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: package) }
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try package.setResourceValues(attributes)
    #if os(iOS)
      let protection: [FileAttributeKey: Any] = [
        .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
      ]
      try files.setAttributes(protection, ofItemAtPath: package.path)
      try files.setAttributes(protection, ofItemAtPath: staged.path)
    #endif
    try metadata.write(to: package.appendingPathComponent("info"))
    if let cover { try cover.write(to: package.appendingPathComponent("cover")) }
    try files.moveItem(at: staged, to: package.appendingPathComponent("original")
      .appendingPathExtension(staged.pathExtension.lowercased()))
    try Task.checkCancellation()
    if files.fileExists(atPath: destination.path) {
      _ = try files.replaceItemAt(destination, withItemAt: package)
    } else {
      try files.moveItem(at: package, to: destination)
    }
    return book
  }

  func removeBook(_ id: DownloadedBook.ID, access: CatalogSnapshotAccess) throws {
    let url = try checkedDownloadDirectory(access).appendingPathComponent(id.directory)
    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
  }
}
