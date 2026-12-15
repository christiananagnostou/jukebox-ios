import SwiftUI

extension EnvironmentValues {
  @Entry var photoGrid: Namespace.ID?
}

struct PhotoLocation: Hashable {
  let feed: ObjectIdentifier
  let id: String
}

struct PhotoGallery: View {
  let browser: MediaBrowser
  let artwork: MediaArtwork
  let space: MediaSpace
  let grid: Namespace.ID
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var current: String?
  @State private var chrome = true
  @State private var full: (id: String, photo: UIImage)?
  @State private var failure: String?
  @State private var attempt = 0
  @State private var scrolling = false
  @GestureState private var scrub = PhotoScrub(displacement: 0, width: 0)

  private struct Request: Equatable {
    let id: String?
    let attempt: Int
  }

  init(
    browser: MediaBrowser, artwork: MediaArtwork, initial: LibraryMedia, space: MediaSpace,
    grid: Namespace.ID
  ) {
    self.grid = grid
    self.space = space
    self.browser = browser
    self.artwork = artwork
    _current = State(initialValue: initial.id)
  }

  private var selected: LibraryMedia? { browser.photos.image(current) }

  private var still: String? { scrolling || scrub.level != 0 ? nil : current }

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(browser.photos.images) { item in
          PhotoPage(
            item: item, artwork: artwork, full: full?.id == item.id ? full?.photo : nil,
            failed: failure == item.id, retry: { attempt += 1 },
            toggle: {
              withAnimation(reduceMotion ? nil : .easeOut(duration: 0.17)) { chrome.toggle() }
            }
          ).containerRelativeFrame([.horizontal, .vertical])
        }
      }.scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    .onScrollPhaseChange { _, phase in scrolling = phase != .idle }
    .ignoresSafeArea()
    .background(Color.black.ignoresSafeArea())
    .overlay(alignment: .bottom) {
      if chrome && (browser.photos.images.count > 1 || browser.nextOffset != nil) {
        filmstrip.padding(.bottom, 8).transition(.opacity)
      }
    }
    .environment(\.colorScheme, .dark)
    .toolbarColorScheme(.dark, for: .navigationBar)
    .navigationTitle(selected?.title ?? "Photos")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(chrome ? .visible : .hidden, for: .navigationBar)
    .toolbar(.hidden, for: .tabBar)
    .statusBarHidden(!chrome)
    .navigationTransition(.zoom(
      sourceID: PhotoLocation(feed: ObjectIdentifier(browser), id: current ?? ""), in: grid))
    .toolbar {
      if let selected {
        MediaFavoriteAction(item: selected, space: space)
        ToolbarItem(placement: .topBarTrailing) {
          if let full, full.id == selected.id {
            ShareLink(
              item: Image(uiImage: full.photo),
              preview: SharePreview(selected.title, image: Image(uiImage: full.photo))
            ) {
              Label("Share photo", systemImage: "square.and.arrow.up")
            }
          } else {
            Button("Share photo", systemImage: "square.and.arrow.up") {}.disabled(true)
          }
        }
      }
    }
    .task(id: Request(id: still, attempt: attempt)) {
      guard let item = selected, still == item.id, full?.id != item.id else { return }
      failure = nil
      full = nil
      do {
        let photo = try await artwork.image(for: item, fullSize: true)
        if !Task.isCancelled, still == item.id { full = (item.id, photo) }
      } catch {
        if !Task.isCancelled, still == item.id { failure = item.id }
      }
    }
    .task(id: browser.pendingPhotoPage(near: current)) {
      if browser.pendingPhotoPage(near: current) != nil, browser.phase == .ready {
        await browser.more()
      }
    }
    .task(id: scrub) {
      let rate = scrub
      guard rate.direction != 0 else { return }
      while !Task.isCancelled {
        if let next = rate.next(in: browser.photos, after: current) {
          current = next
        } else {
          guard rate.direction > 0, browser.pendingPhotoPage(near: current) != nil,
            browser.phase == .ready || browser.phase == .loadingMore else { return }
        }
        do { try await Task.sleep(for: rate.interval) } catch { return }
      }
    }
  }

  private var filmstrip: some View {
    GeometryReader { frame in
      let width = frame.size.width
      let slots = max(1, Int(width / 46))
      HStack(spacing: 2) {
        ForEach(browser.photos.neighbors(of: current, count: slots)) { item in
          let highlighted = current == item.id
          Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.17)) { current = item.id }
          } label: {
            Color.clear.frame(maxWidth: .infinity).frame(height: 48)
              .overlay {
                MediaCover(item: item, artwork: artwork, aspect: 1, radius: 0)
                  .scaledToFill().allowsHitTesting(false)
              }.clipShape(.rect(cornerRadius: 5))
              .overlay {
                if highlighted {
                  RoundedRectangle(cornerRadius: 5).strokeBorder(.white, lineWidth: 2)
                }
              }.contentShape(.rect)
          }.buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(highlighted ? [.isSelected] : [])
            .accessibilityIdentifier("photo-thumb-" + item.id)
        }
        if case .failed = browser.phase, browser.nextOffset != nil {
          Button("Load more photos", systemImage: "arrow.clockwise") {
            Task { await browser.more() }
          }.labelStyle(.iconOnly).frame(width: 44, height: 44)
        }
      }.padding(4).background(.ultraThinMaterial, in: .rect(cornerRadius: 10))
        .contentShape(.rect)
        .highPriorityGesture(
          DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .updating($scrub) { drag, rate, _ in
              rate = PhotoScrub(displacement: drag.translation.width, width: width)
            })
    }.frame(height: 56).padding(.horizontal, 8)
  }
}

