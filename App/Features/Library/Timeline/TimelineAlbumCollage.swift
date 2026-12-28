import SwiftUI
import UIKit

@MainActor
final class TimelineAlbumCollage: HorizontalTimelineCollection, UICollectionViewDataSource,
  UICollectionViewDelegate
{
  let timeline: MusicReleaseTimeline
  let period: MusicReleaseTimeline.Period
  private let albums: [MusicItem]
  private let store: PlayerStore
  private let origin: PlaybackOrigin?
  private let tiles = AlbumPageLayout()
  private var anchor: String
  private var pagingTo: Int?
  var theme: ThemeChoice {
    didSet {
      guard oldValue != theme else { return }
      for case let cell as TimelineCell in visibleCells {
        if let index = indexPath(for: cell)?.item { configure(cell, at: index) }
      }
    }
  }
  enum AlbumAction { case focus, open }
  var onAlbumAction: ((MusicItem, AlbumAction) -> Void)?

  init(
    timeline: MusicReleaseTimeline, selection: MusicTimelineCollage, store: PlayerStore,
    origin: PlaybackOrigin?, theme: ThemeChoice
  ) {
    self.timeline = timeline
    period = selection.period
    albums = timeline.albums(in: selection.period)
    anchor = selection.albumID
    self.store = store
    self.origin = origin
    self.theme = theme
    super.init(frame: .zero, collectionViewLayout: tiles)
    isPagingEnabled = true
    accessibilityIdentifier = "timeline-collage"
    register(TimelineCell.self, forCellWithReuseIdentifier: "album")
    dataSource = self
    delegate = self
  }
  required init?(coder: NSCoder) { nil }

  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    super.point(inside: point, with: event) && !tiles.metrics.ruler.contains(point.y)
  }

  func update(size: CGSize, selection: MusicTimelineCollage, largeText: Bool) {
    let metrics = MusicTimelinePageLayout(size: size, count: albums.count, largeText: largeText)
    let resized = tiles.metrics != metrics
    let previous = anchor
    guard resized || previous != selection.albumID else { return }
    anchor = selection.albumID
    if resized {
      frame = CGRect(origin: .zero, size: size)
      tiles.metrics = metrics
      tiles.invalidateLayout()
      reloadData()
      layoutIfNeeded()
    }
    if let index = timeline.albumIndex(anchor, in: period) {
      let x = CGFloat(metrics.page(containing: index)) * size.width
      if abs(contentOffset.x - x) > 0.5 {
        pagingTo = nil
        setContentOffset(CGPoint(x: x, y: 0), animated: false)
        layoutIfNeeded()
      }
    }
    if !resized {
      for key in [previous, anchor] {
        if let i = timeline.albumIndex(key, in: period),
          let cell = cellForItem(at: IndexPath(item: i, section: 0)) as? TimelineCell
        {
          configure(cell, at: i)
        }
      }
    }
  }

  func showPage(_ page: Int, animated: Bool) {
    guard (0..<tiles.metrics.pages).contains(page) else { return }
    pagingTo = page
    setContentOffset(CGPoint(x: CGFloat(page) * bounds.width, y: 0), animated: animated)
    if !animated { publishPage() }
  }

  func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { pagingTo = nil }
  func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { publishPage() }
  func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { publishPage() }
  func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
    if !decelerate { publishPage() }
  }

  private func publishPage() {
    guard bounds.width > 0 else { return }
    let page = Int((contentOffset.x / bounds.width).rounded())
    if let pagingTo, pagingTo != page { return }
    pagingTo = nil
    let current = timeline.albumIndex(anchor, in: period)
    if let next = tiles.metrics.anchor(on: page, keeping: current), next != current {
      onAlbumAction?(albums[next], .focus)
    }
  }

  func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int)
    -> Int
  { albums.count }
  func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath)
    -> UICollectionViewCell
  {
    let cell = dequeueReusableCell(withReuseIdentifier: "album", for: indexPath)
    if let tile = cell as? TimelineCell {
      configure(tile, at: indexPath.item)
      tile.activate = { [weak self, weak tile] in
        guard let self, let tile, let i = self.indexPath(for: tile)?.item,
          albums.indices.contains(i)
        else { return }
        onAlbumAction?(albums[i], .open)
      }
    }
    return cell
  }

  private func configure(_ cell: TimelineCell, at index: Int) {
    let album = albums[index]
    let selected = album.id == anchor
    let caption = tiles.metrics.captionHeight
    cell.contentConfiguration = UIHostingConfiguration {
      TimelineAlbumTile(
        album: album, store: store, origin: origin, selected: selected, caption: caption)
        .foregroundStyle(AppColor.foreground).environment(\.appTheme, theme)
    }.margins(.all, 0)
    cell.isAccessibilityElement = true
    cell.accessibilityLabel = album.title
    cell.accessibilityValue = [album.artist, period.title].filter { !$0.isEmpty }.joined(
      separator: ", ")
    cell.accessibilityHint = "Open album"
    cell.accessibilityTraits = selected ? [.button, .selected] : .button
    cell.accessibilityIdentifier = "timeline-album-" + album.id
  }

  func transition(
    opening: Bool, stack: CGRect, reducedMotion: Bool, completion: (() -> Void)? = nil
  ) {
    layoutIfNeeded()
    let cells = visibleCells.sorted {
      ($0.frame.midX, $0.frame.midY) < ($1.frame.midX, $1.frame.midY)
    }
    guard !cells.isEmpty else {
      completion?()
      return
    }
    let duration = reducedMotion ? 0.14 : (opening ? 0.30 : 0.20)
    for (order, cell) in cells.enumerated() {
      let face = cell.contentView
      let rest = cell.convert(cell.bounds, to: superview)
      let art = min(rest.width, max(1, rest.height - tiles.metrics.captionHeight))
      let scale = min(1, stack.width / max(1, art))
      let offset = (art - rest.height) / 2
      let folded =
        reducedMotion
        ? .identity
        : CGAffineTransform(
          translationX: stack.midX - rest.midX,
          y: stack.midY - rest.midY - scale * offset
        ).scaledBy(x: scale, y: scale)
      if opening {
        face.transform = folded
        face.alpha = 0
      }
      let delay = reducedMotion || !opening ? 0 : Double(min(5, order)) * 0.012
      UIView.animate(
        withDuration: duration, delay: delay,
        options: [
          .beginFromCurrentState, .allowUserInteraction, opening ? .curveEaseOut : .curveEaseInOut,
        ]
      ) {
        face.transform = opening ? .identity : folded
        face.alpha = opening ? 1 : 0
      } completion: { _ in
        if order == cells.count - 1 { completion?() }
      }
    }
  }
}

