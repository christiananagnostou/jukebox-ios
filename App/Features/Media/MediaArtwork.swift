import SwiftUI

private extension ArtworkCache.Key {
  var memoryKey: NSString {
    "\(section?.rawValue ?? ""):\(library ?? ""):\(image):\(tag ?? "")" as NSString
  }
}

@MainActor final class MediaArtwork {
  private let cache = NSCache<NSString, UIImage>()
  private let retryAfter = NSCache<NSString, NSDate>()
  private struct Request {
    let task: Task<UIImage, Error>
    var consumers = Set<UUID>()
  }
  private var pending: [ArtworkCache.Key: Request] = [:]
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
    for key in pending.keys where key.section == section && libraries.contains(key.library ?? "") {
      pending.removeValue(forKey: key)?.task.cancel()
    }
    cache.removeAllObjects()
    retryAfter.removeAllObjects()
  }

  func rememberFirstPage(_ comic: ComicBook, for item: LibraryMedia) async {
    guard item.needsComicCover, thumbnail(for: item) == nil,
      let page = await comic.thumbnail(at: 0), !Task.isCancelled else { return }
    await remember(page, for: item)
  }

  func thumbnail(for item: LibraryMedia) -> UIImage? {
    cache.object(forKey: item.thumbnailKey.memoryKey)
  }

  func cachedDocumentCover(for item: LibraryMedia) async -> UIImage? {
    let key = item.thumbnailKey
    guard let access, key.tag != nil, await access.storage.allowsArtwork(key, access: access),
      !Task.isCancelled else { return nil }
    if let image = thumbnail(for: item) { return image }
    guard let data = try? await access.storage.cachedArtwork(key, access: access),
      let bitmap = try? await MediaThumbnail.decode(data), !Task.isCancelled,
      await access.storage.allowsArtwork(key, access: access) else { return nil }
    return store(item.needsComicCover ? bitmap : BookCoverFrame.display(bitmap), for: key.memoryKey)
  }

  private func store(_ bitmap: CGImage, for key: NSString) -> UIImage {
    let image = UIImage(cgImage: bitmap)
    cache.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
    retryAfter.removeObject(forKey: key)
    return image
  }

  func rememberFirstPage(_ url: URL, for item: LibraryMedia) async {
    guard item.needsPDFCover, thumbnail(for: item) == nil,
      let page = try? await PDFCover.file(url).image(), !Task.isCancelled
    else { return }
    await remember(page, for: item)
  }

  private func remember(_ page: CGImage, for item: LibraryMedia) async {
    do {
      let thumbnail = try await MediaThumbnail(item: item, access: access).rememberFirstPage(page)
      if !Task.isCancelled { _ = store(thumbnail, for: item.thumbnailKey.memoryKey) }
    } catch { return }
  }

  func image(for item: LibraryMedia, fullSize: Bool = false) async throws -> UIImage {
    try Task.checkCancellation()
    if fullSize {
      let bitmap = try await MediaThumbnail(item: item, access: access).fullSize(from: service)
      return UIImage(cgImage: bitmap)
    }
    let key = item.thumbnailKey
    if let image = cache.object(forKey: key.memoryKey) { return image }
    let consumer = UUID()
    let task = pending[key]?.task ?? Task { try await loadThumbnail(item, key: key.memoryKey) }
    pending[key, default: Request(task: task)].consumers.insert(consumer)
    defer { release(consumer, key: key) }
    return try await withTaskCancellationHandler {
      let result = try await task.value
      try Task.checkCancellation()
      return result
    } onCancel: {
      Task { @MainActor [weak self] in self?.release(consumer, key: key) }
    }
  }

  private func release(_ consumer: UUID, key: ArtworkCache.Key) {
    guard pending[key]?.consumers.remove(consumer) != nil,
      pending[key]?.consumers.isEmpty == true else { return }
    pending.removeValue(forKey: key)?.task.cancel()
  }

  private func loadThumbnail(_ item: LibraryMedia, key: NSString) async throws -> UIImage {
    let remote = (retryAfter.object(forKey: key)?.timeIntervalSinceNow ?? 0) <= 0
    do {
      let request = MediaThumbnail(item: item, access: access)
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
  private struct Slot: Equatable {
    let owner: ObjectIdentifier
    let key: ArtworkCache.Key
  }
  let item: LibraryMedia
  let artwork: MediaArtwork
  let aspect: CGFloat
  var radius: CGFloat = AppRadius.artwork
  var allowsDocumentFallback = true
  var onTone: ((ArtworkTone?) -> Void)?
  @State private var displayed: (slot: Slot, image: UIImage)?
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
    let slot = Slot(owner: ObjectIdentifier(artwork), key: item.thumbnailKey)
    return Rectangle().fill(AppColor.quiet)
      .aspectRatio(aspect, contentMode: .fit)
      .overlay {
        if let image = displayed?.slot == slot ? displayed?.image : artwork.thumbnail(for: item) {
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
}
