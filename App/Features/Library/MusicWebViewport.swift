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
  let local: MusicWebNeighborhood?
  let revision: Int
  let selected: String?
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let lens: MusicCategory
  let insets: EdgeInsets
  let command: MusicWebCommand?
  let active: () -> Bool
  let open: (MusicItem) -> Void
  let connections: (MusicItem) -> Void
  let enter: (MusicWebGenre) -> Void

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
    private let connection = UIButton(type: .system)
    private var boundsInWorld: CGRect { input.local?.bounds ?? input.catalog.graph.genreBounds }

    private var marks: [MusicWebGraph.Key: MusicWebButton] = [:]
    private var world = CGRect.null
    private var viewport: CGSize = .zero
    private var centerOnScreen: CGPoint = .zero
    private var adjusting = false
    private var firstCamera = true
    private var lastOffset: CGPoint?
    private var lastZoom: CGFloat = 0
    private var worldCamera: MusicWebCamera {
      let target = CGPoint(
        x: scroll.bounds.minX + centerOnScreen.x, y: scroll.bounds.minY + centerOnScreen.y)
      let p = plane.convert(target, from: scroll)
      return MusicWebCamera(
        center: CGPoint(x: world.minX + p.x, y: world.minY + p.y), zoom: scroll.zoomScale)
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
      var config = UIButton.Configuration.plain()
      let symbol = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        .applying(UIImage.SymbolConfiguration(paletteColors: [.label, .secondarySystemBackground]))
      config.image = UIImage(systemName: "link.circle.fill", withConfiguration: symbol)
      config.contentInsets = .zero
      connection.configuration = config
      connection.accessibilityLabel = "Browse connections"
      connection.accessibilityIdentifier = "music-web-connections"
      connection.addAction(
        UIAction { [weak self] _ in
          guard let self, input.active(), let id = input.selected,
            let item = input.catalog.graph.items[id]
          else { return }
          input.connections(item)
        }, for: .touchUpInside)
      connection.isHidden = true
      plane.addSubview(connection)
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
      if scroll.frame != view.bounds {
        lastOffset = nil
        scroll.frame = view.bounds
      }
      layoutMap()
    }
    private var readable: CGRect {
      let top = input.insets.top
      return CGRect(
        x: 0, y: top, width: view.bounds.width,
        height: max(1, view.bounds.height - top - input.insets.bottom - 58))
    }
    private var fitZoom: CGFloat {
      let b = boundsInWorld
      guard !b.isNull else { return 1 }
      return min(
        1,
        max(
          0.0001,
          min((readable.width - 40) / max(1, b.width), (readable.height - 32) / max(1, b.height))))
    }
    private func layoutMap() {
      guard !adjusting, scroll.bounds.size == view.bounds.size, scroll.bounds.width > 0,
        scroll.bounds.height > 0, readable.height > 1
      else { return }
      let graph = input.catalog.graph
      guard !graph.isEmpty else { return }
      let bounds = boundsInWorld
      guard !bounds.isNull else { return }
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
          input.local.flatMap { local in
            (input.selected ?? local.order.first).flatMap(local.point)
          } ?? CGPoint(x: bounds.midX, y: bounds.midY)
        setCamera(
          old ?? MusicWebCamera(center: first, zoom: input.local == nil ? max(0.70, fitZoom) : 1))
        firstCamera = false
        adjusting = false
      }
      if let command = input.command, command.id != input.catalog.lastViewportCommand {
        switch command.movement {
        case .fit:
          setCamera(
            .init(
              center: CGPoint(x: bounds.midX, y: bounds.midY),
              zoom: input.local == nil ? fitZoom : min(0.58, fitZoom)))
        case .zoom(let factor):
          setCamera(.init(center: worldCamera.center, zoom: scroll.zoomScale * factor))
        case .focus(let id):
          guard let p = input.local?.point(for: id) else { return }
          setCamera(.init(center: p, zoom: 1))
        }
        input.catalog.lastViewportCommand = command.id
      }
      redraw()
    }
    private func setCamera(_ camera: MusicWebCamera) {
      let z = min(scroll.maximumZoomScale, max(scroll.minimumZoomScale, camera.zoom))
      let x = min(world.maxX, max(world.minX, camera.center.x))
      let y = min(world.maxY, max(world.minY, camera.center.y))
      scroll.setZoomScale(z, animated: false)
      let target = scroll.convert(onPlane(CGPoint(x: x, y: y)), from: plane)
      scroll.setContentOffset(
        CGPoint(x: target.x - centerOnScreen.x, y: target.y - centerOnScreen.y), animated: false)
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
      let area = plane.convert(scroll.bounds.insetBy(dx: -64, dy: -64), from: scroll)
        .offsetBy(dx: world.minX, dy: world.minY)
      let local = input.local
      let visible =
        local?.marks(in: area, zoom: z, lens: input.lens) ?? g.genreMarks(in: area, zoom: z)
      let keep = Set(visible.map(\.key))
      for key in marks.keys where !keep.contains(key) {
        marks.removeValue(forKey: key)?.removeFromSuperview()
      }
      let normal = CGMutablePath()
      let bright = CGMutablePath()
      var hubs: [(String, CGPoint)] = []
      var labels: [MusicWebButton] = []
      var selectedLabel: MusicWebButton?
      connection.isHidden = true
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
        let side = MusicWebNeighborhood.artworkSize(major: major, zoom: z, cluster: item == nil)
        b.update(
          mark: mark, store: input.store, origin: input.origin, side: side, selected: selected)
        b.transform = CGAffineTransform(scaleX: 1 / z, y: 1 / z)
        b.center = CGPoint(x: p.x, y: p.y + (b.bounds.height - side) / (2 * z))
        if selected {
          selectedLabel = b
          if let item, g.connected(to: item).contains(where: { g.items[$0] != nil }) {
            connection.bounds.size = CGSize(width: 44, height: 44)
            connection.transform = CGAffineTransform(scaleX: 1 / z, y: 1 / z)
            connection.center = CGPoint(
              x: p.x + max(23, side / 2) / z, y: p.y + side / (4 * z))
            connection.isHidden = false
          }
        } else if major {
          labels.insert(b, at: 0)
        } else {
          labels.append(b)
        }
        if let item, item.kind == "MusicAlbum" {
          for id in item.albumArtistIDs ?? [] {
            guard let point = local?.point(for: id)
            else { continue }
            addLink(
              from: p, to: onPlane(point), path: selected || id == input.selected ? bright : normal)
          }
        } else if case .genre(let key) = mark.key {
          for other in g.linkedGenres(for: key)
          where key.identifier < other.identifier && keep.contains(.genre(other)) {
            if let destination = g.genres[other]?.point {
              addLink(from: p, to: onPlane(destination), path: normal)
            }
          }
        } else if let id = local?.artist(for: mark.key) {
          hubs.append((id, p))
        }
      }
      var acceptedLabels: [CGRect] = []
      if let selectedLabel {
        labels.insert(selectedLabel, at: 0)
        plane.bringSubviewToFront(selectedLabel)
        plane.bringSubviewToFront(connection)
      }
      let artFrames = labels.map(\.artBounds)
      for b in labels {
        b.placeGenreCaption(among: artFrames)
        let rect = b.labelBounds.insetBy(dx: -2 / z, dy: -1 / z)
        let visible =
          !acceptedLabels.contains(where: rect.intersects)
          && !artFrames.contains(where: rect.intersects)
        b.showLabel(visible || b === selectedLabel)
        if visible || b === selectedLabel { acceptedLabels.append(rect) }
      }
      for (index, hub) in hubs.enumerated() {
        for other in hubs.dropFirst(index + 1) where local?.sharesAlbum(hub.0, other.0) == true {
          addLink(from: hub.1, to: other.1, path: normal)
        }
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      links.lineWidth = 1.4 / z
      highlighted.lineWidth = 2 / z
      links.strokeColor =
        UIColor.secondaryLabel.withAlphaComponent(input.selected == nil ? 0.68 : 0.38)
        .resolvedColor(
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
      case .genre(let key):
        input.enter(key)
      case .item(let id):
        guard let item = input.catalog.graph.items[id] else { return }
        if input.catalog.selected == id { input.open(item) } else { input.catalog.selected = id }
      case .group(let cell, let stride):
        if input.local == nil, let button = marks[key] {
          let center = CGPoint(
            x: world.minX + button.artBounds.midX, y: world.minY + button.artBounds.midY)
          setCamera(.init(center: center, zoom: min(1, max(scroll.zoomScale * 2, 0.6))))
          redraw()
          return
        }
        guard let local = input.local else { return }
        if stride == 1, let artist = local.artist(for: key) {
          input.catalog.selected = artist
        }
        let center = local.center(of: cell, stride: stride)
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
