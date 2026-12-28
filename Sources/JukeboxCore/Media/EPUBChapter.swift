import Foundation

final class EPUBChapter: NSObject, XMLParserDelegate {
  private static let blocks: Set<String> = [
    "div", "p", "br", "li", "article", "section", "blockquote", "pre", "tr", "td",
    "h1", "h2", "h3", "h4", "h5", "h6", "figcaption",
  ]
  private var hidden = 0
  private var svgDepth = 0
  private var link = false
  private(set) var noteText: [EPUBDestination: String] = [:]
  private var elementDepth = 0
  private var note: (target: EPUBDestination, depth: Int, text: String)?
  private var body = false
  private var inTitle = false
  private var inHeading = false
  private var hasText = false
  private var title = ""
  private var heading = ""
  private var text = ""
  private let path: String
  private var lists: [Int?] = []
  private enum Mark {
    case style(ReadingBlock.Kind, String)
    case emphasis(ReadingBlock.Emphasis.Style, Bool)
    case lineBreak
    case image(String?, String)
    case anchor(EPUBDestination)
    case link(EPUBDestination?, Bool)
  }
  private var marks: [(offset: Int, mark: Mark)] = []
  private var preserveEmphasis = true

  init(path: String) { self.path = path }

  private func mark(_ change: Mark) {
    if case .emphasis = change, !preserveEmphasis { return }
    marks.append((text.utf8.count, change))
    if marks.count >= 65_536, preserveEmphasis {
      preserveEmphasis = false
      marks.removeAll { if case .emphasis = $0.mark { true } else { false } }
    }
  }

