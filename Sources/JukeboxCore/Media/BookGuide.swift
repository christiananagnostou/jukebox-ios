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
  var pageColors: PDFColors?
  var zoom = PDFZoom.page
  var flow = ReadingLayoutPreferences()

  var preset: ReaderPreset? {
    if let pageColors { return pageColors.editablePreset.basePreset }
    switch theme {
    case .system: return .system
    case .light: return .original
    case .paper: return .paper
    case .dark: return .black
    case .amber: return .amber
    }
  }

  mutating func select(_ preset: ReaderPreset) {
    pageColors = nil
    switch preset {
    case .system: theme = .system
    case .original: theme = .light
    case .paper: theme = .paper
    case .black: theme = .dark
    case .amber: theme = .amber
    default: pageColors = preset.colors
    }
  }

  var epubSettings: EPUBSettings {
    EPUBSettings(type: self, colors: pageColors, layout: flow.layout, margins: flow.margins,
      paragraphs: flow.paragraphs, justified: flow.justified, hyphenate: flow.hyphenate)
  }
}

extension ReaderPreferences {
  struct Unreadable: Error {}

  var isValid: Bool {
    guard Self.sizes.contains(size), pageColors?.isReadable != false else { return false }
    switch zoom {
    case .page, .width, .trim: return true
    case .magnification(let factor), .trimmedMagnification(let factor):
      return factor.isFinite && factor > 1
    }
  }

  init(restoring data: Data) throws {
    self = try JSONDecoder().decode(Self.self, from: data)
    guard isValid else { throw Unreadable() }
    let saved = try JSONSerialization.jsonObject(with: data)
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self))
    guard Self.preservesFields(of: saved, in: encoded) else { throw Unreadable() }
  }

  private static func preservesFields(of saved: Any, in encoded: Any, path: [String] = []) -> Bool {
    guard let fields = saved as? [String: Any] else { return true }
    guard let known = encoded as? [String: Any] else { return false }
    return fields.allSatisfy { key, field in
      guard let value = known[key] else {
        return field is NSNull && (
          (path.isEmpty && key == "pageColors") ||
          (path == ["pageColors"] && (key == "warmth" || key == "contrastAdjustment")))
      }
      return preservesFields(of: field, in: value, path: path + [key])
    }
  }

  init(from decoder: Decoder) throws {
    let saved = try decoder.container(keyedBy: CodingKeys.self)
    mode = try saved.decode(Mode.self, forKey: .mode)
    theme = try saved.decode(Theme.self, forKey: .theme)
    face = try saved.decode(Face.self, forKey: .face)
    spacing = try saved.decode(Spacing.self, forKey: .spacing)
    size = try saved.decode(Int.self, forKey: .size)
    pageColors = try saved.decodeIfPresent(PDFColors.self, forKey: .pageColors)
    if saved.contains(.zoom) { zoom = try saved.decode(PDFZoom.self, forKey: .zoom) }
    if saved.contains(.flow) { flow = try saved.decode(ReadingLayoutPreferences.self, forKey: .flow) }
  }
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

struct PageScrub: Equatable {
  private let last: Double
  private let width: Double
  private var anchor: Double
  private var start: Double
  private var previousX: Double
  private var position: Double
  private(set) var precision = 0.0
  var page: Int { Int(position.rounded()) }

  init(page: Int, count: Int, x: Double, width: Double) {
    last = Double(max(0, count - 1))
    self.width = max(1, width)
    let pointsPerPage = self.width / max(1, last)
    let nearThumb = abs(x - Double(page) * pointsPerPage) <= 18
    start = min(last, max(0, nearThumb ? Double(page) : (x / pointsPerPage).rounded()))
    anchor = x
    previousX = x
    position = start
  }

  mutating func move(x: Double, lift: Double) {
    defer { previousX = x }
    precision = min(1, max(0, (lift - 5) / 30))
    if precision > 0 {
      let broad = last / width
      let rate = broad / pow(max(1, broad * 12), precision)
      position = min(last, max(0, position + (x - previousX) * rate))
      start = position
      anchor = x
      return
    }
    let delta = x - anchor
    let rate = delta > 0 ? (last - start) / max(1, width - anchor) : start / max(1, anchor)
    position = min(last, max(0, start + delta * rate))
  }
}

struct ReaderHistory {
  struct Entry: Identifiable, Equatable {
    let id: Int
    let page: Int
  }

  private var pages: [Int] = []

  mutating func record(_ page: Int) {
    guard pages.last != page else { return }
    if pages.count == 100 { pages.removeFirst() }
    pages.append(page)
  }

