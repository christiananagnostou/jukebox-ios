import Foundation

struct HomeOpening: Sendable {
  let preferences: CatalogBrowsePreferences
  let recentCounts: [String: Int]

  func recentCount(in library: String? = nil) -> Int {
    let count = library.map { recentCounts[$0, default: 0] } ?? recentCounts.values.max() ?? 0
    return min(RecentAlbumPhase.homeLimit, count)
  }
}

enum ShelfPull: Equatable, Sendable {
  case idle, tracking, pulling, armed, settling, refreshing, refreshed

  enum Distance: Equatable, Sendable {
    case inside, beyond, threshold

    init(_ overshoot: CGFloat) {
      if !overshoot.isFinite || overshoot < 14 { self = .inside }
      else if overshoot < 56 { self = .beyond }
      else { self = .threshold }
    }
  }

  mutating func begin() {
    if self != .settling && self != .refreshing { self = .tracking }
  }

  mutating func drag(_ distance: Distance) {
    switch self {
    case .tracking, .pulling, .armed:
      switch distance {
      case .inside: self = .tracking
      case .beyond: self = .pulling
      case .threshold: self = .armed
      }
    default: break
    }
  }

  mutating func release() {
    switch self {
    case .armed: self = .settling
    case .tracking, .pulling: self = .idle
    default: break
    }
  }

  mutating func settle() {
    if self == .settling { self = .refreshing }
  }
}

enum RecentAlbumPhase: Equatable, Sendable {
  static let homeLimit = 6
  static let historyLimit = 24

  case unread
  case fetching(Int)
  case ready, failed

  var placeholderCount: Int? {
    switch self {
    case .unread: Self.homeLimit
    case .fetching(let count): count
    case .ready, .failed: nil
    }
  }
}

enum HomeSection: String, CaseIterable, Identifiable, Sendable {
  case recent, listening, favorites, playlists, discover, artists, genres
  var id: Self { self }
  var catalogShelf: CatalogShelf? { CatalogShelf.allCases.first { $0.section == self } }
  var title: String {
    switch self {
    case .recent: "Recently played"
    case .listening: "Listening"
    case .favorites: "Favorites"
    case .playlists: "Your playlists"
    case .discover: "Discover"
    case .artists: "Artists"
    case .genres: "Genres"
    }
  }
}

struct HomeLayout: Equatable, Codable, Sendable {
  private(set) var order = HomeSection.allCases
  private(set) var hidden = Set<HomeSection>()
  var visible: [HomeSection] { order.filter { !hidden.contains($0) } }

  init() {}
  mutating func setVisible(_ visible: Bool, section: HomeSection) {
    if visible { hidden.remove(section) } else { hidden.insert(section) }
  }
  mutating func move(from offsets: IndexSet, to destination: Int) {
    guard let first = offsets.first, let last = offsets.last, first >= 0, last < order.count,
      (0...order.count).contains(destination)
    else { return }
    let moved = offsets.map { order[$0] }
    for index in offsets.reversed() { order.remove(at: index) }
    order.insert(contentsOf: moved, at: destination - offsets.count(in: 0..<destination))
  }

  private enum CodingKeys: String, CodingKey { case order, hidden }
  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let saved = try values.decodeIfPresent([String].self, forKey: .order) ?? []
    var seen = Set<HomeSection>()
    var sections = saved.compactMap(HomeSection.init(rawValue:))
    if !sections.contains(.listening), let recent = sections.firstIndex(of: .recent) {
      sections.insert(.listening, at: recent + 1)
    }
    order = (sections + HomeSection.allCases).filter { seen.insert($0).inserted }
    hidden = Set(
      (try values.decodeIfPresent([String].self, forKey: .hidden) ?? [])
        .compactMap(HomeSection.init(rawValue:)))
  }
  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(order.map(\.rawValue), forKey: .order)
    try values.encode(order.filter(hidden.contains).map(\.rawValue), forKey: .hidden)
  }
}

struct HomeGenre: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  var covers: [MusicItem] = []
}
