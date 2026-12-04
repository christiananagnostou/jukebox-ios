import SwiftUI
import UIKit

struct MusicTimelineCommand: Identifiable {
  enum Action {
    case zoom(CGFloat)
    case go(MusicReleaseTimeline.Period)
    case expand(MusicReleaseTimeline.Period)
    case collapse
  }
  let id = UUID()
  let action: Action
  init(_ action: Action) { self.action = action }
}

struct MusicTimelineRail: UIViewControllerRepresentable {
  struct Selection: Equatable {
    let stop: MusicReleaseTimeline.Stop
    let expanded: MusicReleaseTimeline.Period?
  }

  static let rulerHeightFraction: CGFloat = 0.67
  let timeline: MusicReleaseTimeline
  let catalog: MusicWebCatalog
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let span: ClosedRange<Int>?
  let command: MusicTimelineCommand?
  let focus: (Selection) -> Void
  let open: (MusicItem) -> Void

  func makeUIViewController(context: Context) -> Controller { Controller(self) }
  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.update(self)
  }

  final class Controller: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private var input: MusicTimelineRail
    private let layout = TimelineLayout()
    private lazy var rail = HorizontalTimelineCollection(frame: .zero, collectionViewLayout: layout)
    private lazy var feedback = UISelectionFeedbackGenerator(view: rail)
    private lazy var decadeFeedback = UIImpactFeedbackGenerator(style: .medium, view: rail)
    private let cursor = CAShapeLayer()
    private let spanLine = CAShapeLayer()
    private var haptics = MusicTimelineHaptics()
    private var scrubbing = false
    private var resizing = false
    private var viewport = CGSize.zero
    private var rendered: MusicReleaseTimeline?
    private var expanded: MusicReleaseTimeline.Period?
    private var lastCommand: UUID?
    private var pinchAnchor: (index: Double, spacing: CGFloat)?
    private var selected: Selection?

    init(_ input: MusicTimelineRail) {
      self.input = input
      lastCommand = input.command?.id
      super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
      super.viewDidLoad()
      rail.backgroundColor = .clear
      rail.semanticContentAttribute = .forceLeftToRight
      rail.contentInsetAdjustmentBehavior = .never
      rail.alwaysBounceVertical = false
      rail.isDirectionalLockEnabled = true
      rail.panGestureRecognizer.maximumNumberOfTouches = 1
      rail.showsHorizontalScrollIndicator = false
      rail.showsVerticalScrollIndicator = false
      rail.scrollsToTop = false
      rail.accessibilityIdentifier = "music-timeline"
      rail.allowsSelection = false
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

    func update(_ next: MusicTimelineRail) {
      input = next
      if isViewLoaded { applyLayout() }
    }
    override func viewDidLayoutSubviews() {
      super.viewDidLayoutSubviews()
      applyLayout()
    }

    private func applyLayout() {
      let size = view.bounds.size
      guard !resizing, size.width > 0, size.height > 0 else { return }
      if rendered !== input.timeline || viewport != size {
        let saved = input.catalog.timelinePosition
        scrubbing = false
        resizing = true
        viewport = size
        rendered = input.timeline
        rail.frame = view.bounds
        expanded = saved.expanded.flatMap { input.timeline.albums(in: $0).count > 1 ? $0 : nil }
        layout.spacing = MusicTimelinePosition.spacing(saved.spacing)
        rail.reloadData()
        layout.invalidateLayout()
        rail.layoutIfNeeded()
        let index =
          saved.stop.flatMap(index) ?? expanded.flatMap { index(.period($0)) } ?? input.timeline
          .initial.flatMap(index) ?? 0
        move(to: Double(index) + saved.fraction)
        resizing = false
        remember()
      }
      if let command = input.command, command.id != lastCommand {
        lastCommand = command.id
        switch command.action {
        case .zoom(let factor): zoom(to: layout.spacing * factor, anchor: center, x: size.width / 2)
        case .go(let period): show(.period(period), expanding: nil)
        case .expand(let period): expand(period)
        case .collapse: if let expanded { show(.period(expanded), expanding: nil) }
        }
      }
      drawCursor()
    }

    private var count: Int { input.timeline.count(expanding: expanded) }
    private var center: Double {
      max(0, min(Double(max(0, count - 1)), rail.contentOffset.x / layout.spacing))
    }
    private func index(_ stop: MusicReleaseTimeline.Stop) -> Int? {
      input.timeline.index(of: stop, expanding: expanded)
    }
    private func move(to index: Double) {
      let limited = min(Double(max(0, count - 1)), max(0, index))
      rail.setContentOffset(CGPoint(x: limited * layout.spacing, y: 0), animated: false)
    }

    private func remember() {
      guard !resizing, viewport.width > 0 else { return }
      let position = center
      let ordinal = Int(position.rounded())
      guard let stop = input.timeline.stop(at: ordinal, expanding: expanded) else { return }
      input.catalog.timelinePosition = MusicTimelinePosition(
        stop: stop, fraction: position - Double(ordinal), expanded: expanded,
        spacing: layout.spacing)
      if scrubbing,
        let tick = haptics.cross(
          input.timeline.year(at: position, expanding: expanded), at: CACurrentMediaTime())
      {
        switch tick {
        case .year: feedback.selectionChanged()
        case .decade: decadeFeedback.impactOccurred(intensity: 0.72)
        }
      }
      let selection = Selection(stop: stop, expanded: expanded)
      if selection != selected {
        selected = selection
        DispatchQueue.main.async { [weak self] in
          guard let self, selected == selection else { return }
          input.focus(selection)
        }
      }
      drawCursor()
    }

    private func drawCursor() {
      guard viewport.width > 0 else { return }
      let y = viewport.height * MusicTimelineRail.rulerHeightFraction
      let x = viewport.width / 2
      let marker = UIBezierPath()
      marker.move(to: CGPoint(x: x, y: y + 33))
      marker.addLine(to: CGPoint(x: x, y: y + 40))
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      cursor.path = marker.cgPath
      cursor.strokeColor = view.tintColor.cgColor
      cursor.lineWidth = 3
      if let span = input.span, let first = index(.period(.year(span.lowerBound))),
        let last = index(.period(.year(span.upperBound)))
      {
        let start = x + Double(first) * layout.spacing - rail.contentOffset.x
        let extra =
          expanded == .year(span.upperBound)
          ? input.timeline.albums(in: .year(span.upperBound)).count : 0
        let end = x + Double(last + extra) * layout.spacing - rail.contentOffset.x
        let line = UIBezierPath()
        if end >= 0 && start <= viewport.width {
          line.move(to: CGPoint(x: max(0, start), y: y))
          line.addLine(to: CGPoint(x: min(viewport.width, max(start + 2, end)), y: y))
        }
        spanLine.path = line.cgPath
        spanLine.strokeColor = view.tintColor.withAlphaComponent(0.65).cgColor
        spanLine.lineWidth = 3
      } else {
        spanLine.path = nil
      }
      CATransaction.commit()
    }

    private func show(
      _ stop: MusicReleaseTimeline.Stop, expanding group: MusicReleaseTimeline.Period?
    ) {
      scrubbing = false
      resizing = true
      if group != expanded {
        expanded = group
        if group != nil { layout.spacing = max(60, layout.spacing) }
        rail.reloadData()
        layout.invalidateLayout()
        rail.layoutIfNeeded()
      }
      if let target = index(stop) { move(to: Double(target)) }
      resizing = false
      remember()
    }

    private func expand(_ period: MusicReleaseTimeline.Period) {
      let albums = input.timeline.albums(in: period)
      guard albums.count > 1 else { return }
      show(.album(albums[0].id), expanding: period)
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
      let x = gesture.location(in: view).x
      switch gesture.state {
      case .began:
        scrubbing = false
        pinchAnchor = (
          (rail.contentOffset.x + x - viewport.width / 2) / layout.spacing, layout.spacing
        )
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
      layout.spacing = spacing
      layout.invalidateLayout()
      rail.layoutIfNeeded()
      let target = MusicTimelinePosition.offset(
        anchoring: anchor, at: x, width: viewport.width, spacing: spacing)
      move(to: target / spacing)
      resizing = false
      remember()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
      guard pinchAnchor == nil else { return }
      scrubbing = true
      haptics.begin(at: input.timeline.year(at: center, expanding: expanded))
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
      guard let stop = input.timeline.stop(at: index, expanding: expanded),
        let period = input.timeline.period(of: stop)
      else { return }
      let individual: Bool
      let albums: [MusicItem]
      switch stop {
      case .period:
        individual = false
        albums = input.timeline.albums(in: period)
      case .album:
        individual = true
        albums = input.timeline.album(at: stop).map { [$0] } ?? []
      }
      let mark = MusicTimelineMark(
        albums: albums, period: period, individual: individual,
        store: input.store, origin: input.origin)
      cell.contentConfiguration = UIHostingConfiguration { mark }.margins(.all, 0)
      cell.isAccessibilityElement = true
      cell.accessibilityLabel = individual ? albums.first?.title : period.title
      cell.accessibilityValue =
        individual ? period.title : (albums.count == 1 ? albums[0].title : "\(albums.count) albums")
      cell.accessibilityTraits = .button
      cell.accessibilityHint =
        individual || albums.count == 1
        ? "Open album"
        : (albums.isEmpty
          ? "Move to year"
          : (expanded == period ? "Collapse year" : "Expand albums along the timeline"))
      switch stop {
      case .album(let id): cell.accessibilityIdentifier = "timeline-album-" + id
      case .period: cell.accessibilityIdentifier = "timeline-year-" + period.title
      }
    }

    private func activate(at index: Int) {
      guard let stop = input.timeline.stop(at: index, expanding: expanded) else { return }
      if let album = input.timeline.album(at: stop) {
        show(stop, expanding: expanded)
        input.open(album)
      } else if case .period(let period) = stop {
        if period == expanded || input.timeline.albums(in: period).isEmpty {
          show(stop, expanding: nil)
        } else {
          expand(period)
        }
      }
    }
  }
}