private struct PhotoPage: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let full: UIImage?
  let failed: Bool
  let retry: () -> Void
  let toggle: () -> Void
  @State private var preview: UIImage?

  var body: some View {
    ZStack {
      Color.black
      if let photo = full ?? preview {
        ZoomPhoto(image: photo, toggle: toggle)
          .accessibilityLabel(item.title)
          .accessibilityIdentifier("photo-image-" + item.id)
      }
      if failed {
        Button("Retry full resolution", systemImage: "arrow.clockwise", action: retry)
          .buttonStyle(.glass)
      }
    }
    .onDisappear { preview = nil }
    .task(id: item.id) {
      guard preview == nil else { return }
      let image = try? await artwork.image(for: item)
      if !Task.isCancelled { preview = image }
    }
  }
}

private struct ZoomPhoto: UIViewRepresentable {
  let image: UIImage
  let toggle: () -> Void
  @Environment(\.dismiss) private var dismiss

  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeUIView(context: Context) -> UIScrollView {
    let view = UIScrollView()
    view.contentInsetAdjustmentBehavior = .never
    view.maximumZoomScale = 5
    view.showsHorizontalScrollIndicator = false
    view.showsVerticalScrollIndicator = false
    view.delegate = context.coordinator
    let photo = context.coordinator.photo
    photo.contentMode = .scaleAspectFit
    photo.image = image
    photo.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(photo)
    NSLayoutConstraint.activate([
      photo.leadingAnchor.constraint(equalTo: view.contentLayoutGuide.leadingAnchor),
      photo.trailingAnchor.constraint(equalTo: view.contentLayoutGuide.trailingAnchor),
      photo.topAnchor.constraint(equalTo: view.contentLayoutGuide.topAnchor),
      photo.bottomAnchor.constraint(equalTo: view.contentLayoutGuide.bottomAnchor),
      photo.widthAnchor.constraint(equalTo: view.frameLayoutGuide.widthAnchor),
      photo.heightAnchor.constraint(equalTo: view.frameLayoutGuide.heightAnchor),
    ])
    let doubleTap = UITapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.tap))
    doubleTap.numberOfTapsRequired = 2
    view.addGestureRecognizer(doubleTap)
    let single = UITapGestureRecognizer(
      target: context.coordinator, action: #selector(Coordinator.toggle))
    single.require(toFail: doubleTap)
    view.addGestureRecognizer(single)
    let pull = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pull))
    pull.maximumNumberOfTouches = 1
    pull.delegate = context.coordinator
    view.addGestureRecognizer(pull)
    view.panGestureRecognizer.require(toFail: pull)
    return view
  }
  func updateUIView(_ view: UIScrollView, context: Context) {
    context.coordinator.action = toggle
    context.coordinator.dismiss = dismiss
    if context.coordinator.photo.image !== image { context.coordinator.photo.image = image }
  }

  @MainActor final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let photo = UIImageView()
    var action: (() -> Void)?
    var dismiss: DismissAction?

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pull = gesture as? UIPanGestureRecognizer, let view = pull.view as? UIScrollView,
        !view.isZooming, view.zoomScale == view.minimumZoomScale
      else { return false }
      let velocity = pull.velocity(in: view)
      return velocity.y > abs(velocity.x) * 1.2
    }

    @objc func pull(_ gesture: UIPanGestureRecognizer) {
      guard let view = gesture.view else { return }
      let travel = max(0, gesture.translation(in: view).y)
      let threshold = min(140, view.bounds.height * 0.18)
      switch gesture.state {
      case .began, .changed:
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let scale = 1 - min(0.15, travel / max(1, view.bounds.height))
        view.layer.sublayerTransform = CATransform3DScale(
          CATransform3DMakeTranslation(0, travel, 0), scale, scale, 1)
      case .ended where travel > 20 && travel + gesture.velocity(in: view).y * 0.12 > threshold:
        dismiss?()
      case .ended, .cancelled, .failed:
        UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
          view.layer.sublayerTransform = CATransform3DIdentity
        }
      default: break
      }
    }

    @objc func toggle() { action?() }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
    @objc func tap(_ gesture: UITapGestureRecognizer) {
      guard let view = gesture.view as? UIScrollView else { return }
      if view.zoomScale > 1 {
        view.setZoomScale(1, animated: true)
        return
      }
      let point = gesture.location(in: photo)
      let size = CGSize(width: view.bounds.width / 2.5, height: view.bounds.height / 2.5)
      view.zoom(
        to: CGRect(
          x: point.x - size.width / 2, y: point.y - size.height / 2,
          width: size.width, height: size.height), animated: true)
    }
  }
}
