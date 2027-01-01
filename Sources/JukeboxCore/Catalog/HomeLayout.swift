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

    static func page(offset: CGFloat, topInset: CGFloat) -> Self {
      Self(-offset - topInset, threshold: 72)
    }

    init(_ overshoot: CGFloat, threshold: CGFloat = 56) {
      if !overshoot.isFinite || overshoot < 14 { self = .inside }
      else if overshoot < threshold { self = .beyond }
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

enum HomePageSelection {
  static func retained(_ current: String?, from old: [String], to new: [String]) -> String? {
    guard let current, !new.isEmpty else { return nil }
    if new.contains(current) { return current }
    guard let index = old.firstIndex(of: current) else { return new.first }
    let surviving = Set(new)
    for distance in 1..<old.count {
      for neighbor in [index + distance, index - distance] where old.indices.contains(neighbor) {
        if surviving.contains(old[neighbor]) { return old[neighbor] }
      }
    }
    return new.first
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

enum HomeSection: String, CaseIterable {
  case recent, forYou, gems, rediscover, favorites, playlists, standalone, discover, artists, genres, listening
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

protocol HomeShelfID: RawRepresentable, CaseIterable, Hashable, Identifiable, Sendable
where RawValue == String, ID == Self, AllCases == [Self] {
  var title: String { get }
  static var preference: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<Self>?> { get }
  static func restore(order: inout [Self], hidden: inout Set<Self>)
}

extension HomeShelfID {
  var id: Self { self }
  static func restore(order: inout [Self], hidden: inout Set<Self>) {
    let known = Set(order)
    order.append(contentsOf: allCases.filter { !known.contains($0) })
  }
}

extension MovieHome.Shelf: HomeShelfID {
  static var preference: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<Self>?> { \.movies }
}

extension PhotoHomeSection: HomeShelfID {
  static var preference: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<Self>?> { \.photos }
}

extension BookHome.Shelf.ID: HomeShelfID {
  static var preference: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<Self>?> { \.books }

  var title: String {
    switch self {
    case .reader: "Continue reading"
    case .audio: "Continue listening"
    case .series: "In this series"
    case .wanted: BookTab.wanted.rawValue
    case .recordings: BookTab.audio.rawValue
    case .favorites: "Favorites"
    case .explore: "Discover books"
    case .newest: "Recently added"
    case .finished: BookTab.finished.rawValue
    }
  }
}

extension HomeSection: HomeShelfID {
  static var preference: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<Self>?> { \.home }

  static func restore(order: inout [Self], hidden: inout Set<Self>) {
    let seen = Set(order)
    let legacy: [HomeSection] = [.recent, .listening, .favorites, .playlists, .discover, .artists, .genres]
    if order.isEmpty || order == legacy || order == legacy.filter({ $0 != .listening }) {
      order = HomeSection.allCases
    } else {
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
    if !seen.contains(.forYou), hidden.contains(.discover) {
      hidden.formUnion([.forYou, .gems, .rediscover, .standalone])
    }
  }
}

typealias HomeLayout = ShelfLayout<HomeSection>

struct ShelfLayout<Section: HomeShelfID>: Equatable, Codable, Sendable {
  private(set) var order = Section.allCases
  private(set) var hidden = Set<Section>()
  var visible: [Section] { order.filter { !hidden.contains($0) } }

  init() {}
  mutating func setVisible(_ visible: Bool, section: Section) {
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
    var seen = Set<Section>()
    var sections = saved.compactMap(Section.init(rawValue:)).filter { seen.insert($0).inserted }
    var excluded = Set(
      (try values.decodeIfPresent([String].self, forKey: .hidden) ?? [])
        .compactMap(Section.init(rawValue:)))
    Section.restore(order: &sections, hidden: &excluded)
    order = sections
    hidden = excluded
  }
  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(order.map(\.rawValue), forKey: .order)
    try values.encode(order.filter(hidden.contains).map(\.rawValue), forKey: .hidden)
  }
}

extension ShelfLayout where Section == HomeSection {
  func reserved(recentCount: Int) -> [HomeSection] {
    visible.filter { $0 != .recent || recentCount > 0 }
  }
}

struct HomeGenre: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  var covers: [MusicItem] = []
}
