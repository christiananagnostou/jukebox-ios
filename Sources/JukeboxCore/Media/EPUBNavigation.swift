import Foundation

struct EPUBDestination: Hashable, Sendable {
  let path: String
  let fragment: String

  init(path: String) {
    self.path = path
    fragment = ""
  }

  init?(href: String, in source: String) {
    guard !href.isEmpty, href.utf8.count <= 3072 else { return nil }
    let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
    guard let path = parts[0].isEmpty ? source : try? EPUBBook.resolve(String(parts[0]), relativeTo: source),
      let fragment = String(parts.dropFirst().first ?? "").removingPercentEncoding,
      fragment.utf8.count <= 512 else { return nil }
    self.path = path
    self.fragment = fragment
  }
}

final class EPUBNavigation: NSObject, XMLParserDelegate {
  private let path: String
  private var toc = false
  private var readingLabel = false
  private var target: String?
  private var label = ""
  private(set) var titles: [String: [String: String]] = [:]
  private var count = 0

  init(path: String) { self.path = path }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
    qualifiedName: String?, attributes: [String: String] = [:]) {
    switch name {
    case "nav":
      let role = attributes["epub:type"] ?? attributes["type"] ?? ""
      toc = role.split(separator: " ").contains("toc") || attributes["role"] == "doc-toc"
    case "a" where toc:
      target = attributes["href"]
      label = ""
      readingLabel = true
    case "navLabel":
      label = ""
      readingLabel = true
    case "content" where !readingLabel:
      if let href = attributes["src"] { save(href) }
    default: break
    }
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
    qualifiedName: String?) {
    if name == "nav" { toc = false }
    if name == "navLabel" { readingLabel = false }
    if name == "a", toc {
      readingLabel = false
      if let target { save(target) }
      target = nil
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if readingLabel, label.utf8.count < 1024 { label += string.prefix(320) }
  }

  private func save(_ href: String) {
    guard count < BookGuide.chapterLimit, let destination = EPUBDestination(href: href, in: path),
      titles[destination.path]?[destination.fragment] == nil else { return }
    let value = label.prefix(320).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !value.isEmpty else { return }
    titles[destination.path, default: [:]][destination.fragment] = value
    count += 1
  }
}
