import SwiftUI
import UIKit

final class MusicWebButton: UIButton {
  private let art = UIView()
  private let caption = UILabel()
  private let disclosure = UIImageView(image: UIImage(systemName: "chevron.forward.circle.fill"))
  private var imageIDs: [String] = []
  private var imageTags: [String?] = []
  private var origin: PlaybackOrigin?
  private var host: UIView?
  private var captionWidth: CGFloat = 0
  private var genreLabel = false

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
    disclosure.tintColor = .label
    disclosure.backgroundColor = .systemBackground
    disclosure.clipsToBounds = true
    disclosure.isUserInteractionEnabled = false
    disclosure.accessibilityElementsHidden = true
    addSubview(disclosure)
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
    if case .genre = mark.key { genreLabel = true } else { genreLabel = false }
    let text = mark.title
    let count = mark.count.map { n in
      if mark.countCategory == .artists { return n == 1 ? "1 artist" : "\(n) artists" }
      return n == 1 ? "1 album" : "\(n) albums"
    }
    let captionText = genreLabel ? text : count.map { text + "\n" + $0 } ?? text
    if caption.text != captionText { caption.text = captionText }
    let artist = mark.covers.first?.kind == "MusicArtist" && mark.count == nil
    let font = UIFont.preferredFont(
      forTextStyle: artist ? .subheadline : .caption1, compatibleWith: traitCollection)
    if caption.font != font { caption.font = font }
    caption.numberOfLines = genreLabel || count == nil ? 1 : 2
    let titleWidth =
      genreLabel ? ceil((text as NSString).size(withAttributes: [.font: font]).width) + 10 : 0
    let width = genreLabel ? max(side, min(136, titleWidth)) : max(side, min(132, side * 1.7))
    let labelHeight = ceil(font.lineHeight) * CGFloat(caption.numberOfLines)
    bounds.size = CGSize(width: width, height: side + 4 + labelHeight)
    art.frame = CGRect(x: (width - side) / 2, y: 0, width: side, height: side)
    host?.frame = art.bounds
    art.layer.cornerRadius = artist ? side / 2 : MusicUI.artworkRadius
    art.layer.borderColor = tintColor.resolvedColor(with: traitCollection).cgColor
    art.layer.borderWidth = selected ? 2 : 0
    caption.frame = CGRect(x: 0, y: side + 4, width: width, height: labelHeight)
    if genreLabel {
      let pill = min(width, titleWidth)
      caption.frame = CGRect(
        x: (width - pill) / 2, y: side - 5, width: pill, height: labelHeight + 4)
    }
    captionWidth = min(width, ceil(caption.intrinsicContentSize.width))
    disclosure.isHidden = !selected
    disclosure.frame = CGRect(x: art.frame.maxX - 15, y: -3, width: 18, height: 18)
    disclosure.layer.cornerRadius = 9
    caption.backgroundColor = selected || genreLabel ? .secondarySystemBackground : .clear
    caption.layer.cornerRadius = genreLabel ? 6 : selected ? 4 : 0
    caption.clipsToBounds = true
    accessibilityLabel = text
    accessibilityTraits = selected ? [.button, .selected] : [.button]
    switch mark.key {
    case .item(let id):
      accessibilityValue = artist ? "Artist" : "Album"
      accessibilityHint = selected ? "Open details" : "Select this node"
      accessibilityIdentifier = "music-web-item-" + id
    case .genre(let key):
      accessibilityValue = count
      accessibilityHint = "Explore this genre"
      accessibilityIdentifier = "music-web-genre-" + key.identifier
    case .group(let cell, let stride):
      accessibilityValue = count
      accessibilityHint = "Zoom in to explore"
      accessibilityIdentifier = "music-web-group-\(cell.x)-\(cell.y)-\(stride)"
    }
  }
  var labelBounds: CGRect {
    convert(
      caption.frame.insetBy(dx: max(0, (caption.frame.width - captionWidth) / 2), dy: 0),
      to: superview)
  }
  var artBounds: CGRect { convert(art.frame, to: superview) }
  func placeGenreCaption(among covers: [CGRect]) {
    guard genreLabel else { return }
    let own = artBounds
    let label = labelBounds
    if covers.contains(where: { $0 != own && $0.intersects(label) }) {
      caption.center.y = art.frame.midY
    }
  }
  func showLabel(_ visible: Bool) { caption.isHidden = !visible && !genreLabel }
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    let margin = max(0, (44 - art.frame.width) / 2)
    return art.frame.insetBy(dx: -margin, dy: -margin).contains(point)
      || (!caption.isHidden && caption.frame.contains(point))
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
