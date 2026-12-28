import CoreGraphics
import Foundation

struct EPUBBook: Sendable {
  static let pageLimit = 10_000

  struct Reference: Sendable {
    let target: EPUBDestination
    let isNote: Bool
    let block: Int
    let range: NSRange
  }

  struct Page: Sendable {
    let chapter: Int
    var title: String
    let text: String
    let blocks: [ReadingBlock]
    let pictures: [Int: String]
    var references: [Reference]
    var anchors: [EPUBDestination: Int]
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
    var spine = try Spine(BookArchive(url), for: .reading)
    return try spine.publication()
  }

  @discardableResult static func validate(_ archive: BookArchive) throws -> Int {
    try Spine(archive, for: .validation).pageCount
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

private extension EPUBBook {
  struct Spine {
    private(set) var pageCount = 0
    private let archive: BookArchive
    private let package: PackageIndex
    private let source: String
    private var remaining = 16 * 1024 * 1024
    private var pages: [Page] = []
    private var legacy: [Int] = []
    private var locations: [EPUBDestination: Int] = [:]
    private var notes: [EPUBDestination: String] = [:]
    private var fallback: [EPUBDestination: String] = [:]
    private var needed: [String: Set<EPUBDestination>] = [:]

    init(_ archive: BookArchive, for purpose: EPUBChapter.Purpose) throws {
      self.archive = archive
      let container = PackageIndex()
      try container.parse(archive.data("META-INF/container.xml", limit: 128 * 1024))
      guard let path = container.package else { throw ClientError.invalidResponse }
      source = path
      package = PackageIndex()
      try package.parse(archive.data(path, limit: 1024 * 1024))
      let titles = package.titles(in: archive, relativeTo: path)
      var output = EPUBChapter.Pagination(purpose)
      for id in package.spine {
        guard let href = package.items[id] else { throw ClientError.invalidResponse }
        let entry = try EPUBBook.resolve(href, relativeTo: path)
        try autoreleasepool {
          let body = try chapter(at: entry)
          let first = output.count
          try body.appendPages(to: &output, titles: titles[entry] ?? [:])
          if purpose == .reading, output.count > first {
            locations[EPUBDestination(path: entry)] = first
            notes.merge(body.noteText) { first, _ in first }
          }
        }
      }
      try Task.checkCancellation()
      pageCount = output.count
      pages = output.pages
      legacy = output.legacy
      guard pageCount > 0 else { throw ClientError.invalidResponse }
    }

    private mutating func chapter(at path: String) throws -> EPUBChapter {
      try Task.checkCancellation()
      let data = try archive.data(path, limit: min(remaining, 2 * 1024 * 1024))
      remaining -= data.count
      let body = EPUBChapter(path: path)
      try body.parse(data)
      return body
    }

    mutating func publication() throws -> EPUBBook {
      for page in pages {
        try Task.checkCancellation()
        for link in page.references {
          needed[link.target.path, default: []].insert(link.target)
        }
      }
      var counts = [String: Int]()
      for number in pages.indices {
        index(pages[number], number: number)
        pages[number].anchors.removeAll()
        if number == 0 || pages[number].chapter != pages[number - 1].chapter {
          counts[pages[number].title, default: 0] += 1
        }
      }
      let additional: Set<String> = needed.isEmpty
        ? [] : package.supplementalPaths(relativeTo: source).intersection(needed.keys)
      try readSupplements(additional)
      for i in pages.indices {
        try Task.checkCancellation()
        if counts[pages[i].title, default: 0] > 1 {
          pages[i].title = "\(pages[i].title) · \(pages[i].chapter + 1)"
        }
        let links = pages[i].references.compactMap { resolveLink($0, on: i, additional: additional) }
        pages[i].links = links
        pages[i].references.removeAll()
      }
      return EPUBBook(pages: pages, legacyPages: legacy, archive: archive)
    }

    private mutating func index(_ page: Page, number: Int?) {
      for (target, block) in page.anchors where needed[target.path]?.contains(target) == true {
        if let number { locations[target] = number }
        guard notes[target] == nil, page.blocks.indices.contains(block) else { continue }
        let text = page.blocks[block].text
        if !text.isEmpty { fallback[target] = text }
      }
    }

    private mutating func readSupplements(_ paths: Set<String>) throws {
      for path in paths.sorted().prefix(32) {
        try Task.checkCancellation()
        guard let targets = needed[path] else { continue }
        do {
          let body = try chapter(at: path)
          var needsLayout = false
          for target in targets where notes[target] == nil {
            if let text = body.noteText[target] { notes[target] = text }
            else { needsLayout = true }
          }
          guard needsLayout else { continue }
          var extra = EPUBChapter.Pagination(.reading)
          try body.appendPages(to: &extra, titles: [:])
          for page in extra.pages { index(page, number: nil) }
        } catch is CancellationError { throw CancellationError() } catch { continue }
      }
    }

    private func resolveLink(_ reference: Reference, on index: Int, additional: Set<String>) -> ReaderReference? {
      let page = pages[index]
      guard page.blocks.indices.contains(reference.block) else { return nil }
      let line = page.blocks[reference.block].text as NSString
      guard NSMaxRange(reference.range) <= line.length else { return nil }
      let target: ReaderReference.Target
      if let text = notes[reference.target] ?? fallback[reference.target],
        reference.isNote || notes[reference.target] != nil || additional.contains(reference.target.path) {
        target = .note(text)
      } else if let number = locations[reference.target], index != number {
        target = .page(number)
      } else { return nil }
      return ReaderReference(block: reference.block, range: reference.range,
        label: line.substring(with: reference.range), target: target)
    }
  }
}

private extension XMLParserDelegate {
  func parse(_ data: Data) throws {
    guard var xml = String(data: data, encoding: .utf8), !xml.utf8.contains(0),
      data.range(of: Data("<!ENTITY".utf8)) == nil
    else { throw ClientError.invalidResponse }
    if xml.utf8.contains(UInt8(ascii: "&")) {
      for (name, glyph) in ["nbsp": " ", "mdash": "—", "ndash": "–", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©"]
      where data.range(of: Data("&\(name);".utf8)) != nil {
        xml = xml.replacingOccurrences(of: "&\(name);", with: glyph, options: .literal)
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
  private var nav: String?
  private var ncx: String?

  func supplementalPaths(relativeTo source: String) -> Set<String> {
    let linear = Set(spine)
    return Set(items.compactMap { id, href in
      linear.contains(id) ? nil : try? EPUBBook.resolve(href, relativeTo: source)
    })
  }

  func titles(in archive: BookArchive, relativeTo source: String) -> [String: [String: String]] {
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
