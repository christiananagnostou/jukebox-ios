import Foundation

struct EPUBBook: Sendable {
  struct Page: Sendable {
    let chapter: Int
    let title: String
    let text: String
  }

  let pages: [Page]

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
      let body = ChapterText()
      try body.parse(data)
      let start = pages.count
      try body.appendPages(chapter: chapter, to: &pages)
      if pages.count > start {
        if firstChapterOnly { break }
        chapter += 1
      }
    }
    guard !pages.isEmpty else { throw ClientError.invalidResponse }
    return Self(pages: pages)
  }

  private static func resolve(_ href: String, relativeTo path: String) throws -> String {
    guard let file = String(href.prefix(while: { $0 != "#" && $0 != "?" })).removingPercentEncoding,
      !file.isEmpty, !file.hasPrefix("/"), !file.contains(":"), !file.contains("\\")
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

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    if hidden > 0 || ["script", "style", "iframe", "object", "svg", "audio", "video"].contains(name)
      || attributes["hidden"] != nil || attributes["aria-hidden"] == "true" {
      hidden += 1
    } else if name == "body" {
      body = true
    } else if !body {
      inTitle = name == "title"
    } else if ["h1", "h2", "h3"].contains(name), heading.isEmpty, !hasText {
      inHeading = true
    } else if Self.blocks.contains(name) {
      text.append("\u{2029}")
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
    } else if body && Self.blocks.contains(name) {
      text.append("\u{2029}")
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
    func flush() throws {
      guard !page.isEmpty else { return }
      try Task.checkCancellation()
      guard pages.count < 10_000 else { throw ClientError.invalidResponse }
      pages.append(.init(chapter: chapter, title: label, text: page))
      page = ""
      length = 0
    }
    for line in text.split(separator: "\u{2029}") {
      try Task.checkCancellation()
      var space = false
      var newParagraph = true
      for character in line {
        if character.isWhitespace { space = true; continue }
        if length >= 1_800 || (length >= 1_400 && (newParagraph || space)) { try flush() }
        if !page.isEmpty {
          if newParagraph { page += "\n\n" }
          else if space { page.append(" ") }
        }
        page.append(character)
        length += 1
        space = false
        newParagraph = false
      }
    }
    if page.isEmpty && !heading.isEmpty { page = name }
    try flush()
  }
}
