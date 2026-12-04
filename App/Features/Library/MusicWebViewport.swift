import SwiftUI
import UIKit

enum MusicWebMovement {
  case zoom(CGFloat)
  case fit
  case focus(String)
}

struct MusicWebCommand: Identifiable {
  let id = UUID()
  let movement: MusicWebMovement
}

struct MusicWebViewport: UIViewControllerRepresentable {
  let catalog: MusicWebCatalog
  let revision: Int
  let selected: String?
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let lens: MusicCategory
  let insets: EdgeInsets
  let anchor: String?
  let command: MusicWebCommand?
  let active: () -> Bool

  func makeUIViewController(context: Context) -> Controller { Controller(self) }
  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.update(self)
  }

  final class Controller: UIViewController, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private var input: MusicWebViewport
    private let scroll = MusicWebScrollView()
    private let plane = UIView()
    private let links = CAShapeLayer()
    private let highlighted = CAShapeLayer()
    private var marks: [MusicWebGraph.Key: MusicWebButton] = [:]
    private var world = CGRect.null
    private var viewport: CGSize = .zero
    private var centerOnScreen: CGPoint = .zero
    private var adjusting = false
    private var firstCamera = true
    private var lastOffset: CGPoint?
    private var lastZoom: CGFloat = 0
    private var worldCamera: MusicWebCamera {
      let z = scroll.zoomScale
      return MusicWebCamera(
        center: CGPoint(
          x: world.minX + (scroll.contentOffset.x + centerOnScreen.x) / z,
          y: world.minY + (scroll.contentOffset.y + centerOnScreen.y) / z), zoom: z)
    }
    init(_ input: MusicWebViewport) {
      self.input = input
      super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .clear
      scroll.delegate = self
      scroll.accessibilityIdentifier = "music-web-map"
      scroll.contentInsetAdjustmentBehavior = .never
      scroll.showsHorizontalScrollIndicator = false
      scroll.showsVerticalScrollIndicator = false
      scroll.maximumZoomScale = 2.8
      scroll.minimumZoomScale = 0.0001
      scroll.bouncesZoom = true
      scroll.scrollsToTop = false
      let clear = UITapGestureRecognizer(target: self, action: #selector(clearSelection))
      clear.delegate = self
      clear.cancelsTouchesInView = false
      scroll.addGestureRecognizer(clear)
      view.addSubview(scroll)
      scroll.addSubview(plane)
      for shape in [links, highlighted] {
        shape.fillColor = nil
        shape.lineCap = .round
        plane.layer.addSublayer(shape)
      }
      registerForTraitChanges([
        UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self,
      ]) {
        (self: Controller, _: UITraitCollection) in
        self.lastOffset = nil
        self.redraw()
      }
    }
    func update(_ latest: MusicWebViewport) {
      if latest.revision != input.revision || latest.lens != input.lens
        || latest.selected != input.selected || latest.origin != input.origin
      {
        lastOffset = nil
      }
      input = latest
      guard isViewLoaded else { return }
      layoutMap()
    }
    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      scroll.frame = view.bounds
      layoutMap()
    }
    private var readable: CGRect {
      let top = input.insets.top
      return CGRect(
        x: 0, y: top, width: view.bounds.width,
        height: max(1, view.bounds.height - top - input.insets.bottom - 58))
    }
    private var fitZoom: CGFloat {
      let b = input.catalog.graph.bounds
      guard !b.isNull else { return 1 }
      return min(
        1,
        max(
          0.0001,
          min((readable.width - 40) / max(1, b.width), (readable.height - 32) / max(1, b.height))))
    }
    private func layoutMap() {
      guard !adjusting, view.bounds.width > 0, readable.height > 1 else { return }
      let graph = input.catalog.graph
      guard !graph.isEmpty else { return }
      let bounds = graph.bounds
      let mid = CGPoint(x: readable.midX, y: readable.midY)
      let busy = scroll.isZooming || scroll.isDragging || scroll.isDecelerating
      if (world != bounds && !busy) || viewport != view.bounds.size || centerOnScreen != mid {
        let old: MusicWebCamera? = firstCamera ? input.catalog.camera : worldCamera
        adjusting = true
        world = bounds
        lastOffset = nil
        viewport = view.bounds.size
        centerOnScreen = mid
        scroll.contentInset = UIEdgeInsets(
          top: mid.y, left: mid.x, bottom: viewport.height - mid.y, right: viewport.width - mid.x)
        let local = CGRect(origin: .zero, size: bounds.size)
        plane.bounds = local
        plane.center = CGPoint(x: local.midX * scroll.zoomScale, y: local.midY * scroll.zoomScale)
        scroll.contentSize = CGSize(
          width: local.width * scroll.zoomScale, height: local.height * scroll.zoomScale)
        scroll.minimumZoomScale = min(0.58, fitZoom)
        let first =
          input.anchor.flatMap(graph.point) ?? graph.order.first.flatMap(graph.point) ?? .zero
        setCamera(old ?? MusicWebCamera(center: first, zoom: 1))
        firstCamera = false
        adjusting = false
      }
      if let command = input.command, command.id != input.catalog.lastViewportCommand {
        input.catalog.lastViewportCommand = command.id
        switch command.movement {
        case .fit:
          setCamera(
            .init(center: CGPoint(x: bounds.midX, y: bounds.midY), zoom: min(0.58, fitZoom)))
        case .zoom(let factor):
          setCamera(.init(center: worldCamera.center, zoom: scroll.zoomScale * factor))
        case .focus(let id):
          if let p = graph.point(for: id) { setCamera(.init(center: p, zoom: 1)) }
        }
      }
      redraw()
    }
    private func setCamera(_ camera: MusicWebCamera) {
      let z = min(scroll.maximumZoomScale, max(scroll.minimumZoomScale, camera.zoom))
      let x = min(world.maxX, max(world.minX, camera.center.x))
      let y = min(world.maxY, max(world.minY, camera.center.y))
      scroll.setZoomScale(z, animated: false)
      scroll.setContentOffset(
        CGPoint(
          x: (x - world.minX) * z - centerOnScreen.x,
          y: (y - world.minY) * z - centerOnScreen.y), animated: false)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { plane }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
      -> Bool
    {
      guard input.selected != nil, let target = touch.view else { return false }
      return target === plane || target === scroll
    }
    @objc private func clearSelection() {
      if input.active() { input.catalog.selected = nil }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { redraw() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { redraw() }
    func scrollViewDidEndZooming(
      _ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat
    ) { layoutMap() }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { layoutMap() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
      if !decelerate { layoutMap() }
    }
    private func onPlane(_ point: CGPoint) -> CGPoint {
      CGPoint(x: point.x - world.minX, y: point.y - world.minY)
    }
    private func redraw() {
      guard !adjusting, !world.isNull, scroll.zoomScale > 0 else { return }
      input.catalog.camera = worldCamera
      let offset = scroll.contentOffset
      if let lastOffset, scroll.zoomScale == lastZoom,
        abs(offset.x - lastOffset.x) < 48, abs(offset.y - lastOffset.y) < 48
      {
        return
      }
      lastOffset = offset
      if lastZoom != scroll.zoomScale {
        scroll.accessibilityValue = Double(scroll.zoomScale).formatted(
          .percent.precision(.fractionLength(0)))
      }
      lastZoom = scroll.zoomScale
      let z = scroll.zoomScale
      let g = input.catalog.graph
      let area = CGRect(
        x: world.minX + (scroll.contentOffset.x - 64) / z,
        y: world.minY + (scroll.contentOffset.y - 64) / z,
        width: (scroll.bounds.width + 128) / z, height: (scroll.bounds.height + 128) / z)
      let visible = g.marks(in: area, zoom: z, lens: input.lens)
      let keep = Set(visible.map(\.key))
      for key in marks.keys where !keep.contains(key) {
        marks.removeValue(forKey: key)?.removeFromSuperview()
      }
      let normal = CGMutablePath()
      let bright = CGMutablePath()
      var hubs: [(String, CGPoint)] = []
      var labels: [MusicWebButton] = []
      var selectedLabel: MusicWebButton?
      for mark in visible {
        let b: MusicWebButton
        if let existing = marks[mark.key] {
          b = existing
        } else {
          b = MusicWebButton()
          let key = mark.key
          b.addAction(UIAction { [weak self] _ in self?.choose(key) }, for: .touchUpInside)
          plane.addSubview(b)
          marks[key] = b
        }
        let p = onPlane(mark.point)
        let item: MusicItem?
        if case .item(let id) = mark.key { item = g.items[id] } else { item = nil }
        let selected = item?.id != nil && item?.id == input.selected
        let major = item == nil || item?.kind == input.lens.itemType
        let side = min(78, max(44, (major ? 64 : 48) * (z < 0.66 ? 0.87 : sqrt(z))))
        b.update(
          mark: mark, store: input.store, origin: input.origin, side: side, selected: selected)
        b.transform = CGAffineTransform(scaleX: 1 / z, y: 1 / z)
        b.center = CGPoint(x: p.x, y: p.y + (b.bounds.height - side) / (2 * z))
        if selected {
          selectedLabel = b
        } else if major {
          labels.insert(b, at: 0)
        } else {
          labels.append(b)
        }
        if let item, item.kind == "MusicAlbum" {
          for id in item.albumArtistIDs ?? [] {
            guard let point = g.point(for: id),
              keep.contains(.item(id)) || item.id == input.selected || id == input.selected
            else { continue }
            addLink(
              from: p, to: onPlane(point), path: selected || id == input.selected ? bright : normal)
          }
        } else if let id = g.artist(for: mark.key) {
          hubs.append((id, p))
        }
      }
      var acceptedLabels: [CGRect] = []
      if let selectedLabel { labels.insert(selectedLabel, at: 0) }
      let artFrames = labels.map(\.artBounds)
      for b in labels {
        let rect = b.labelBounds.insetBy(dx: -2 / z, dy: -1 / z)
        let visible =
          !acceptedLabels.contains(where: rect.intersects)
          && !artFrames.contains(where: rect.intersects)
        b.showLabel(visible)
        if visible { acceptedLabels.append(rect) }
      }
      for (index, hub) in hubs.enumerated() {
        for other in hubs.dropFirst(index + 1) where g.sharesAlbum(hub.0, other.0) {
          addLink(from: hub.1, to: other.1, path: normal)
        }
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      links.lineWidth = 1 / z
      highlighted.lineWidth = 2 / z
      links.strokeColor =
        UIColor.secondaryLabel.withAlphaComponent(input.selected == nil ? 0.5 : 0.24).resolvedColor(
          with: traitCollection
        ).cgColor
      highlighted.strokeColor = view.tintColor.resolvedColor(with: traitCollection).cgColor
      links.path = normal
      highlighted.path = bright
      CATransaction.commit()
    }
    private func addLink(from p: CGPoint, to q: CGPoint, path: CGMutablePath) {
      path.move(to: p)
      path.addQuadCurve(
        to: q,
        control: CGPoint(
          x: (p.x + q.x) / 2 - (q.y - p.y) * 0.08, y: (p.y + q.y) / 2 + (q.x - p.x) * 0.08))
    }
    private func choose(_ key: MusicWebGraph.Key) {
      guard input.active() else { return }
      switch key {
      case .item(let id):
        if input.catalog.graph.items[id] != nil { input.catalog.selected = id }
      case .group(let cell, let stride):
        if stride == 1, let artist = input.catalog.graph.artist(for: key) {
          input.catalog.selected = artist
        }
        let center = input.catalog.graph.center(of: cell, stride: stride)
        let z =
          stride == 1
          ? 1
          : min(
            1, max(scroll.zoomScale * 2, 140 / (CGFloat(stride / 2) * MusicWebCell.pitch.width)))
        setCamera(.init(center: center, zoom: z))
        redraw()
      }
    }
  }
}

private final class MusicWebScrollView: UIScrollView {
  override func touchesShouldCancel(in view: UIView) -> Bool {
    view is MusicWebButton || super.touchesShouldCancel(in: view)
  }
}