  func previous(from page: Int) -> Int? { pages.last { $0 != page } }

  func entries(from page: Int) -> [Entry] {
    pages.indices.reversed().compactMap { index in
      pages[index] == page ? nil : Entry(id: index, page: pages[index])
    }
  }

  mutating func back(from page: Int, to entry: Entry) -> Int? {
    guard pages.indices.contains(entry.id), pages[entry.id] == entry.page, entry.page != page else { return nil }
    pages.removeSubrange(entry.id...)
    return entry.page
  }

  mutating func back(from page: Int) -> Int? {
    while pages.last == page { pages.removeLast() }
    return pages.popLast()
  }
}

enum ReaderPreset: String, CaseIterable, Sendable {
  case system = "System", original = "Original", paper = "Paper", sage = "Sage", mist = "Mist"
  case slate = "Slate", dusk = "Dusk", night = "Night", amber = "Amber", black = "Black"

  var colors: PDFColors? {
    switch self {
    case .system: nil
    case .original: .original
    case .paper: .parchment
    case .sage: .sage
    case .mist: .mist
    case .slate: .slate
    case .dusk: .dusk
    case .night: .night
    case .amber: .amber
    case .black: .black
    }
  }
}

struct PDFColors: Codable, Equatable, Sendable {
  static let warmthRange = 0.0...1.0
  static let contrastRange = -0.5...0.5
  static let dimRange = 0.0...0.45

  var isReadable: Bool {
    paper <= 0xffffff && ink <= 0xffffff && Self.dimRange.contains(dim) &&
      Self.warmthRange.contains(warmth ?? 0) && Self.contrastRange.contains(contrastAdjustment ?? 0) &&
      contrast >= 4.5
  }

  var paper: UInt32 = 0xffffff
  var ink: UInt32 = 0
  var dim = 0.0
  var warmth: Double?
  var contrastAdjustment: Double?

  static let original = PDFColors()
  static let parchment = PDFColors(paper: 0xfbf7eb, ink: 0x3d2e26, dim: 0.02, warmth: 0.28, contrastAdjustment: 0.08)
  static let sage = PDFColors(paper: 0xeaf7eb, ink: 0x26463c, dim: 0.04, warmth: 0.06, contrastAdjustment: 0.10)
  static let mist = PDFColors(paper: 0xecf2f8, ink: 0x24384f, dim: 0.03, contrastAdjustment: 0.06)
  static let slate = PDFColors(paper: 0x212a35, ink: 0xe2f1fd, dim: 0.04, contrastAdjustment: -0.03)
  static let dusk = PDFColors(paper: 0x332e2e, ink: 0xfaf7f5, dim: 0.05, warmth: 0.26, contrastAdjustment: 0.06)
  static let night = PDFColors(paper: 0x191413, ink: 0xf5d4b7, dim: 0.14, warmth: 0.56, contrastAdjustment: 0.08)
  static let amber = PDFColors(paper: 0x120900, ink: 0xffc300, dim: 0.12, warmth: 0.70)
  static let black = PDFColors(paper: 0, ink: 0xf7f7f7, dim: 0.06, contrastAdjustment: -0.08)

  var basePreset: ReaderPreset? {
    ReaderPreset.allCases.first { $0.colors?.paper == paper && $0.colors?.ink == ink }
  }

  var baseline: PDFColors {
    basePreset?.colors ?? PDFColors(paper: paper, ink: ink)
  }

  var editablePreset: PDFColors {
    guard warmth == nil, contrastAdjustment == nil else { return self }
    switch (paper, ink, dim) {
    case (0xf6e7c7, 0x37281e, 0): return .parchment
    case (0xe1ebdb, 0x213c32, 0): return .sage
    case (0xe5ebf1, 0x213348, 0): return .mist
    case (0x202833, 0xd3e2ed, 0): return .slate
    case (0x302a26, 0xeee1cc, 0): return .dusk
    case (0x19120e, 0xf6c48a, 0.14): return .night
    case (0x120800, 0xffad00, 0.12): return .amber
    case (0, 0xd6d6d6, 0): return .black
    default: return self
    }
  }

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
}

struct ReadingLayoutPreferences: Codable, Equatable, Sendable {
  var layout = EPUBSettings.Layout.illustrated
  var margins = EPUBSettings.Margins.standard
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

  static func load(_ item: LibraryMedia, access: CatalogSnapshotAccess?) async throws -> BookGuide {
    guard let access else { return BookGuide() }
    return try await access.storage.bookGuide(item, access: access)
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
