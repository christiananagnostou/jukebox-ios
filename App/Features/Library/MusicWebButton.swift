import SwiftUI
import UIKit

final class MusicWebButton: UIButton {
  private let art = UIView()
  private let caption = UILabel()
  private var imageIDs: [String] = []
  private var imageTags: [String?] = []
  private var origin: PlaybackOrigin?
  private var host: UIView?
  private var captionWidth: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    isAccessibilityElement = true
    art.isUserInteractionEnabled = false
    addSubview(art)
    caption.textAlignment = .center
    caption.textColor = .label
    caption.adjustsFontForContentSizeCategory = true
    caption.lineBreakMode = .byTruncatingTail
    addSubview(caption)
  }
  required init?(coder: NSCoder) { nil }

  func update(
    mark: MusicWebGraph.Mark, store: PlayerStore, origin: PlaybackOrigin?, side: CGFloat,
    selected: Bool
  ) {
    let ids = mark.covers.map(\.id)
    let tags = mark.covers.map(\.imageTag)
    if host == nil || ids != imageIDs || tags != imageTags || origin != self.origin {
      host?.removeFromSuperview()
      imageIDs = ids
      imageTags = tags
      self.origin = origin
      let content = UIHostingConfiguration {
        MusicWebArtwork(covers: mark.covers, store: store, origin: origin)
      }.margins(.all, 0).makeContentView()
      content.backgroundColor = .clear
      content.isUserInteractionEnabled = false
      content.accessibilityElementsHidden = true
      art.addSubview(content)
      host = content
    }
    let text = mark.title
    let count = mark.count.map { $0 == 1 ? "1 album" : "\($0) albums" }
    let captionText = count.map { text + "\n" + $0 } ?? text
    if caption.text != captionText { caption.text = captionText }
    let artist = mark.covers.first?.kind == "MusicArtist"
    let font = UIFont.preferredFont(
      forTextStyle: artist ? .subheadline : .caption1, compatibleWith: traitCollection)
    if caption.font != font { caption.font = font }
    caption.numberOfLines = count == nil ? 1 : 2
    let width = max(side, min(132, side * 1.7))
    let labelHeight = ceil(font.lineHeight) * CGFloat(caption.numberOfLines)
    bounds.size = CGSize(width: width, height: side + 4 + labelHeight)
    art.frame = CGRect(x: (width - side) / 2, y: 0, width: side, height: side)
    host?.frame = art.bounds
    art.layer.cornerRadius = artist ? side / 2 : MusicUI.artworkRadius
    art.layer.borderColor = tintColor.resolvedColor(with: traitCollection).cgColor
    art.layer.borderWidth = selected ? 2 : 0
    caption.frame = CGRect(x: 0, y: side + 4, width: width, height: labelHeight)
    captionWidth = min(width, ceil(caption.intrinsicContentSize.width))
    accessibilityLabel = text
    accessibilityTraits = selected ? [.button, .selected] : [.button]
    switch mark.key {
    case .item(let id):
      accessibilityValue = artist ? "Artist" : "Album"
      accessibilityHint = "Select to see details and connections"
      accessibilityIdentifier = "music-web-item-" + id
    case .group(let cell, let stride):
      accessibilityValue = count
      accessibilityHint = "Zoom in to explore"
      accessibilityIdentifier = "music-web-group-\(cell.x)-\(cell.y)-\(stride)"
    }
  }
  var labelBounds: CGRect {
    caption.frame.insetBy(dx: max(0, (bounds.width - captionWidth) / 2), dy: 0).offsetBy(
      dx: frame.minX, dy: frame.minY)
  }
  var artBounds: CGRect { art.frame.offsetBy(dx: frame.minX, dy: frame.minY) }
  func showLabel(_ visible: Bool) { caption.isHidden = !visible }
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    art.frame.contains(point) || (!caption.isHidden && caption.frame.contains(point))
  }
}

private struct MusicWebArtwork: View {
  let covers: [MusicItem]
  let store: PlayerStore
  let origin: PlaybackOrigin?
  var body: some View {
    GeometryReader { proxy in
      let size = min(proxy.size.width, proxy.size.height)
      let offset = covers.count > 1 ? size * 0.09 : 0
      let side = size - offset * CGFloat(max(0, covers.count - 1))
      ZStack(alignment: .topLeading) {
        if covers.isEmpty {
          Image(systemName: "square.stack").frame(width: size, height: size)
            .background(MusicUI.quiet, in: .rect(cornerRadius: MusicUI.artworkRadius))
        }
        ForEach(Array(covers.enumerated().reversed()), id: \.element.id) { i, item in
          CatalogCover(store: store, item: item, origin: origin)
            .frame(width: side, height: side)
            .offset(x: offset * CGFloat(i), y: offset * CGFloat(covers.count - 1 - i))
        }
      }
    }.accessibilityHidden(true)
  }
}
