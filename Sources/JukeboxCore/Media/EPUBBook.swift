import CoreGraphics
import Foundation

struct EPUBBook: Sendable {
  fileprivate struct Reference: Sendable {
    let target: EPUBDestination
    let isNote: Bool
    let block: Int
    let range: NSRange
  }

  struct Page: Sendable {
    let chapter: Int
    var title: String
    let text: String
    fileprivate let blocks: [ReadingBlock]
    fileprivate let pictures: [Int: String]
    fileprivate var references: [Reference]
    fileprivate var anchors: [EPUBDestination: Int]
    fileprivate(set) var links: [ReaderReference] = []
  }

  let pages: [Page]
  let legacyPages: [Int]
  private let archive: BookArchive

  @concurrent func thumbnail(at page: Int) async -> CGImage? {
    guard !Task.isCancelled, pages.indices.contains(page), pages[page].text.isEmpty,
      let path = pages[page].pictures[0], let data = try? archive.data(path, limit: 4 * 1024 * 1024)
    else { return nil }
    return try? ComicBook.decode(data, edge: 240)
  }

  @concurrent func content(at page: Int, simple: Bool = false) async -> ReaderPageContent {
    guard pages.indices.contains(page), !Task.isCancelled else {
      return ReaderPageContent(blocks: [], illustrations: [:])
    }
    let source = pages[page]
    let textOnly = simple && source.blocks.contains { $0.kind != .image && !$0.text.isEmpty }
    var bytes = 8 * 1024 * 1024
    var pixels = ReaderPageContent.pixelBudget
    var images: [Int: CGImage] = [:]
    for index in source.pictures.keys.sorted() where !textOnly {
      guard !Task.isCancelled, pixels > 0, bytes > 0 else { break }
      guard let path = source.pictures[index],
        let data = try? archive.data(path, limit: min(bytes, 4 * 1024 * 1024)) else { continue }
      bytes -= data.count
      let edge = min(ReaderPageContent.maximumEdge, Int(Double(pixels).squareRoot()))
      guard let image = try? ComicBook.decode(data, edge: edge),
        image.width * image.height <= pixels else { continue }
      pixels -= image.width * image.height
      images[index] = image
    }
    var blocks = source.blocks
    for index in blocks.indices {
      if simple { blocks[index].emphasis = [] }
      if blocks[index].kind == .image, images[index] == nil, blocks[index].text.isEmpty, !textOnly {
        blocks[index].text = "Illustration unavailable"
      }
    }
    return ReaderPageContent(blocks: blocks, illustrations: images, references: source.links)
  }

  @concurrent static func open(_ url: URL) async throws -> Self {
    try read(BookArchive(url))
  }

