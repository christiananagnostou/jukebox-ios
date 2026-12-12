import ImageIO
import SwiftUI

@MainActor final class MediaArtwork {
  private let cache = NSCache<NSString, UIImage>()
  let service: any MediaCatalogServing

  init(service: any MediaCatalogServing) {
    self.service = service
    cache.totalCostLimit = 24 * 1024 * 1024
    cache.countLimit = 80
  }

  func image(for item: LibraryMedia, fullSize: Bool = false) async throws -> UIImage {
    let key = (item.id + ":" + (item.imageTag ?? "")) as NSString
    if !fullSize, let image = cache.object(forKey: key) { return image }
    let data = try await service.mediaImage(item, fullSize: fullSize)
    try Task.checkCancellation()
    let bitmap = try await Self.decode(data, edge: fullSize ? 3072 : 480)
    try Task.checkCancellation()
    let image = UIImage(cgImage: bitmap)
    if !fullSize { cache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height) }
    return image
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
        guard item.imageTag != nil || item.kind == .photo else { return }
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
