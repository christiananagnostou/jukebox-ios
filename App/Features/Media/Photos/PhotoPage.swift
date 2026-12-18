import SwiftUI

struct PhotoPage: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let full: UIImage?
  let failed: Bool
  let retry: () -> Void
  let toggle: () -> Void
  let pull: (CGSize, CGFloat?) -> Void
  @State private var preview: UIImage?

  var body: some View {
    ZStack {
      if let photo = full ?? preview ?? artwork.thumbnail(for: item) {
        ZoomPhoto(image: photo, toggle: toggle, pull: pull)
          .accessibilityLabel(item.title)
          .accessibilityIdentifier("photo-image-" + item.id)
      } else {
        Color.clear.contentShape(.rect).onTapGesture(perform: toggle)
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
  let pull: (CGSize, CGFloat?) -> Void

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
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.drag))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    view.addGestureRecognizer(pan)
    view.panGestureRecognizer.require(toFail: pan)
    return view
  }
  func updateUIView(_ view: UIScrollView, context: Context) {
    context.coordinator.action = toggle
    context.coordinator.pull = pull
    if context.coordinator.photo.image !== image { context.coordinator.photo.image = image }
  }

  @MainActor final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    let photo = UIImageView()
    var action: (() -> Void)?
    var pull: ((CGSize, CGFloat?) -> Void)?

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer, let view = pan.view as? UIScrollView,
        !view.isZooming, view.zoomScale == view.minimumZoomScale else { return false }
      let velocity = pan.velocity(in: view.window)
      return abs(velocity.y) > abs(velocity.x)
    }

    @objc func drag(_ gesture: UIPanGestureRecognizer) {
      let window = gesture.view?.window
      let point = gesture.translation(in: window)
      let delta = CGSize(width: point.x, height: point.y)
      switch gesture.state {
      case .began, .changed: pull?(delta, nil)
      case .ended: pull?(delta, gesture.velocity(in: window).y)
      default: pull?(.zero, 0)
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
