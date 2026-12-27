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

enum PDFZoom: Codable, Hashable, Sendable {
  case page, width, magnification(Double)

  func scale(fit: Double, width: Double, maximum: Double) -> Double {
    let desired = switch self {
    case .page: fit
    case .width: width
    case .magnification(let factor): fit * factor
    }
    return desired.isFinite ? max(fit, min(maximum, desired)) : fit
  }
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
  var pdfZoom: PDFZoom?

  static func load(_ item: LibraryMedia, access: CatalogSnapshotAccess?) async -> BookGuide {
    guard let access else { return BookGuide() }
    return (try? await access.storage.bookGuide(item, access: access)) ?? BookGuide()
  }

  mutating func update(count: Int, chapters source: [Chapter], legacyPages: [Int] = []) {
    if pageCount == legacyPages.count, pageCount != count, !legacyPages.isEmpty {
      marks = Set(marks.compactMap { legacyPages.indices.contains($0) ? legacyPages[$0] : nil })
    }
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
