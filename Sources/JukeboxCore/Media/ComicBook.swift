import Foundation
import ImageIO
import UniformTypeIdentifiers

actor ComicBook {
  private let archive: BookArchive
  private let files: [String]
  private let thumbnails = NSCache<NSNumber, CGImage>()
  nonisolated let pageCount: Int

  private init(archive: BookArchive, files: [String]) {
    self.archive = archive
    self.files = files
    pageCount = files.count
    thumbnails.totalCostLimit = 8 * 1024 * 1024
    thumbnails.countLimit = 64
  }

  private static func isPage(_ path: String) -> Bool {
    let segments = path.split(separator: "/")
    guard !segments.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) else {
      return false
    }
    switch (path as NSString).pathExtension.lowercased() {
    case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp": return true
    default: return false
    }
  }

  @concurrent static func open(_ url: URL) async throws -> Self {
    let archive = try BookArchive(url)
    return try Self(archive: archive, files: orderedPages(archive))
  }

  static func validate(_ archive: BookArchive) throws {
    let files = try orderedPages(archive)
    _ = try decode(archive.data(files[0], limit: maximumPageBytes), edge: 280)
  }

  private static let maximumPageBytes = 24 * 1024 * 1024

  private static func orderedPages(_ archive: BookArchive) throws -> [String] {
    let files = archive.paths.filter(isPage).sorted { lhs, rhs in
      let order = lhs.compare(rhs, options: [.numeric, .caseInsensitive])
      return order == .orderedSame ? lhs < rhs : order == .orderedAscending
    }
    guard !files.isEmpty else { throw ClientError.invalidResponse }
    try Task.checkCancellation()
    return files
  }

  func thumbnail(at index: Int) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let key = NSNumber(value: index)
    if let image = thumbnails.object(forKey: key) { return image }
    guard let image = try? image(at: index, edge: 280) else { return nil }
    thumbnails.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }

  func image(at page: Int, edge: Int = 2_048) throws -> CGImage {
    guard files.indices.contains(page) else { throw ClientError.invalidResponse }
    return try Self.decode(archive.data(files[page], limit: Self.maximumPageBytes), edge: edge)
  }

  private static func decode(_ data: Data, edge: Int) throws -> CGImage {
    try Task.checkCancellation()
    guard let source = CGImageSourceCreateWithData(
      data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let type = CGImageSourceGetType(source) as String?,
      [UTType.jpeg, .png, .gif, .heic, .heif, .webP].contains(where: { $0.identifier == type }),
      let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = metadata[kCGImagePropertyPixelWidth] as? Int,
      let height = metadata[kCGImagePropertyPixelHeight] as? Int,
      (1...32_768).contains(width), (1...32_768).contains(height),
      width * height <= 64_000_000, let image = artworkThumbnail(source, edge: edge)
    else { throw ClientError.invalidResponse }
    try Task.checkCancellation()
    return image
  }
}
