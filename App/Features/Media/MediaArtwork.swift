import SwiftUI

private extension ArtworkCache.Key {
  var memoryKey: NSString {
    "\(section?.rawValue ?? ""):\(library ?? ""):\(image):\(tag ?? "")" as NSString
  }
}

@MainActor final class MediaArtwork {
  private let cache = NSCache<NSString, UIImage>()
  private let retryAfter = NSCache<NSString, NSDate>()
  private var edition = UUID()
  struct Slot: Equatable {
    let owner: ObjectIdentifier
    let key: ArtworkCache.Key
  }
  private let thumbnails = QueryCache<ArtworkCache.Key, UIImage>(capacity: 0)
  private let originals = QueryCache<ArtworkCache.Key, UIImage>(capacity: 0)
  let service: any MediaCatalogServing
  private let access: CatalogSnapshotAccess?

  init(service: any MediaCatalogServing, access: CatalogSnapshotAccess? = nil) {
    self.service = service
    self.access = access
    cache.totalCostLimit = 24 * 1024 * 1024
    cache.countLimit = 80
    retryAfter.countLimit = 128
  }

  func retire(_ libraries: Set<String>, in section: MediaSection) {
    func removed(_ key: ArtworkCache.Key) -> Bool {
      key.section == section && libraries.contains(key.library ?? "")
    }
    thumbnails.clear(where: removed)
    originals.clear(where: removed)
    edition = UUID()
    cache.removeAllObjects()
    retryAfter.removeAllObjects()
  }

  func rememberFirstPage(_ comic: ComicBook, for item: LibraryMedia) async {
    let owner = edition
    guard item.needsComicCover, thumbnail(for: item) == nil,
      let page = await comic.thumbnail(at: 0), !Task.isCancelled else { return }
    guard owner == edition else { return }
    await remember(page, for: item)
  }

  func thumbnail(for item: LibraryMedia) -> UIImage? {
    cache.object(forKey: item.thumbnailKey.memoryKey)
  }

  func cachedDocumentCover(for item: LibraryMedia) async -> UIImage? {
    let owner = edition
    let key = item.thumbnailKey
    guard let access, key.tag != nil, await access.storage.allowsArtwork(key, access: access),
      owner == edition, !Task.isCancelled else { return nil }
    if let image = thumbnail(for: item) { return image }
    guard let data = try? await access.storage.cachedArtwork(key, access: access),
      let bitmap = try? await MediaThumbnail.decode(data), !Task.isCancelled,
      await access.storage.allowsArtwork(key, access: access), owner == edition, !Task.isCancelled
    else { return nil }
    return store(item.needsComicCover ? bitmap : BookCoverFrame.display(bitmap), for: key.memoryKey)
  }

  private func store(_ bitmap: CGImage, for key: NSString) -> UIImage {
    let image = UIImage(cgImage: bitmap)
    cache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
    retryAfter.removeObject(forKey: key)
    return image
  }

  func rememberFirstPage(_ url: URL, for item: LibraryMedia) async {
    let owner = edition
    guard item.needsPDFCover, thumbnail(for: item) == nil,
      let page = try? await PDFCover.file(url).image(), !Task.isCancelled
    else { return }
    guard owner == edition else { return }
    await remember(page, for: item)
  }

  private func remember(_ page: CGImage, for item: LibraryMedia) async {
    let owner = edition
    do {
      let thumbnail = try await MediaThumbnail(item: item, access: access).rememberFirstPage(page)
      if !Task.isCancelled, owner == edition { _ = store(thumbnail, for: item.thumbnailKey.memoryKey) }
    } catch { return }
  }

  func slot(for item: LibraryMedia) -> Slot {
    Slot(owner: ObjectIdentifier(self), key: item.thumbnailKey)
  }

  func image(for item: LibraryMedia, fullSize: Bool = false) async throws -> UIImage {
    try Task.checkCancellation()
    let key = item.thumbnailKey
    if fullSize {
      return try await originals.read(key, policy: .concurrent) { [access, service] in
        let bitmap = try await MediaThumbnail(item: item, access: access).fullSize(from: service)
        try Task.checkCancellation()
        return UIImage(cgImage: bitmap)
      }
    }
    return try await thumbnail(item, still: nil)
  }

  struct MoviePicture {
    let image: UIImage
    let wide: Bool
  }

