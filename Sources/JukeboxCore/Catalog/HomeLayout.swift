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
  case recent, forYou, gems, rediscover, favorites, playlists, standalone, discover, artists, genres, listening
  var id: Self { self }
  var catalogShelf: CatalogShelf? { CatalogShelf.allCases.first { $0.section == self } }
  var title: String {
    switch self {
    case .recent: "Recently played"
    case .forYou: "For You"
    case .gems: "Hidden gems"
    case .rediscover: "Rediscover"
    case .standalone: "Songs on their own"
    case .listening: "Listening"
    case .favorites: "Favorites"
    case .playlists: "Your playlists"
    case .discover: "Discover"
    case .artists: "Artists"
    case .genres: "Genres"
    }
  }
}

enum DiscoveryAnchor: String, Hashable {
  case top, gems, rediscover, standalone

  func hasContent(in recommendations: AlbumRecommendations, hasMixOrFeature: Bool) -> Bool {
    switch self {
    case .top:
      hasMixOrFeature || !recommendations.moreLike.isEmpty
        || !recommendations.shelfGems.isEmpty || !recommendations.shelfRediscover.isEmpty
        || !recommendations.standalone.isEmpty
    case .gems: !recommendations.shelfGems.isEmpty
    case .rediscover: !recommendations.shelfRediscover.isEmpty
    case .standalone: !recommendations.standalone.isEmpty
    }
  }
}

enum HomeShelfContent: Equatable {
  case loading, ready(String?), failed, empty

  init<Item>(_ shelf: HomeShelfState<Item>) {
    if !shelf.items.isEmpty { self = .ready(shelf.error) }
    else if shelf.error != nil { self = .failed }
    else { self = shelf.loaded && !shelf.loading ? .empty : .loading }
  }

  init(_ playlists: MusicPlaylistIndex) {
    if playlists.items?.isEmpty == false { self = .ready(playlists.error) }
    else if playlists.error != nil { self = .failed }
    else { self = playlists.items == nil || playlists.restoring || playlists.loading ? .loading : .empty }
  }

  init(recent: RecentAlbumPhase, hasAlbums: Bool) {
    if hasAlbums { self = .ready(nil) }
    else if recent == .failed { self = .failed }
    else { self = recent == .ready ? .empty : .loading }
  }

  var populated: Bool {
    if case .ready = self { return true }
    return false
  }

  var refreshError: String? {
    if case .ready(let message) = self { return message }
    return nil
  }
}

struct HomePresentation {
  struct Row: Identifiable {
    let id: HomeSection
    let state: HomeShelfContent
  }
  enum EmptyReason {
    case hidden, noResults
  }
  let rows: [Row]
  let emptyReason: EmptyReason?

  init(_ layout: HomeLayout, content: (HomeSection) -> HomeShelfContent) {
    let selected = layout.visible.map { Row(id: $0, state: content($0)) }
    let shelves = selected.filter { $0.id != .listening }
    if shelves.contains(where: { $0.id != .recent }), !shelves.contains(where: { $0.state.populated }) {
      let empty = shelves.allSatisfy { $0.state == .empty }
      emptyReason = empty ? .noResults : nil
      rows = selected.filter { $0.id == .listening || $0.state != .empty || ($0.id == .recent && !empty) }
    } else {
      emptyReason = selected.isEmpty ? .hidden : nil
      rows = selected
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
    let sections = saved.compactMap(HomeSection.init(rawValue:)).filter { seen.insert($0).inserted }
    let legacy: [HomeSection] = [.recent, .listening, .favorites, .playlists, .discover, .artists, .genres]
    if sections.isEmpty || sections == legacy || sections == legacy.filter({ $0 != .listening }) {
      order = HomeSection.allCases
    } else {
      order = sections
      for section in HomeSection.allCases where !seen.contains(section) {
        switch section {
        case .forYou, .gems, .rediscover:
          let previous: HomeSection = section == .forYou ? .recent : section == .gems ? .forYou : .gems
          order.insert(section, at: (order.firstIndex(of: previous) ?? -1) + 1)
        case .standalone: order.insert(section, at: order.firstIndex(of: .listening) ?? order.count)
        default: order.append(section)
        }
      }
    }
    hidden = Set(
      (try values.decodeIfPresent([String].self, forKey: .hidden) ?? [])
        .compactMap(HomeSection.init(rawValue:)))
    if !seen.contains(.forYou), hidden.contains(.discover) {
      hidden.formUnion([.forYou, .gems, .rediscover, .standalone])
    }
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