  private func emphasis(_ name: String) -> ReadingBlock.Emphasis.Style? {
    switch name {
    case "b", "strong": .bold
    case "i", "em", "cite": .italic
    case "code", "kbd", "samp": .code
    default: nil
    }
  }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    guard marks.count < 65_536, lists.count < 128 else { parser.abortParsing(); return }
    elementDepth += 1
    if hidden > 0 || ["script", "style", "iframe", "object", "audio", "video"].contains(name)
      || attributes["hidden"] != nil || attributes["aria-hidden"] == "true" {
      hidden += 1
      return
    }
    let roles = (attributes["epub:type"] ?? attributes["role"] ?? "").split(separator: " ")
    if body, let id = attributes["id"] ?? attributes["name"], !id.isEmpty,
      let target = EPUBDestination(href: "#" + id, in: path) {
      mark(.anchor(target))
      if note == nil, name == "aside" || roles.contains(where: { $0.hasSuffix("footnote") || $0.hasSuffix("endnote") }) {
        note = (target, elementDepth, "")
      }
    }
    if name == "svg" || svgDepth > 0 {
      svgDepth += 1
      if name == "image", body, let href = attributes["xlink:href"] ?? attributes["href"],
        href.utf8.count <= 3072, let src = try? EPUBBook.resolve(href, relativeTo: path) {
        mark(.image(src, ""))
      }
    } else if name == "body" {
      body = true
    } else if !body {
      inTitle = name == "title"
    } else if let style = emphasis(name) {
      mark(.emphasis(style, true))
    } else if name == "a", let href = attributes["href"],
      let dest = EPUBDestination(href: href, in: path) {
      mark(.link(dest, roles.contains { $0.hasSuffix("noteref") }))
      link = true
    } else if ["h1", "h2", "h3"].contains(name), heading.isEmpty, !hasText {
      inHeading = true
    } else if name == "img" {
      let alt = (attributes["alt"] ?? "").prefix(320).split(whereSeparator: \.isWhitespace)
        .joined(separator: " ")
      let src = attributes["src"] ?? ""
      let image = src.utf8.count <= 3072 ? (try? EPUBBook.resolve(src, relativeTo: path)) : nil
      if image != nil || !alt.isEmpty { mark(.image(image, alt)) }
    } else if name == "ol" || name == "ul" {
      let start = Int(attributes["start"] ?? "") ?? 1
      lists.append(name == "ol" ? min(start, 100_000) : nil)
    } else if Self.blocks.contains(name) {
      text.append("\u{2029}")
      switch name {
      case "h1", "h2", "h3", "h4", "h5", "h6": mark(.style(.heading, ""))
      case "figcaption": mark(.style(.caption, ""))
      case "br": mark(.lineBreak)
      case "li":
        if let number = lists.last ?? nil {
          mark(.style(.listItem, "\(number). "))
          lists[lists.count - 1] = number + 1
        } else {
          mark(.style(.listItem, "• "))
        }
      default: break
      }
    }
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
    qualifiedName: String?) {
    defer { elementDepth -= 1 }
    if hidden == 0, note != nil {
      if let captured = note, captured.depth == elementDepth {
        let paragraphs = captured.text.split(separator: "\u{2029}").map {
          $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }
        if !paragraphs.isEmpty { noteText[captured.target] = paragraphs.joined(separator: "\n\n") }
        note = nil
      } else if svgDepth == 0, name == "p" || name == "br" {
        appendToNote("\u{2029}")
      }
    }
    if hidden > 0 {
      hidden -= 1
    } else if svgDepth > 0 {
      svgDepth -= 1
    } else if body, let style = emphasis(name) {
      mark(.emphasis(style, false))
    } else if name == "a", link {
      mark(.link(nil, false))
      link = false
    } else if name == "body" {
      body = false
    } else if name == "title" {
      inTitle = false
    } else if inHeading, ["h1", "h2", "h3"].contains(name) {
      inHeading = false
    } else if body && (name == "ol" || name == "ul") {
      _ = lists.popLast()
    } else if body && Self.blocks.contains(name) {
      text.append("\u{2029}")
      if ["h1", "h2", "h3", "h4", "h5", "h6", "li", "figcaption"].contains(name) {
        mark(.style(.paragraph, ""))
      }
    }
  }

  func parser(_ parser: XMLParser, foundCharacters value: String) {
    guard hidden == 0, svgDepth == 0 else { return }
    if inTitle { title += value }
    else if inHeading { heading += value }
    else if body {
      if !hasText { hasText = value.contains { !$0.isWhitespace } }
      if note != nil { appendToNote(value) }
      text += value
    }
  }

  private func appendToNote(_ value: String) {
    guard let count = note?.text.utf8.count else { return }
    if count + value.utf8.count <= 16_384 { note?.text += value }
    else { note = nil }
  }

  func parser(_ parser: XMLParser, foundCDATA data: Data) {
    self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
  }

  enum Purpose { case reading, validation }

  struct Pagination {
    let purpose: Purpose
    fileprivate(set) var pages: [EPUBBook.Page] = []
    fileprivate(set) var legacy: [Int] = []
    fileprivate(set) var count = 0

    init(_ purpose: Purpose) { self.purpose = purpose }
  }

  func appendPages(to output: inout Pagination, titles: [String: String]) throws {
    let reading = output.purpose == .reading
    var chapter = (output.pages.last?.chapter ?? -1) + 1
    let name = (heading.isEmpty ? title : heading).prefix(320)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    var label = titles[""] ?? (name.isEmpty ? "Chapter \(chapter + 1)" : name)
    var page = ""
    var hasPageText = false
    var length = 0
    var layout = Layout()
    var pending = marks[...]
    var offset = 0
    var separator = Separator.paragraph

    func applyMarks() throws {
      while let event = pending.first, event.offset <= offset {
        pending.removeFirst()
        if case .anchor(let destination) = event.mark, let title = titles[destination.fragment] {
          if hasPageText { try flush() }
          if output.pages.last?.chapter == chapter { chapter += 1 }
          label = title
        }
        if !reading {
          guard case .image = event.mark else { continue }
        }
        layout.apply(event.mark)
      }
    }

    func flush() throws {
      guard hasPageText || !layout.pictures.isEmpty else { return }
      try Task.checkCancellation()
      guard output.count < EPUBBook.pageLimit else { throw ClientError.invalidResponse }
      output.count += 1
      if reading {
        output.pages.append(layout.finish(chapter: chapter, title: label, text: page))
        page = ""
      } else {
        layout = Layout()
      }
      hasPageText = false
    }

    for character in text {
      defer { if !pending.isEmpty { offset += character.utf8.count } }
      if character == "\u{2029}" {
        try Task.checkCancellation()
        separator = .paragraph
        continue
      }
      if character.isWhitespace {
        if separator == .none { separator = .space }
        continue
      }
      if length >= 1_800 || (length >= 1_400 && separator != .none) {
        try flush()
        length = 0
      }
      if !pending.isEmpty { try applyMarks() }
      if reading {
        if length == 0 { output.legacy.append(output.count) }
        if hasPageText { page += separator.rawValue }
        if !marks.isEmpty { layout.append(character, after: separator) }
        page.append(character)
      }
      hasPageText = true
      length += 1
      separator = .none
    }
    try applyMarks()
    if !hasPageText && !heading.isEmpty && length == 0 {
      page = name
      hasPageText = !name.isEmpty
      if reading { output.legacy.append(output.count) }
    }
    try flush()
  }

  private enum Separator: String {
    case none = "", space = " ", paragraph = "\n\n"
  }

  private struct Layout {
    var blocks: [ReadingBlock] = []
    var pictures: [Int: String] = [:]
    var pictureCount = 0
    var role = ReadingBlock.Kind.paragraph
    var prefix = ""
    var hardBreak = false
    var anchors: [EPUBDestination: Int] = [:]
    var references: [EPUBBook.Reference] = []
    var link: EPUBDestination?
    var isNote = false
    var start: Int?
    var emphasis: ReadingBlock.Emphasis.Style = []
    var depths: [UInt8: Int] = [:]
    var utf16Offset = 0

    mutating func apply(_ change: Mark) {
      switch change {
      case .emphasis(let style, let enabled):
        let depth = max(0, (depths[style.rawValue] ?? 0) + (enabled ? 1 : -1))
        depths[style.rawValue] = depth
        if depth == 0 { emphasis.remove(style) } else { emphasis.insert(style) }
      case .anchor(let destination):
        anchors[destination] = blocks.count
      case .link(let destination, let note):
        finishLink()
        link = destination
        isNote = note
      case .style(let kind, let marker):
        role = kind
        prefix = marker
        hardBreak = false
      case .lineBreak: hardBreak = true
      case .image(let path, let alt):
        guard pictureCount < ReaderPageContent.imageLimit else { return }
        pictures[blocks.count] = path
        blocks.append(ReadingBlock(kind: .image, text: alt, bounds: .zero))
        pictureCount += 1
      }
    }

    mutating func append(_ character: Character, after separator: Separator) {
      if hardBreak && blocks.last?.kind == role {
        blocks[blocks.count - 1].text += "\n"
        utf16Offset += 1
      } else if separator == .paragraph || blocks.isEmpty || blocks.last?.kind == .image {
        blocks.append(ReadingBlock(kind: role, text: prefix, bounds: .zero))
        utf16Offset = prefix.utf16.count
      } else if separator == .space {
        blocks[blocks.count - 1].text.append(" ")
        utf16Offset += 1
      }
      if link != nil && start == nil { start = utf16Offset }
      let index = blocks.count - 1
      let offset = utf16Offset
      utf16Offset += character.utf16.count
      if !emphasis.isEmpty {
        if let last = blocks[index].emphasis.last, last.style == emphasis,
          NSMaxRange(last.range) == offset - (separator == .space ? 1 : 0) {
          let run = blocks[index].emphasis.count - 1
          blocks[index].emphasis[run].range.length = utf16Offset - last.range.location
        } else {
          blocks[index].emphasis.append(.init(range: NSRange(location: offset, length: utf16Offset - offset), style: emphasis))
        }
      }
      blocks[index].text.append(character)
      prefix = ""
      hardBreak = false
    }

    mutating func finishLink() {
      defer { start = nil }
      guard let start, let link, let block = blocks.last,
        start < block.text.utf16.count, block.text.utf16.count - start <= 160 else { return }
      let range = NSRange(location: start, length: block.text.utf16.count - start)
      references.append(.init(target: link, isNote: isNote, block: blocks.count - 1, range: range))
    }

    mutating func finish(chapter: Int, title: String, text: String) -> EPUBBook.Page {
      defer {
        blocks = []
        utf16Offset = 0
        pictures = [:]
        pictureCount = 0
        anchors = [:]
        references = []
      }
      finishLink()
      if blocks.isEmpty { blocks.append(ReadingBlock(kind: .paragraph, text: text, bounds: .zero)) }
      return EPUBBook.Page(chapter: chapter, title: title, text: text, blocks: blocks, pictures: pictures,
        references: references, anchors: anchors)
    }
  }
}