  static func read(_ archive: BookArchive, firstChapterOnly: Bool = false) throws -> Self {
    let container = PackageIndex()
    try container.parse(archive.data("META-INF/container.xml", limit: 128 * 1024))
    guard let path = container.package else { throw ClientError.invalidResponse }
    let package = PackageIndex()
    try package.parse(archive.data(path, limit: 1024 * 1024))
    let titles = package.titles(in: archive, relativeTo: path)
    var pages: [Page] = []
    var legacy: [Int] = []
    var locations: [EPUBDestination: Int] = [:]
    var noteText: [EPUBDestination: String] = [:]
    var remaining = 16 * 1024 * 1024
    for id in package.spine {
      guard let href = package.items[id] else { throw ClientError.invalidResponse }
      let entry = try resolve(href, relativeTo: path)
      let data = try archive.data(entry, limit: min(remaining, 2 * 1024 * 1024))
      remaining -= data.count
      let body = ChapterText(path: entry)
      try body.parse(data)
      let firstPage = pages.count
      try body.appendPages(to: &pages, titles: titles[entry] ?? [:], legacy: &legacy)
      if pages.count > firstPage {
        if firstChapterOnly { break }
        locations[EPUBDestination(path: entry)] = firstPage
        noteText.merge(body.noteText) { first, _ in first }
      }
    }
    guard !pages.isEmpty else { throw ClientError.invalidResponse }
    var targets: [EPUBDestination: String] = [:]
    let needed = Set(pages.flatMap { $0.references.map(\.target) })
    func index(_ page: Page) {
      for (target, block) in page.anchors where needed.contains(target) && page.blocks.indices.contains(block) {
        let text = page.blocks[block].text
        if !text.isEmpty { targets[target] = text }
      }
    }
    for (number, page) in pages.enumerated() {
      index(page)
      for anchor in page.anchors.keys where needed.contains(anchor) { locations[anchor] = number }
    }
    let additional = Set(needed.map(\.path)).intersection(package.references)
    for path in additional.sorted().prefix(32) {
      try Task.checkCancellation()
      guard let data = try? archive.data(path, limit: min(remaining, 2 * 1024 * 1024)) else { continue }
      remaining -= data.count
      let body = ChapterText(path: path)
      var notes: [Page] = []
      var ignored: [Int] = []
      do {
        try body.parse(data)
        noteText.merge(body.noteText) { first, _ in first }
        try body.appendPages(to: &notes, titles: [:], legacy: &ignored)
        notes.forEach(index)
      } catch is CancellationError { throw CancellationError() } catch { continue }
    }
    var counts = [String: Int]()
    for i in pages.indices where i == 0 || pages[i].chapter != pages[i - 1].chapter {
      counts[pages[i].title, default: 0] += 1
    }
    for i in pages.indices {
      try Task.checkCancellation()
      if counts[pages[i].title, default: 0] > 1 {
        pages[i].title = "\(pages[i].title) · \(pages[i].chapter + 1)"
      }
      let page = pages[i]
      pages[i].links = page.references.compactMap { reference in
        guard page.blocks.indices.contains(reference.block) else { return nil }
        let line = page.blocks[reference.block].text as NSString
        guard NSMaxRange(reference.range) <= line.length else { return nil }
        let target: ReaderReference.Target
        if let text = noteText[reference.target] ?? targets[reference.target],
          reference.isNote || noteText[reference.target] != nil || additional.contains(reference.target.path) {
          target = .note(text)
        } else if let number = locations[reference.target], i != number {
          target = .page(number)
        } else { return nil }
        return ReaderReference(block: reference.block, range: reference.range,
          label: line.substring(with: reference.range), target: target)
      }
      pages[i].anchors.removeAll()
      pages[i].references.removeAll()
    }
    return Self(pages: pages, legacyPages: legacy, archive: archive)
  }

  static func resolve(_ href: String, relativeTo path: String) throws -> String {
    guard let file = String(href.prefix(while: { $0 != "#" && $0 != "?" })).removingPercentEncoding,
      !file.isEmpty, !file.hasPrefix("/"), !file.contains(":"), !file.contains("\\"), !file.contains("\0")
    else { throw ClientError.invalidResponse }
    var parts = Array(path.split(separator: "/").dropLast())
    for component in file.split(separator: "/") where component != "." {
      if component == ".." {
        guard parts.popLast() != nil else { throw ClientError.invalidResponse }
      } else {
        parts.append(component)
      }
    }
    return parts.joined(separator: "/")
  }
}

private extension XMLParserDelegate {
  func parse(_ data: Data) throws {
    guard var xml = String(data: data, encoding: .utf8), !xml.contains("\0"),
      !xml.contains("<!ENTITY")
    else { throw ClientError.invalidResponse }
    if xml.contains("&") {
      for (name, glyph) in ["nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©"]
      where xml.contains("&\(name);") {
        xml = xml.replacingOccurrences(of: "&\(name);", with: glyph)
      }
    }
    let parser = XMLParser(data: Data(xml.utf8))
    parser.delegate = self
    parser.shouldProcessNamespaces = true
    parser.shouldResolveExternalEntities = false
    parser.externalEntityResolvingPolicy = .never
    guard parser.parse(), parser.parserError == nil else { throw ClientError.invalidResponse }
    try Task.checkCancellation()
  }
}

private final class PackageIndex: NSObject, XMLParserDelegate {
  var package: String?
  var items: [String: String] = [:]
  var spine: [String] = []
  var references = Set<String>()
  private var nav: String?
  private var ncx: String?

