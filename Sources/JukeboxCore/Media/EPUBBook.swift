import CoreGraphics
import Foundation

struct EPUBBook: Sendable {
  struct Page: Sendable {
    let chapter: Int
    let title: String
    let text: String
    fileprivate let blocks: [ReadingBlock]
    fileprivate let pictures: [Int: String]
  }

  let pages: [Page]
  private let archive: BookArchive

  @concurrent func content(at page: Int) async -> ReaderPageContent {
    guard pages.indices.contains(page), !Task.isCancelled else {
      return ReaderPageContent(blocks: [], illustrations: [:])
    }
    let source = pages[page]
    var bytes = 8 * 1024 * 1024
    var pixels = ReaderPageContent.pixelBudget
    var images: [Int: CGImage] = [:]
    for index in source.pictures.keys.sorted() {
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
    return ReaderPageContent(blocks: source.blocks, illustrations: images)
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
    var pages: [Page] = []
    var remaining = 16 * 1024 * 1024
    var chapter = 0
    for id in package.spine {
      guard let href = package.items[id] else { throw ClientError.invalidResponse }
      let entry = try resolve(href, relativeTo: path)
      let data = try archive.data(entry, limit: min(remaining, 2 * 1024 * 1024))
      remaining -= data.count
      let body = ChapterText(path: entry)
      try body.parse(data)
      let start = pages.count
      try body.appendPages(chapter: chapter, to: &pages)
      if pages.count > start {
        if firstChapterOnly { break }
        chapter += 1
      }
    }
    guard !pages.isEmpty else { throw ClientError.invalidResponse }
    return Self(pages: pages, archive: archive)
  }

  fileprivate static func resolve(_ href: String, relativeTo path: String) throws -> String {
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

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    switch name {
    case "rootfile" where package == nil:
      package = attributes["full-path"]
    case "item":
      if let id = attributes["id"], let href = attributes["href"],
        ["application/xhtml+xml", "text/html"].contains(attributes["media-type"] ?? "")
      {
        guard items[id] == nil, items.count < 10_000 else { parser.abortParsing(); return }
        items[id] = href
      }
    case "itemref" where attributes["linear"] != "no":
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
    case lineBreak
    case image(String?, String)
  }
  private var marks: [(offset: Int, mark: Mark)] = []

  init(path: String) { self.path = path }

  private func mark(_ change: Mark) {
    marks.append((text.utf8.count, change))
  }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    guard marks.count < 65_536, lists.count < 128 else { parser.abortParsing(); return }
    if hidden > 0 || ["script", "style", "iframe", "object", "svg", "audio", "video"].contains(name)
      || attributes["hidden"] != nil || attributes["aria-hidden"] == "true" {
      hidden += 1
    } else if name == "body" {
      body = true
    } else if !body {
      inTitle = name == "title"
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
    if hidden > 0 {
      hidden -= 1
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
    guard hidden == 0 else { return }
    if inTitle { title += value }
    else if inHeading { heading += value }
    else if body {
      if !hasText { hasText = value.contains { !$0.isWhitespace } }
      text += value
    }
  }

  func parser(_ parser: XMLParser, foundCDATA data: Data) {
    self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
  }

  func appendPages(chapter: Int, to pages: inout [EPUBBook.Page]) throws {
    let name = (heading.isEmpty ? title : heading).prefix(320)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let label = name.isEmpty ? "Chapter \(chapter + 1)" : name
    var page = ""
    var length = 0
    var layout = Layout()
    var pending = marks[...]
    var offset = 0
    var separator = Separator.paragraph

    func applyMarks() {
      while let event = pending.first, event.offset <= offset {
        layout.apply(event.mark)
        pending.removeFirst()
      }
    }

    func flush() throws {
      guard !page.isEmpty else { return }
      try Task.checkCancellation()
      guard pages.count < 10_000 else { throw ClientError.invalidResponse }
      pages.append(layout.finish(chapter: chapter, title: label, text: page))
      page = ""
      length = 0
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
      if length >= 1_800 || (length >= 1_400 && separator != .none) { try flush() }
      if !page.isEmpty { page += separator.rawValue }
      if !marks.isEmpty {
        applyMarks()
        layout.append(character, after: separator)
      }
      page.append(character)
      length += 1
      separator = .none
    }
    applyMarks()
    if page.isEmpty && !heading.isEmpty { page = name }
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

    mutating func apply(_ change: Mark) {
      switch change {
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
      } else if separator == .paragraph || blocks.isEmpty || blocks.last?.kind == .image {
        blocks.append(ReadingBlock(kind: role, text: prefix, bounds: .zero))
      } else if separator == .space {
        blocks[blocks.count - 1].text.append(" ")
      }
      blocks[blocks.count - 1].text.append(character)
      prefix = ""
      hardBreak = false
    }

    mutating func finish(chapter: Int, title: String, text: String) -> EPUBBook.Page {
      defer {
        blocks = []
        pictures = [:]
        pictureCount = 0
      }
      if blocks.isEmpty { blocks.append(ReadingBlock(kind: .paragraph, text: text, bounds: .zero)) }
      return EPUBBook.Page(chapter: chapter, title: title, text: text, blocks: blocks, pictures: pictures)
    }
  }
}
