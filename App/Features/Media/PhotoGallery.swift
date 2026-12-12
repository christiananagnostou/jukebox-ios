import SwiftUI

struct PhotoGallery: View {
  let browser: MediaBrowser
  let artwork: MediaArtwork
  @State private var current: String?
  @State private var pages: [LibraryMedia]

  init(browser: MediaBrowser, artwork: MediaArtwork, initial: LibraryMedia) {
    self.browser = browser
    self.artwork = artwork
    _current = State(initialValue: initial.id)
    _pages = State(initialValue: browser.items.filter { $0.kind == .photo })
  }

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(pages) { item in
          PhotoPage(item: item, artwork: artwork, selected: item.id == current)
            .containerRelativeFrame([.horizontal, .vertical])
        }
      }.scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $current)
    .background(Color.black.ignoresSafeArea())
    .toolbarColorScheme(.dark, for: .navigationBar)
    .navigationTitle(pages.first { $0.id == current }?.title ?? "Photos")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .task(id: current) {
      guard let index = pages.firstIndex(where: { $0.id == current }) else { return }
      while index + 3 >= pages.count, browser.nextOffset != nil, browser.phase == .ready,
        !Task.isCancelled
      {
        await browser.more()
        pages = browser.items.filter { $0.kind == .photo }
      }
    }
  }
}

private struct PhotoPage: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let selected: Bool
  @State private var photo: UIImage?
  @State private var failed = false
  @State private var attempt = 0

  var body: some View {
    ZStack {
      if let photo {
        ZoomPhoto(image: photo)
          .accessibilityLabel(item.title)
          .accessibilityIdentifier("photo-image-" + item.id)
          .overlay(alignment: .bottomTrailing) {
            ShareLink(
              item: Image(uiImage: photo),
              preview: SharePreview(item.title, image: Image(uiImage: photo))
            ) {
              Label("Share photo", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }.buttonStyle(.glass).controlSize(.large).padding(20)
          }
      } else if failed {
        ContentUnavailableView {
          Label("Photo unavailable", systemImage: "photo")
        } actions: {
          Button("Try again") { attempt += 1 }
        }
      } else {
        MediaCover(item: item, artwork: artwork, aspect: 1, radius: 0)
          .opacity(0.5).accessibilityLabel("Opening photo")
      }
    }.environment(\.colorScheme, .dark)
      .task(id: selected ? attempt : nil) {
        guard selected else {
          photo = nil
          return
        }
        failed = false
        do {
          let image = try await artwork.image(for: item, fullSize: true)
          if !Task.isCancelled { photo = image }
        } catch {
          if !Task.isCancelled { failed = true }
        }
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
