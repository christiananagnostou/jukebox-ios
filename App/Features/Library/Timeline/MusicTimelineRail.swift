import SwiftUI
import UIKit

struct MusicTimelineCommand: Identifiable {
  enum Action {
    case zoom(CGFloat)
    case go(MusicReleaseTimeline.Period)
    case page(Int)
  }
  let id = UUID()
  let action: Action
  init(_ action: Action) { self.action = action }
}

struct MusicTimelineRail: UIViewControllerRepresentable {
  let timeline: MusicReleaseTimeline
  let catalog: MusicTimelineCatalog
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let span: ClosedRange<Int>?
  let collage: MusicTimelineCollage?
  let reducedMotion: Bool
  let largeText: Bool
  let command: MusicTimelineCommand?
  let focus: (MusicReleaseTimeline.Period) -> Void
  let open: (MusicItem) -> Void
  @Environment(\.appTheme) private var theme

  func makeUIViewController(context: Context) -> Controller { Controller(self) }
  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.update(self, tint: AppColor.tint.resolve(in: context.environment))
  }

  final class Controller: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private var input: MusicTimelineRail
    private let layout = TimelineLayout()
    private lazy var rail = HorizontalTimelineCollection(frame: .zero, collectionViewLayout: layout)
    private lazy var feedback = UISelectionFeedbackGenerator(view: rail)
    private lazy var decadeFeedback = UIImpactFeedbackGenerator(style: .light, view: rail)
    private let cursor = CAShapeLayer()
    private let spanLine = CAShapeLayer()
    private var haptics = MusicTimelineHaptics()
    private var scrubbing = false
    private var resizing = false
    private var viewport = CGSize.zero
    private var rendered: MusicReleaseTimeline?
    private var albumCollage: TimelineAlbumCollage?
    private var retiring: TimelineAlbumCollage?
    private var lastCommand: UUID?
    private var pinchAnchor: (index: Double, spacing: CGFloat)?
    private var selected: MusicReleaseTimeline.Period?
    private struct MarkerState: Equatable {
      let height: CGFloat
      let cursor: CGFloat
      let span: ClosedRange<CGFloat>?
      let dark: Bool
    }
    private var markers: MarkerState?
    private var markerTint: Color.Resolved?

    init(_ input: MusicTimelineRail) {
      self.input = input
      lastCommand = input.command?.id
      super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
      super.viewDidLoad()
      rail.panGestureRecognizer.maximumNumberOfTouches = 1
      rail.accessibilityIdentifier = "music-timeline"
      rail.register(TimelineCell.self, forCellWithReuseIdentifier: "stop")
      rail.dataSource = self
      rail.delegate = self
      rail.addGestureRecognizer(
        UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
      view.addSubview(rail)
      for layer in [spanLine, cursor] {
        layer.fillColor = nil
        layer.lineCap = .round
        view.layer.addSublayer(layer)
      }
    }

    func update(_ next: MusicTimelineRail, tint: Color.Resolved) {
      let themeChanged = input.theme != next.theme && input.timeline === next.timeline
      input = next
      if markerTint != tint {
        markerTint = tint
        view.tintColor = UIColor(cgColor: tint.cgColor)
        markers = nil
      }
      if themeChanged {
        refreshMarks()
        albumCollage?.theme = next.theme
      }
      applyLayout()
    }

    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      applyLayout()
    }

    private func applyLayout() {
      let size = view.bounds.size
      guard !resizing, size.width > 0, size.height > 0 else { return }
      let differentCatalog = rendered !== input.timeline
      let changed = differentCatalog || viewport != size
      if changed {
        let saved = input.catalog.timelinePosition
        scrubbing = false
        resizing = true
        viewport = size
        rendered = input.timeline
        rail.frame = view.bounds
        layout.spacing = MusicTimelinePosition.spacing(saved.spacing)
        if differentCatalog { rail.reloadData() }
        layout.invalidateLayout()
        rail.layoutIfNeeded()
        let index =
          saved.period.flatMap(input.timeline.index(of:)) ?? input.timeline.initial.flatMap(
            input.timeline.index(of:)) ?? 0
        move(to: Double(index) + saved.fraction)
        resizing = false
        remember()
      }
      updateCollage(animated: !changed && view.window != nil)
      if let command = input.command, command.id != lastCommand {
        lastCommand = command.id
        switch command.action {
        case .zoom(let factor):
          zoom(to: layout.spacing * factor, anchor: center, x: size.width / 2)
        case .go(let period):
          if let index = input.timeline.index(of: period) {
            scrubbing = false
            move(to: Double(index))
            remember()
          }
        case .page(let page):
          albumCollage?.showPage(page, animated: !input.reducedMotion)
        }
      }
      drawCursor()
    }

    private var count: Int { input.timeline.count }
    private var center: Double {
      max(0, min(Double(max(0, count - 1)), rail.contentOffset.x / layout.spacing))
    }
    private func move(to index: Double) {
      let limited = min(Double(max(0, count - 1)), max(0, index))
      rail.setContentOffset(CGPoint(x: limited * layout.spacing, y: 0), animated: false)
    }

    private func remember() {
      guard !resizing, viewport.width > 0 else { return }
      let position = center
      let ordinal = Int(position.rounded())
      guard let period = input.timeline.period(at: ordinal) else { return }
      input.catalog.timelinePosition = MusicTimelinePosition(
        period: period, fraction: position - Double(ordinal),
        spacing: layout.spacing)
      if scrubbing, input.store.selectionHapticsEnabled,
        let tick = haptics.cross(
          input.timeline.year(at: position), at: CACurrentMediaTime())
      {
        switch tick {
        case .year: feedback.selectionChanged()
        case .decade: decadeFeedback.impactOccurred(intensity: 0.72)
        }
      }
      if period != selected {
        selected = period
        DispatchQueue.main.async { [weak self] in
          guard let self, selected == period else { return }
          input.focus(period)
        }
      }
      drawCursor()
    }

    private func drawCursor() {
      guard viewport.width > 0 else { return }
      let y = MusicTimelinePageLayout.rulerY(height: viewport.height)
      let span = input.span.flatMap { years -> ClosedRange<Int>? in
        guard let first = input.timeline.index(of: .year(years.lowerBound)),
          let last = input.timeline.index(of: .year(years.upperBound))
        else { return nil }
        return first...last
      }
      let marks = layout.ruler.markers(
        focus: input.collage.flatMap { input.timeline.index(of: $0.period) },
        artistSpan: span, offset: rail.contentOffset.x)
      let next = MarkerState(height: y, cursor: marks.cursor, span: marks.artist,
        dark: view.traitCollection.userInterfaceStyle == .dark)
      guard markers != next else { return }
      markers = next
      let marker = UIBezierPath()
      marker.move(to: CGPoint(x: marks.cursor, y: y - 10))
      marker.addLine(to: CGPoint(x: marks.cursor, y: y + 7))
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      cursor.path = marker.cgPath
      cursor.strokeColor = view.tintColor.cgColor
      cursor.lineWidth = 3
      if let span = marks.artist {
        let line = UIBezierPath()
        line.move(to: CGPoint(x: span.lowerBound, y: y))
        line.addLine(to: CGPoint(x: span.upperBound, y: y))
        spanLine.path = line.cgPath
        spanLine.strokeColor = view.tintColor.withAlphaComponent(0.65).cgColor
        spanLine.lineWidth = 3
      } else {
        spanLine.path = nil
      }
      CATransaction.commit()
    }

    private func stackFrame(_ period: MusicReleaseTimeline.Period) -> CGRect {
      let y = MusicTimelinePageLayout.rulerY(height: viewport.height)
      let index = input.timeline.index(of: period).map(Double.init) ?? center
      let x = layout.ruler.x(for: index, offset: rail.contentOffset.x)
      return MusicTimelineMark.artworkFrame(at: x, rulerY: y, spacing: layout.spacing)
    }

    private func updateCollage(animated: Bool) {
      let selection = input.collage
      let previous = albumCollage
      if let previous, previous.timeline === input.timeline, let selection,
        previous.period == selection.period
      {
        previous.update(size: viewport, selection: selection, largeText: input.largeText)
        return
      }
      guard previous != nil || selection != nil else { return }
      retiring?.removeFromSuperview()
      retiring = nil
      albumCollage = nil
      if let previous {
        previous.isUserInteractionEnabled = false
        previous.accessibilityElementsHidden = true
        previous.onAlbumAction = nil
        if animated && selection == nil {
          retiring = previous
          previous.transition(
            opening: false, stack: stackFrame(previous.period), reducedMotion: input.reducedMotion
          ) { [weak self, weak previous] in
            previous?.removeFromSuperview()
            if self?.retiring === previous { self?.retiring = nil }
          }
        } else {
          previous.removeFromSuperview()
        }
      }
      if let selection {
        let collection = TimelineAlbumCollage(
          timeline: input.timeline, selection: selection, store: input.store, origin: input.origin,
          theme: input.theme)
        view.addSubview(collection)
        albumCollage = collection
        collection.update(size: viewport, selection: selection, largeText: input.largeText)
        collection.onAlbumAction = { [weak self, weak collection] album, action in
          guard let self, let collection, albumCollage === collection else { return }
          input.catalog.timelineCollage = MusicTimelineCollage(
            period: collection.period, albumID: album.id)
          if action == .open { input.open(album) }
        }
        if animated {
          collection.transition(
            opening: true, stack: stackFrame(selection.period), reducedMotion: input.reducedMotion)
        }
      }
      refreshMarks()
    }

    private func refreshMarks() {
      for cell in rail.visibleCells {
        if let index = rail.indexPath(for: cell)?.item { configure(cell, at: index) }
      }
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
      let x = gesture.location(in: view).x
      switch gesture.state {
      case .began:
        input.catalog.timelineCollage = nil
        scrubbing = false
        pinchAnchor = (layout.ruler.index(at: x, offset: rail.contentOffset.x), layout.spacing)
      case .changed:
        if let anchor = pinchAnchor {
          zoom(to: anchor.spacing * gesture.scale, anchor: anchor.index, x: x)
        }
      case .ended, .cancelled, .failed: pinchAnchor = nil
      default: break
      }
    }

    private func zoom(to proposed: CGFloat, anchor: Double, x: CGFloat) {
      scrubbing = false
      resizing = true
      let spacing = MusicTimelinePosition.spacing(proposed)
      if spacing != layout.spacing {
        layout.spacing = spacing
        layout.invalidateLayout()
        rail.layoutIfNeeded()
      }
      let target = layout.ruler.x(for: anchor) - x
      move(to: target / spacing)
      resizing = false
      remember()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
      guard pinchAnchor == nil else { return }
      input.catalog.timelineCollage = nil
      scrubbing = input.store.selectionHapticsEnabled
      guard scrubbing else { return }
      haptics.begin(at: input.timeline.year(at: center))
      feedback.prepare()
      decadeFeedback.prepare()
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { remember() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
      if !decelerate { scrubbing = false }
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { scrubbing = false }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int)
      -> Int
    { count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
      -> UICollectionViewCell
    {
      let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "stop", for: indexPath)
      configure(cell, at: indexPath.item)
      if let item = cell as? TimelineCell {
        item.activate = { [weak self, weak item] in
          guard let self, let item, let current = rail.indexPath(for: item) else { return }
          activate(at: current.item)
        }
      }
      return cell
    }
    private func configure(_ cell: UICollectionViewCell, at index: Int) {
      guard let period = input.timeline.period(at: index) else { return }
      let albums = input.timeline.albums(in: period)
      let focused = input.collage?.period == period
      let mark = MusicTimelineMark(
        albums: albums, period: period, focused: focused, showArtwork: input.collage == nil,
        store: input.store, origin: input.origin)
      cell.contentConfiguration = UIHostingConfiguration {
        mark.foregroundStyle(AppColor.foreground).environment(\.appTheme, input.theme)
      }.margins(.all, 0)
      cell.isAccessibilityElement = true
      cell.accessibilityLabel = period.title
      cell.accessibilityValue = albums.count == 1 ? albums[0].title : "\(albums.count) albums"
      cell.accessibilityTraits = focused ? [.button, .selected] : .button
      cell.accessibilityHint =
        albums.count == 1
        ? "Open album"
        : (albums.isEmpty
          ? "Move to year" : (focused ? "Close albums" : "Show albums for this year"))
      cell.accessibilityIdentifier = "timeline-year-" + period.title
    }

    private func activate(at index: Int) {
      guard let period = input.timeline.period(at: index) else { return }
      let albums = input.timeline.albums(in: period)
      if albums.count == 1 {
        input.open(albums[0])
      } else if let first = albums.first {
        input.catalog.timelineCollage =
          input.catalog.timelineCollage?.period == period
          ? nil : MusicTimelineCollage(period: period, albumID: first.id)
      } else {
        input.catalog.timelineCollage = nil
        scrubbing = false
        move(to: Double(index))
        remember()
      }
    }
  }
}