private final class HorizontalTimelineCollection: UICollectionView {
  override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
    if recognizer === panGestureRecognizer {
      let velocity = panGestureRecognizer.velocity(in: self)
      if abs(velocity.y) > abs(velocity.x) { return false }
    }
    return super.gestureRecognizerShouldBegin(recognizer)
  }
}

private final class TimelineCell: UICollectionViewCell {
  var activate: (() -> Void)?
  override init(frame: CGRect) {
    super.init(frame: frame)
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
  }
  required init?(coder: NSCoder) { nil }
  @objc private func tap() { activate?() }
  override func accessibilityActivate() -> Bool {
    guard let activate else { return false }
    activate()
    return true
  }
}

private final class TimelineLayout: UICollectionViewLayout {
  var spacing: CGFloat = 84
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
    guard let collectionView, count > 0 else { return [] }
    let origin = (collectionView.bounds.width - spacing) / 2
    let first = max(0, Int(floor((rect.minX - origin) / spacing)))
    let end = min(count, Int(ceil((rect.maxX - origin) / spacing)))
    guard first < end else { return [] }
    return (first..<end).compactMap { layoutAttributesForItem(at: IndexPath(item: $0, section: 0)) }
  }
  override func layoutAttributesForItem(at indexPath: IndexPath)
    -> UICollectionViewLayoutAttributes?
  {
    guard let collectionView else { return nil }
    let cell = UICollectionViewLayoutAttributes(forCellWith: indexPath)
    cell.frame = CGRect(
      x: (collectionView.bounds.width - spacing) / 2 + CGFloat(indexPath.item) * spacing,
      y: 0, width: spacing, height: collectionView.bounds.height)
    return cell
  }
}
