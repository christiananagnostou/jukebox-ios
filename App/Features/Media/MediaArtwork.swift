import ImageIO
import SwiftUI

@MainActor final class MediaArtwork {
  private let cache = NSCache<NSString, UIImage>()
  private let retryAfter = NSCache<NSString, NSDate>()
  let service: any MediaCatalogServing

  init(service: any MediaCatalogServing) {
    self.service = service
    cache.totalCostLimit = 24 * 1024 * 1024
    cache.countLimit = 80
    retryAfter.countLimit = 128
  }

  private func key(for item: LibraryMedia) -> NSString {
    (item.id + ":" + (item.imageTag ?? "")) as NSString
  }

  private func store(_ bitmap: CGImage, for key: NSString) -> UIImage {
    let image = UIImage(cgImage: bitmap)
    cache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
    retryAfter.removeObject(forKey: key)
    return image
  }

  func rememberFirstPage(_ url: URL, for item: LibraryMedia) async {
    let key = key(for: item)
    guard item.needsPDFCover, cache.object(forKey: key) == nil,
      let page = try? await PDFCover.file(url).image(), !Task.isCancelled
    else { return }
    _ = store(page, for: key)
  }

  func image(for item: LibraryMedia, fullSize: Bool = false) async throws -> UIImage {
    let key = key(for: item)
    if !fullSize, let image = cache.object(forKey: key) { return image }
    if item.needsPDFCover, !fullSize {
      guard (retryAfter.object(forKey: key)?.timeIntervalSinceNow ?? 0) <= 0 else {
        throw ClientError.unavailable
      }
      do {
        let page = try await service.pdfCover(item)
        try Task.checkCancellation()
        return store(page, for: key)
      } catch {
        if !Task.isCancelled { retryAfter.setObject(NSDate(timeIntervalSinceNow: 120), forKey: key) }
        throw error
      }
    }
    let data = try await service.mediaImage(item, fullSize: fullSize)
    try Task.checkCancellation()
    let bitmap = try await Self.decode(data, edge: fullSize ? 3072 : 480)
    try Task.checkCancellation()
    return fullSize ? UIImage(cgImage: bitmap) : store(bitmap, for: key)
  }

  @concurrent private static func decode(_ data: Data, edge: Int) async throws -> CGImage {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: edge,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { throw ClientError.invalidResponse }
    return image
  }
}

extension LibraryMedia.Kind {
  var symbol: String {
    switch self {
    case .movie: "film"
    case .video: "video.fill"
    case .photo: "photo"
    case .book: "book.closed"
    case .audioBook: "headphones"
    }
  }
}

struct MediaCover: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let aspect: CGFloat
  var radius: CGFloat = MusicUI.artworkRadius
  var onTone: ((ArtworkTone?) -> Void)?
  @State private var image: UIImage?

  var body: some View {
    Rectangle().fill(MusicUI.quiet)
      .aspectRatio(aspect, contentMode: .fit)
      .overlay {
        if let image {
          GeometryReader { proxy in
            Image(uiImage: image).resizable().scaledToFill()
              .frame(width: proxy.size.width, height: proxy.size.height)
          }
        } else {
          ZStack {
            LinearGradient(
              colors: [MusicUI.tint.opacity(0.3), MusicUI.tint.opacity(0.03)],
              startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: item.kind.symbol).font(.title).foregroundStyle(.secondary)
          }
        }
      }
      .clipShape(.rect(cornerRadius: radius))
      .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.08)) }
      .accessibilityHidden(true)
      .onDisappear { image = nil }
      .task(id: item) {
        image = nil
        guard item.imageTag != nil || item.kind == .photo || item.needsPDFCover else { return }
        if let result = try? await artwork.image(for: item), !Task.isCancelled {
          image = result
          if let onTone, let source = result.cgImage {
            let tone = await Task.detached(priority: .utility) { CoverArt.tone(of: source) }.value
            if !Task.isCancelled { onTone(tone) }
          }
        }
      }
  }
}