  func titles(in archive: BookArchive, relativeTo source: String) -> [String: [String: String]] {
    let linear = Set(spine)
    references = Set(items.compactMap { id, href in
      linear.contains(id) ? nil : try? EPUBBook.resolve(href, relativeTo: source)
    })
    var results: [String: [String: String]] = [:]
    for href in [nav, ncx].compactMap({ $0 }) {
      guard let path = try? EPUBBook.resolve(href, relativeTo: source),
        let data = try? archive.data(path, limit: 1024 * 1024) else { continue }
      let reader = EPUBNavigation(path: path)
      if (try? reader.parse(data)) != nil {
        for (file, sections) in reader.titles {
          results[file, default: [:]].merge(sections) { current, _ in current }
        }
      }
    }
    return results
  }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    switch name {
    case "rootfile" where package == nil:
      package = attributes["full-path"]
    case "item":
      if attributes["properties"]?.split(separator: " ").contains("nav") == true { nav = attributes["href"] }
      if attributes["media-type"] == "application/x-dtbncx+xml" { ncx = attributes["href"] }
      if let id = attributes["id"], let href = attributes["href"],
        ["application/xhtml+xml", "text/html"].contains(attributes["media-type"] ?? "")
      {
        guard items[id] == nil, items.count < 10_000 else { parser.abortParsing(); return }
        items[id] = href
      }
    case "itemref":
      guard attributes["linear"] != "no" else { return }
      guard let id = attributes["idref"], spine.count < 5_000 else { parser.abortParsing(); return }
      spine.append(id)
    default: break
    }
  }
}

private final class ChapterText: NSObject, XMLParserDelegate {
  private static let blocks: Set<String> = [
    "div", "p", "br", "li", "article", "section", "blockquote", "pre", "tr", "td",
    "h1", "h2", "h3", "h4", "h5", "h6", "figcaption",
  ]
  private var hidden = 0
  private var svgDepth = 0
  private var link = false
  private(set) var noteText: [EPUBDestination: String] = [:]
  private var note: (target: EPUBDestination, tag: String, text: String)?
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
        note = (target, name, "")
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
    if hidden == 0, svgDepth == 0, note != nil {
      if let captured = note, captured.tag == name {
        let paragraphs = captured.text.split(separator: "\u{2029}").map {
          $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }.filter { !$0.isEmpty }
        if !paragraphs.isEmpty { noteText[captured.target] = paragraphs.joined(separator: "\n\n") }
        note = nil
      } else if name == "p" || name == "br" {
        note?.text.append("\u{2029}")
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
      if note != nil {
        if (note?.text.utf8.count ?? 0) + value.utf8.count <= 16_384 { note?.text += value }
        else { note = nil }
      }
      text += value
    }
  }

  func parser(_ parser: XMLParser, foundCDATA data: Data) {
    self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
  }

  func appendPages(to pages: inout [EPUBBook.Page], titles: [String: String], legacy: inout [Int]) throws {
    var chapter = (pages.last?.chapter ?? -1) + 1
    let name = (heading.isEmpty ? title : heading).prefix(320)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    var label = titles[""] ?? (name.isEmpty ? "Chapter \(chapter + 1)" : name)
    var page = ""
    var length = 0
    var layout = Layout()
    var pending = marks[...]
    var offset = 0
    var separator = Separator.paragraph

    func applyMarks() throws {
      while let event = pending.first, event.offset <= offset {
        if case .anchor(let destination) = event.mark, let title = titles[destination.fragment] {
          if !page.isEmpty {
            try flush()
            chapter += 1
          }
          label = title
        }
        layout.apply(event.mark)
        pending.removeFirst()
      }
    }

    func flush() throws {
      guard !page.isEmpty || !layout.pictures.isEmpty else { return }
      try Task.checkCancellation()
      guard pages.count < 10_000 else { throw ClientError.invalidResponse }
      pages.append(layout.finish(chapter: chapter, title: label, text: page))
      page = ""
    }

    for character in text {
      defer { offset += character.utf8.count }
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
      if !marks.isEmpty { try applyMarks() }
      if length == 0 { legacy.append(pages.count) }
      if !page.isEmpty { page += separator.rawValue }
      if !marks.isEmpty {
        layout.append(character, after: separator)
      }
      page.append(character)
      length += 1
      separator = .none
    }
    try applyMarks()
    if page.isEmpty && !heading.isEmpty && length == 0 {
      page = name
      legacy.append(pages.count)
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
        depths[style.rawValue, default: 0] += enabled ? 1 : -1
        if depths[style.rawValue] == 0 { emphasis.remove(style) } else { emphasis.insert(style) }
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
