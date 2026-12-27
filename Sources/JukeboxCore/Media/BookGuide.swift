import Foundation

struct ReaderPreferences: Codable, Equatable, Sendable {
  enum Mode: String, CaseIterable, Codable { case original = "Original", reader = "Reader" }
  enum Theme: String, CaseIterable, Codable {
    case system = "System", light = "Light", paper = "Paper", dark = "Dark", amber = "Amber"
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
  case page, width, trim, magnification(Double), trimmedMagnification(Double)

  var trimmed: Bool {
    switch self {
    case .trim, .trimmedMagnification: true
    case .page, .width, .magnification: false
    }
  }

  func scale(fit: Double, width: Double, maximum: Double) -> Double {
    let desired = switch self {
    case .page: fit
    case .width, .trim: width
    case .magnification(let factor): fit * factor
    case .trimmedMagnification(let factor): width * factor
    }
    return desired.isFinite ? max(fit, min(maximum, desired)) : fit
  }
}

struct PDFHistory {
  private var pages: [Int] = []

  mutating func record(_ page: Int) {
    guard pages.last != page else { return }
    if pages.count == 100 { pages.removeFirst() }
    pages.append(page)
  }

  func previous(from page: Int) -> Int? { pages.last { $0 != page } }

  mutating func back(from page: Int) -> Int? {
    while pages.last == page { pages.removeLast() }
    return pages.popLast()
  }
}

struct PDFColors: Codable, Equatable, Sendable {
  var paper: UInt32 = 0xffffff
  var ink: UInt32 = 0
  var dim = 0.0
  var warmth: Double?
  var contrastAdjustment: Double?

  static let original = PDFColors()
  static let parchment = PDFColors(paper: 0xf6e7c7, ink: 0x37281e)
  static let sage = PDFColors(paper: 0xe1ebdb, ink: 0x213c32)
  static let mist = PDFColors(paper: 0xe5ebf1, ink: 0x213348)
  static let slate = PDFColors(paper: 0x202833, ink: 0xd3e2ed)
  static let dusk = PDFColors(paper: 0x302a26, ink: 0xeee1cc)
  static let night = PDFColors(paper: 0x19120e, ink: 0xf6c48a, dim: 0.14)
  static let amber = PDFColors(paper: 0x120800, ink: 0xffad00, dim: 0.12)
  static let black = PDFColors(paper: 0, ink: 0xd6d6d6)

  func channel(_ rgb: UInt32, _ shift: Int) -> Double {
    func component(_ value: UInt32) -> Double { Double((value >> shift) & 255) / 255 }
    let adjust = min(0.5, max(-0.5, contrastAdjustment ?? 0))
    let tint = min(1, max(0, warmth ?? 0)) * (shift == 0 ? 0.48 : shift == 8 ? 0.16 : 0)
    var value = component(rgb)
    if rgb == ink, ink != paper {
      let target = adjust < 0 ? component(paper) : (rawInkIsLighter ? 1.0 : 0.0)
      value += (target - value) * abs(adjust)
    }
    return value * (1 - tint) * (1 - min(0.45, max(0, dim)))
  }

  private var rawInkIsLighter: Bool {
    func brightness(_ color: UInt32) -> Double {
      let red = Double((color >> 16) & 255), green = Double((color >> 8) & 255)
      return red * 0.2126 + green * 0.7152 + Double(color & 255) * 0.0722
    }
    return brightness(ink) > brightness(paper)
  }

  func luminance(_ rgb: UInt32) -> Double {
    func linear(_ shift: Int) -> Double {
      let c = channel(rgb, shift)
      return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
  }

  var contrast: Double {
    let a = luminance(ink), b = luminance(paper)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }
}

struct EPUBSettings: Codable, Equatable, Sendable {
  enum Layout: String, CaseIterable, Codable { case illustrated = "Illustrated", simple = "Simple" }
  enum Margins: String, CaseIterable, Codable { case narrow = "Narrow", standard = "Standard", wide = "Wide" }

  var type = ReaderPreferences()
  var colors: PDFColors?
  var layout = Layout.illustrated
  var margins = Margins.standard
  var paragraphs = ReaderPreferences.Spacing.standard
  var justified = false
  var hyphenate = false

  var paragraphScale: Double {
    switch paragraphs {
    case .tight: 0.35
    case .standard: 0.75
    case .open: 1.2
    }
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
  var pdfColors: PDFColors?
  var epub: EPUBSettings?

  static func load(_ item: LibraryMedia, access: CatalogSnapshotAccess?) async -> BookGuide {
    guard let access else { return BookGuide() }
    return (try? await access.storage.bookGuide(item, access: access)) ?? BookGuide()
  }

  mutating func update(count: Int, chapters source: [Chapter], legacyPages: [Int] = []) {
    if let epub, !ReaderPreferences.sizes.contains(epub.type.size) { self.epub = nil }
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
