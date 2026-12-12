import SwiftUI

struct PhotoGallery: View {
  let browser: MediaBrowser
  let artwork: MediaArtwork
  let space: MediaSpace
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var current: String?
  @State private var display: Display = .loading
  @State private var attempt = 0

  private enum Display {
    case loading
    case image(String, UIImage)
    case failed(String)
  }

  private struct Request: Equatable {
    let id: String?
    let attempt: Int
  }

  init(browser: MediaBrowser, artwork: MediaArtwork, initial: LibraryMedia, space: MediaSpace) {
    self.space = space
    self.browser = browser
    self.artwork = artwork
    _current = State(initialValue: initial.id)
  }

  private var selected: LibraryMedia? { browser.photos.image(current) }

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(browser.photos.images) { item in
          page(item).containerRelativeFrame([.horizontal, .vertical])
        }
      }.scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    .safeAreaInset(edge: .bottom) { filmstrip }
    .background(Color.black.ignoresSafeArea())
    .toolbarColorScheme(.dark, for: .navigationBar)
    .navigationTitle(selected?.title ?? "Photos")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .toolbar {
      if let selected { MediaFavoriteAction(item: selected, space: space) }
      if case .image(let id, let photo) = display, let selected, selected.id == id {
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(
            item: Image(uiImage: photo),
            preview: SharePreview(selected.title, image: Image(uiImage: photo))
          ) {
            Label("Share photo", systemImage: "square.and.arrow.up")
          }
        }
      }
    }
    .task(id: Request(id: current, attempt: attempt)) { await load() }
    .task(id: current) {
      if browser.photos.isNearEnd(current), browser.phase == .ready {
        await browser.more()
      }
    }
  }

  @ViewBuilder private func page(_ item: LibraryMedia) -> some View {
    ZStack {
      switch display {
      case .image(let id, let photo) where id == item.id:
        ZoomPhoto(image: photo)
          .accessibilityLabel(item.title)
          .accessibilityIdentifier("photo-image-" + item.id)
      case .failed(let id) where id == item.id:
        ContentUnavailableView {
          Label("Photo unavailable", systemImage: "photo")
        } actions: {
          Button("Try again") { attempt += 1 }
        }
      default:
        MediaCover(item: item, artwork: artwork, aspect: 1, radius: 0)
          .opacity(0.5).accessibilityLabel("Opening photo")
      }
    }.environment(\.colorScheme, .dark)
  }

  private func load() async {
    display = .loading
    guard let item = selected else { return }
    do {
      let image = try await artwork.image(for: item, fullSize: true)
      guard !Task.isCancelled, item.id == current else { return }
      display = .image(item.id, image)
    } catch {
      if !Task.isCancelled, item.id == current { display = .failed(item.id) }
    }
  }

  @ViewBuilder private var filmstrip: some View {
    let collection = browser.photos
    if collection.images.count > 1 || browser.nextOffset != nil {
      HStack(spacing: 2) {
        ForEach(collection.neighbors(of: current, count: 5)) { item in
          let highlighted = current == item.id
          Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { current = item.id }
          } label: {
            MediaCover(item: item, artwork: artwork, aspect: 1, radius: 6)
              .frame(width: 38, height: 38)
              .opacity(highlighted ? 1 : 0.72)
              .overlay {
                if highlighted {
                  RoundedRectangle(cornerRadius: 6).strokeBorder(.white, lineWidth: 2)
                }
              }
              .frame(width: 44, height: 44).contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(item.title)
          .accessibilityAddTraits(highlighted ? [.isSelected] : [])
          .accessibilityIdentifier("photo-thumb-" + item.id)
        }
        if browser.nextOffset != nil, current == collection.images.last?.id {
          Button {
            Task { await browser.more() }
          } label: {
            Image(systemName: "arrow.right.circle").frame(width: 44, height: 44)
          }.accessibilityLabel("Load more photos").disabled(browser.phase == .loadingMore)
        }
      }.padding(4).glassEffect(in: .rect(cornerRadius: 14))
        .environment(\.colorScheme, .dark).padding(.bottom, 8)
    }
  }
}

private struct ZoomPhoto: UIViewRepresentable {
  let image: UIImage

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
    return view
  }
  func updateUIView(_ view: UIScrollView, context: Context) {}

  @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
    let photo = UIImageView()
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
