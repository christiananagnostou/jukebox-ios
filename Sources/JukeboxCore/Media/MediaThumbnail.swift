import Foundation
import ImageIO

extension LibraryMedia {
  var needsComicCover: Bool {
    kind == .book && imageTag == nil && ["cbz", "zip"].contains(format?.lowercased() ?? "")
  }

  var thumbnailKey: ArtworkCache.Key {
    let section: MediaSection = switch kind {
    case .movie: .movies
    case .video, .photo: .photos
    case .book, .audioBook: .books
    }
    let firstPage = needsPDFCover || needsComicCover
    let source = firstPage ? (needsComicCover ? "comic" : "pdf") : "cover"
    let tag = firstPage ? revision : imageTag ?? (kind == .photo ? revision : nil)
    return ArtworkCache.Key(library: libraryID, image: "\(source):\(id)", tag: tag, section: section)
  }
}

struct MediaThumbnail: Sendable {
  let item: LibraryMedia
  let access: CatalogSnapshotAccess?

  private var key: ArtworkCache.Key { item.thumbnailKey }

  private func checkAccess() async throws {
    try Task.checkCancellation()
    if let access, !(await access.storage.allowsArtwork(key, access: access)) {
      throw CancellationError()
    }
  }

  @concurrent func load(from service: any MediaCatalogServing, remotePDF: Bool = true) async throws
    -> CGImage
  {
    try await checkAccess()
    let image = try await read(from: service, remotePDF: remotePDF)
    try await checkAccess()
    return displayImage(image)
  }

  private func displayImage(_ image: CGImage) -> CGImage {
    item.kind == .book && !item.needsComicCover ? BookCoverFrame.display(image) : image
  }

  @concurrent func fullSize(from service: any MediaCatalogServing) async throws -> CGImage {
    let data = try await imageData(from: service, fullSize: true)
    let image = try await Self.decode(data, edge: 3072)
    try await checkAccess()
    return image
  }

  private func imageData(from service: any MediaCatalogServing, fullSize: Bool) async throws -> Data {
    try await checkAccess()
    let data = try await service.mediaImage(item, fullSize: fullSize)
    try await checkAccess()
    return data
  }

  private func read(from service: any MediaCatalogServing, remotePDF: Bool) async throws -> CGImage {
    if let access {
      if item.isBook, item.imageTag != nil,
        let saved = try? await access.storage.bookCover(item, access: access),
        let image = try? await Self.decode(saved) { return image }
      if key.tag != nil,
        let cached = try? await access.storage.cachedArtwork(key, access: access),
        let image = try? await Self.decode(cached) { return image }
    }
    try Task.checkCancellation()
    if item.needsPDFCover || item.needsComicCover {
      let bitmap: CGImage
      if let access, let local = try? await access.storage.downloadedBookFile(
        item, access: access, matchingRevision: true)
      {
        if item.needsComicCover {
          let comic = try await ComicBook.open(local)
          bitmap = try await comic.image(at: 0, edge: 480)
        } else {
          bitmap = try await PDFCover.file(local).image()
        }
      } else {
        guard item.needsPDFCover, remotePDF else { throw ClientError.unavailable }
        try await checkAccess()
        bitmap = try await service.pdfCover(item)
      }
      try await cacheFirstPage(bitmap)
      return bitmap
    }
    let data = try await imageData(from: service, fullSize: false)
    let bitmap = try await Self.decode(data)
    if let access, key.tag != nil, let bytes = MusicCoverThumbnail.make(data) {
      try? await access.storage.cacheArtwork(bytes, key: key, access: access)
    }
    return bitmap
  }

  @concurrent func rememberFirstPage(_ image: CGImage) async throws -> CGImage {
    try await cacheFirstPage(image)
    return displayImage(image)
  }

  private func cacheFirstPage(_ image: CGImage) async throws {
    try await checkAccess()
    guard item.needsPDFCover || item.needsComicCover else { return }
    if let access, key.tag != nil, let bytes = artworkPNG(image) {
      try? await access.storage.cacheArtwork(bytes, key: key, access: access)
    }
    try await checkAccess()
  }

  @concurrent static func decode(_ data: Data, edge: Int = 480) async throws -> CGImage {
    try Task.checkCancellation()
    guard let source = CGImageSourceCreateWithData(
      data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
      let image = artworkThumbnail(source, edge: edge)
    else { throw ClientError.invalidResponse }
    return image
  }
}
