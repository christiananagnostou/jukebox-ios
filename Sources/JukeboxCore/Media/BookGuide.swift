import Foundation

struct ReaderPreferences: Codable, Equatable, Sendable {
  enum Mode: String, CaseIterable, Codable { case original = "Original", reader = "Reader" }
  enum Theme: String, CaseIterable, Codable {
    case system = "System", light = "Light", paper = "Paper", dark = "Dark"
  }
  enum Face: String, CaseIterable, Codable { case serif = "Serif", sans = "Sans" }
  enum Spacing: String, CaseIterable, Codable {
    case tight = "Tight", standard = "Standard", open = "Open"
  }

  static let sizes = 15...30
  var mode = Mode.original
  var theme = Theme.paper
  var face = Face.serif
  var spacing = Spacing.standard
  var size = 19
}

struct BookGuide: Codable, Equatable, Sendable {
  struct Chapter: Codable, Equatable, Identifiable, Sendable {
    let page: Int
    let title: String
    var id: Int { page }
  }

  static let chapterLimit = 512
  private(set) var pageCount = 0
  private(set) var chapters: [Chapter] = []
  private(set) var marks: Set<Int> = []

  static func load(_ item: LibraryMedia, access: CatalogSnapshotAccess?) async -> BookGuide {
    guard let access else { return BookGuide() }
    return (try? await access.storage.bookGuide(item, access: access)) ?? BookGuide()
  }

  mutating func update(count: Int, chapters source: [Chapter]) {
    pageCount = max(0, count)
    let pages = 0..<pageCount
    marks = marks.filter(pages.contains)
    var seen = Set<Int>()
    chapters = source.prefix(Self.chapterLimit).compactMap { chapter in
      guard pages.contains(chapter.page) else { return nil }
      let title = String(chapter.title.unicodeScalars.prefix(120)).split(whereSeparator: \.isWhitespace)
        .joined(separator: " ")
      guard !title.isEmpty, seen.insert(chapter.page).inserted else { return nil }
      return Chapter(page: chapter.page, title: title)
    }
  }

  mutating func toggle(_ page: Int) {
    guard (0..<pageCount).contains(page) else { return }
    if !marks.insert(page).inserted { marks.remove(page) }
  }
}

enum PDFReadingText {
  static func reflow(_ raw: String?) -> String? {
    guard let raw, raw.utf8.count <= 65_536, !raw.contains("\u{fffd}"),
      raw.contains(where: \.isLetter)
    else { return nil }
    var text = ""
    var paragraph = false
    for row in raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
      let words = row.split(whereSeparator: \.isWhitespace)
      guard !words.isEmpty else {
        paragraph = true
        continue
      }
      if !text.isEmpty {
        if paragraph || row.first?.isWhitespace == true {
          text += "\n\n"
        } else if text.last == "\u{00ad}" {
          text.removeLast()
        } else if text.last != "-" {
          text += " "
        }
      }
      text += words.joined(separator: " ")
      paragraph = false
    }
    return text
  }
}