private final class TimelineLayout: UICollectionViewLayout {
  var spacing = MusicTimelinePosition().spacing
  var ruler: MusicTimelineRuler {
    MusicTimelineRuler(width: collectionView?.bounds.width ?? 0, spacing: spacing)
  }
  private var count: Int {
    guard let collectionView, collectionView.numberOfSections > 0 else { return 0 }
    return collectionView.numberOfItems(inSection: 0)
  }
  override var collectionViewContentSize: CGSize {
    let size = collectionView?.bounds.size ?? .zero
    return CGSize(width: size.width + CGFloat(max(0, count - 1)) * spacing, height: size.height)
  }
  override func shouldInvalidateLayout(forBoundsChange bounds: CGRect) -> Bool {
    collectionView?.bounds.size != bounds.size
  }
  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]?
  {
    ruler.visibleIndices(in: rect, count: count).compactMap {
      layoutAttributesForItem(at: IndexPath(item: $0, section: 0))
    }
  }
  override func layoutAttributesForItem(at indexPath: IndexPath)
    -> UICollectionViewLayoutAttributes?
  {
    guard let collectionView else { return nil }
    let cell = UICollectionViewLayoutAttributes(forCellWith: indexPath)
    cell.frame = CGRect(
      x: ruler.x(for: Double(indexPath.item)) - spacing / 2,
      y: 0, width: spacing, height: collectionView.bounds.height)
    return cell
  }
}