  func cachedMoviePicture(_ item: LibraryMedia) -> MoviePicture? {
    for still in item.movieStills ?? [] {
      guard let image = cache.object(forKey: item.thumbnailKey(still: still).memoryKey) else { return nil }
      if image.size.width > image.size.height { return MoviePicture(image: image, wide: true) }
    }
    return thumbnail(for: item).map { MoviePicture(image: $0, wide: false) }
  }

  func moviePicture(_ item: LibraryMedia) async throws -> MoviePicture? {
    for still in item.movieStills ?? [] {
      try Task.checkCancellation()
      do {
        let image = try await thumbnail(item, still: still)
        if image.size.width > image.size.height { return MoviePicture(image: image, wide: true) }
      } catch is CancellationError {
        throw CancellationError()
      } catch let error as ClientError where error == .forbidden || error == .unauthorized {
        throw error
      } catch { continue }
    }
    guard item.imageTag?.isEmpty == false else { return nil }
    return try await MoviePicture(image: image(for: item), wide: false)
  }

  private func thumbnail(_ item: LibraryMedia, still: MovieStill?) async throws -> UIImage {
    try Task.checkCancellation()
    let key = item.thumbnailKey(still: still)
    if let image = cache.object(forKey: key.memoryKey) { return image }
    return try await thumbnails.read(key, policy: .concurrent) { [self] in
      try await loadThumbnail(item, still: still)
    }
  }

  private func loadThumbnail(_ item: LibraryMedia, still: MovieStill?) async throws -> UIImage {
    let key = item.thumbnailKey(still: still).memoryKey
    let remote = (retryAfter.object(forKey: key)?.timeIntervalSinceNow ?? 0) <= 0
    do {
      let request = MediaThumbnail(item: item, access: access, still: still)
      let bitmap = try await request.load(from: service, remotePDF: remote)
      try Task.checkCancellation()
      return store(bitmap, for: key)
    } catch {
      if item.needsPDFCover, remote, !Task.isCancelled, !(error is CancellationError) {
        retryAfter.setObject(NSDate(timeIntervalSinceNow: 120), forKey: key)
      }
      throw error
    }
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
  var radius: CGFloat = AppRadius.artwork
  var allowsDocumentFallback = true
  var onTone: ((ArtworkTone?) -> Void)?
  @State private var displayed: (slot: MediaArtwork.Slot, image: UIImage)?
  @Environment(\.bindHomeBooks) private var bindHomeBooks
  @Environment(\.photoViewer) private var viewer
  @Environment(\.photoFeed) private var feed
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    if item.kind == .photo, let feed, let viewer {
      cover.modifier(PhotoSource(viewer: viewer, feed: feed, id: item.id, radius: radius))
    } else {
      cover
    }
  }

  private var cover: some View {
    let slot = artwork.slot(for: item)
    let image = displayed?.slot == slot ? displayed?.image : artwork.thumbnail(for: item)
    return surface(image)
      .accessibilityHidden(true)
      .onDisappear { displayed = nil }
      .task(id: slot) {
        if displayed?.slot != slot { onTone?(nil) }
        if !allowsDocumentFallback && item.imageTag == nil && (item.needsPDFCover || item.needsComicCover) {
          if let result = await artwork.cachedDocumentCover(for: item), !Task.isCancelled {
            displayed = (slot, result)
          }
          return
        }
        guard item.imageTag != nil || item.kind == .photo || item.needsPDFCover || item.needsComicCover
        else { return }
        let reveal = !reduced && artwork.thumbnail(for: item) == nil
        if let result = try? await artwork.image(for: item), !Task.isCancelled {
          withAnimation(reveal ? AppMotion.reveal : nil) { displayed = (slot, result) }
          if let onTone, let source = result.cgImage {
            let tone = await ArtworkTone.extract(from: source)
            if !Task.isCancelled { withAnimation(reveal ? AppMotion.reveal : nil) { onTone(tone) } }
          }
        }
      }
  }

  @ViewBuilder private func surface(_ image: UIImage?) -> some View {
    if bindHomeBooks && item.kind == .book {
      BookJacket(title: item.title, image: image)
    } else {
      Rectangle().fill(AppColor.quiet)
        .aspectRatio(aspect, contentMode: .fit)
        .overlay {
          if let image {
            GeometryReader { proxy in
              Image(uiImage: image).resizable().scaledToFill()
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .transition(.opacity)
          } else {
            Skeleton(radius: 0).overlay {
              Image(systemName: item.kind.symbol).font(.title).foregroundStyle(AppColor.supporting)
            }
          }
        }
        .clipShape(.rect(cornerRadius: radius))
        .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(AppColor.subdued) }
    }
  }
}