private final class AlbumPageLayout: UICollectionViewLayout {
  var metrics = MusicTimelinePageLayout(size: .zero, count: 0, largeText: false)
  override var collectionViewContentSize: CGSize {
    CGSize(width: metrics.size.width * CGFloat(metrics.pages), height: metrics.size.height)
  }
  override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]?
  {
    metrics.visibleAlbums(in: rect).compactMap {
      layoutAttributesForItem(at: IndexPath(item: $0, section: 0))
    }
  }
  override func layoutAttributesForItem(at indexPath: IndexPath)
    -> UICollectionViewLayoutAttributes?
  {
    let a = UICollectionViewLayoutAttributes(forCellWith: indexPath)
    a.frame = metrics.frame(for: indexPath.item)
    return a
  }
}

private struct TimelineAlbumTile: View {
  let album: MusicItem
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let selected: Bool
  let caption: CGFloat
  var body: some View {
    GeometryReader { geometry in
      let side = min(geometry.size.width, max(1, geometry.size.height - caption))
      VStack(spacing: 0) {
        CatalogCover(store: store, item: album, origin: origin)
          .frame(width: side, height: side)
          .overlay {
            if selected {
              RoundedRectangle(cornerRadius: AppRadius.artwork)
                .strokeBorder(AppColor.tint, lineWidth: 2)
            }
          }
        if caption > 0 {
          Text(album.title).font(AppType.secondary.weight(selected ? .semibold : .regular))
            .lineLimit(2).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .frame(height: caption - 2, alignment: .top)
            .padding(.top, AppSpacing.hair)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }.accessibilityHidden(true)
  }
}
