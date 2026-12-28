import SwiftUI

@MainActor struct ReaderTypography: Equatable {
  let preferences: ReaderPreferences
  let base: CGFloat
  var epub: EPUBSettings?
  var size: CGFloat { base * CGFloat(preferences.size) / 17 }

  var leading: CGFloat {
    switch preferences.spacing {
    case .tight: size * 0.08
    case .standard: size * 0.26
    case .open: size * 0.5
    }
  }

  private func font(_ role: ReadingBlock.Kind) -> UIFont {
    if role == .code { return .monospacedSystemFont(ofSize: size * 0.86, weight: .regular) }
    let scale: CGFloat = role == .heading ? 1.32 : (role == .caption ? 0.87 : 1)
    let font = UIFont.systemFont(ofSize: size * scale, weight: role == .heading ? .semibold : .regular)
    guard preferences.face == .serif, let descriptor = font.fontDescriptor.withDesign(.serif)
    else { return font }
    return UIFont(descriptor: descriptor, size: font.pointSize)
  }

  private func attributes(_ role: ReadingBlock.Kind) -> [NSAttributedString.Key: Any] {
    let style = NSMutableParagraphStyle()
    style.lineSpacing = leading
    let entry = role == .listItem || role == .subentry
    let flow = preferences.flow
    style.paragraphSpacing = size * (entry ? 0.32 : flow.paragraphScale)
    if role == .paragraph {
      if flow.justified { style.alignment = .justified }
      if flow.hyphenate { style.hyphenationFactor = 1 }
    }
    if role == .image || role == .equation { style.alignment = .center }
    if role == .subentry { style.firstLineHeadIndent = size }
    if entry { style.headIndent = style.firstLineHeadIndent + size * 1.15 }
    if role == .code {
      style.paragraphSpacing = size * 0.1
      style.headIndent = size * 1.5
    }
    if role == .image { style.paragraphSpacing = size * 0.38 }
    let ink = UIColor(epub?.ink ?? preferences.ink)
    var values: [NSAttributedString.Key: Any] = [
      .font: font(role), .paragraphStyle: style,
      .foregroundColor: role == .caption && epub?.colors == nil ? ink.withAlphaComponent(0.8) : ink,
    ]
    if role == .heading { values[.accessibilityTextHeadingLevel] = 2 }
    return values
  }

  func format(_ page: ReaderPageContent, width: CGFloat) -> NSAttributedString {
    let result = NSMutableAttributedString()
    for (index, block) in page.blocks.enumerated() {
      let line = NSMutableAttributedString()
      if epub?.layout == .simple, block.kind == .image, page.illustrations[index] == nil,
        block.text.isEmpty { continue }
      if let image = page.illustrations[index] {
        let attachment = NSTextAttachment()
        attachment.image = UIImage(cgImage: image)
        attachment.accessibilityLabel = block.text.isEmpty ? "Illustration" : block.text
        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let ideal = block.bounds.isEmpty ? width : block.bounds.width * size / 12
        let length = min(width, ideal, width * 1.5 * aspect)
        attachment.bounds = CGRect(x: 0, y: 0, width: length, height: length / aspect)
        line.append(NSAttributedString(attachment: attachment))
      } else {
        line.append(NSAttributedString(string: block.text))
      }
      if index + 1 < page.blocks.count { line.append(NSAttributedString(string: "\n")) }
      let simplify = epub?.layout == .simple && block.kind != .image && block.kind != .heading
      let role = simplify ? ReadingBlock.Kind.paragraph : block.kind
      line.addAttributes(attributes(role), range: NSRange(location: 0, length: line.length))
      for run in block.emphasis where NSMaxRange(run.range) <= line.length && epub?.layout != .simple {
        let normal = font(role)
        let face = run.style.contains(.code)
          ? UIFont.monospacedSystemFont(ofSize: normal.pointSize * 0.9, weight: .regular) : normal
        var traits = face.fontDescriptor.symbolicTraits
        if run.style.contains(.bold) { traits.insert(.traitBold) }
        if run.style.contains(.italic) { traits.insert(.traitItalic) }
        let styled = face.fontDescriptor.withSymbolicTraits(traits) ?? face.fontDescriptor
        line.addAttribute(.font, value: UIFont(descriptor: styled, size: face.pointSize), range: run.range)
      }
      for link in page.references where link.block == index && NSMaxRange(link.range) <= line.length {
        line.addAttributes([.textItemTag: link.id, .underlineStyle: NSUnderlineStyle.single.rawValue],
          range: link.range)
      }
      result.append(line)
    }
    return result
  }
}

@MainActor @Observable final class ReaderInteraction: NSObject, UIGestureRecognizerDelegate, UITextViewDelegate {
  weak var textView: UITextView?
  @ObservationIgnored var links: [ReaderReference] = []
  var note: ReaderReference?
  var destination: Int?
  var selecting: Bool { (textView?.selectedRange.length ?? 0) > 0 }

  func textView(_ view: UITextView, primaryActionFor item: UITextItem, defaultAction: UIAction) -> UIAction? {
    guard let link = link(at: item.range.location, in: view) else { return nil }
    switch link.target {
    case .page(let number):
      return UIAction(title: "Go to page \(number + 1)") { [weak self] _ in self?.destination = number }
    case .note:
      return UIAction(title: "Read note") { [weak self] _ in self?.note = link }
    }
  }

  private func link(at offset: Int, in view: UITextView) -> ReaderReference? {
    guard offset >= 0, offset < view.attributedText.length,
      let tag = view.attributedText.attribute(.textItemTag, at: offset, effectiveRange: nil) as? String
    else { return nil }
    return links.first { $0.id == tag }
  }

  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard !selecting else { return false }
    guard !links.isEmpty, let view = textView, let position = view.closestPosition(to: touch.location(in: view))
    else { return true }
    let offset = view.offset(from: view.beginningOfDocument, to: position)
    return link(at: offset, in: view) == nil && link(at: offset - 1, in: view) == nil
  }

  func gestureRecognizer(
    _ gesture: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer
  ) -> Bool {
    ((other as? UITapGestureRecognizer)?.numberOfTapsRequired ?? 0) > 1
  }

  func gestureRecognizer(
    _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
  ) -> Bool { true }
}

struct ReaderDocument: UIViewRepresentable {
  let content: ReaderPageContent
  let typography: ReaderTypography
  let width: CGFloat
  let interaction: ReaderInteraction

  final class Coordinator {
    var typography: ReaderTypography?
    var width: CGFloat = 0
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> UITextView {
    let view = UITextView()
    view.backgroundColor = .clear
    view.isEditable = false
    view.isSelectable = true
    view.isScrollEnabled = false
    view.textContainerInset = .zero
    view.textContainer.lineFragmentPadding = 0
    view.adjustsFontForContentSizeCategory = false
    view.accessibilityIdentifier = "reader-content"
    view.delegate = interaction
    interaction.links = content.references
    interaction.textView = view
    return view
  }

  func updateUIView(_ view: UITextView, context: Context) {
    let last = context.coordinator
    guard last.width != width || last.typography != typography else { return }
    last.width = width
    last.typography = typography
    let range = view.selectedRange
    view.attributedText = typography.format(content, width: width)
    if NSMaxRange(range) <= view.attributedText.length { view.selectedRange = range }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
    let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
    return CGSize(width: width, height: height.rounded(.up))
  }
}
