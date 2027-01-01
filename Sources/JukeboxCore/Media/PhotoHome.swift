import Foundation

enum PhotoHomeSection: String, CaseIterable, Sendable {
  case timeline, links, folders, local, favorites, videos

  static func needsFolders(_ visible: [Self]) -> Bool {
    visible.contains { $0 == .timeline || $0 == .folders || $0 == .favorites }
  }

  var gridCount: Int {
    switch self {
    case .favorites: 6
    case .videos: 3
    case .timeline, .links, .folders, .local: 0
    }
  }

  var title: String {
    switch self {
    case .timeline: "Photo timeline"
    case .links: "Library shortcuts"
    case .folders: "Folders"
    case .local: "Continue watching"
    case .favorites: "Favorites"
    case .videos: "Videos"
    }
  }

  var shelf: MediaShelf? {
    switch self {
    case .timeline: .rediscover
    case .links, .folders: nil
    case .local: .local
    case .favorites: .favorites
    case .videos: .videos
    }
  }
}

struct PhotoYearIndex: Sendable {
  private let sources: [Int: [MediaLibrary]]
  let years: [Int]

  @concurrent static func load(_ libraries: [MediaLibrary], from service: any MediaCatalogServing)
    async throws -> Self
  {
    var sources: [Int: [MediaLibrary]] = [:]
    let lists = try await CatalogReads.map(libraries) { try await service.photoYears(in: $0) }
    for (library, years) in zip(libraries, lists) {
      for year in Set(years) where (1...9999).contains(year) {
        sources[year, default: []].append(library)
      }
    }
    return Self(sources: sources, years: sources.keys.sorted())
  }

  func query(for choice: Int?) -> MediaQuery? {
    guard let year = choice ?? years.last, let roots = sources[year], let first = roots.first else { return nil }
    return MediaQuery(library: first, sources: roots.count > 1 ? roots : [],
      sort: .random, kind: .photo, year: year, limit: PhotoCollage.capacity)
  }
}

struct PhotoSample {
  private let groups: [Int: [LibraryMedia]]
  let years: [Int]

  init(_ items: [LibraryMedia], indexedYears: [Int]? = nil) {
    var seen = Set<String>()
    var groups: [Int: [LibraryMedia]] = [:]
    for item in items where item.kind == .photo {
      guard let year = item.year, (1...9999).contains(year), seen.insert(item.id).inserted else { continue }
      groups[year, default: []].append(item)
    }
    self.groups = groups
    years = indexedYears ?? groups.keys.sorted()
  }

  static var today: Int { Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0 }

  func collage(year: Int?, day: Int) -> PhotoCollage? {
    guard let latest = years.last, years.count > 1 || year == latest else { return nil }
    let selected = year.flatMap { years.contains($0) ? $0 : nil } ?? latest
    guard let group = groups[selected], !group.isEmpty else { return nil }
    let seed = UInt(bitPattern: day) &+ UInt(selected)
    let step = group.count > 6 ? 3 : 1
    let start = Int(seed % UInt(group.count)) * step
    let items = (0..<min(group.count, PhotoCollage.capacity)).map { group[(start + $0) % group.count] }
    let layouts = PhotoCollage.Layout.allCases
    return PhotoCollage(year: selected, items: items, layout: layouts[Int(seed % UInt(layouts.count))])
  }
}

struct PhotoCollage: Sendable {
  static let capacity = 4

  enum Layout: CaseIterable, Sendable { case leading, trailing, centerStack, trailingStack }

  let year: Int
  let items: [LibraryMedia]
  let layout: Layout

  func visible(in source: PhotoSequence) -> PhotoSequence {
    var result = PhotoSequence()
    result.append(items.compactMap { item in
      guard let current = source.image(item.id), current.libraryID == item.libraryID, current.year == year
      else { return nil }
      return current
    })
    return result
  }
}

enum PhotoHomeContent: Equatable, Sendable { case shelves, hidden, sparse, empty }

extension MediaSpace {
  func photoHomeContent(visible: [PhotoHomeSection]) -> PhotoHomeContent {
    guard !visible.isEmpty else { return .hidden }
    if visible.contains(.folders), folderError { return .shelves }
    for shelf in visible.compactMap(\.shelf) {
      guard let request = homeQuery(shelf), let feed = shelves[shelf] else { continue }
      guard feed.query == request, feed.hasPage, feed.phase == .ready else { return .shelves }
      let rows = homeRows(shelf)
      if shelf == .rediscover {
        if photoYearsFailed || request.year != nil || !PhotoSample(rows).years.isEmpty { return .shelves }
      } else if !rows.isEmpty {
        return .shelves
      }
    }
    if visible.contains(.timeline), visible.contains(.videos),
      confirmedEmpty(.rediscover), confirmedEmpty(.videos) { return .empty }
    return visible.contains(.links) || visible.contains(.folders) ? .shelves : .sparse
  }

  var photoFolderSuggestions: [MediaFolder] {
    guard section == .photos, let folders else { return [] }
    var suggestions = [MediaFolder]()
    for library in libraries {
      let children = folders.children(of: library.id)
      if children.isEmpty { suggestions.append(.root(library)) }
      else { suggestions += children.prefix(6 - suggestions.count) }
      if suggestions.count == 6 { break }
    }
    return suggestions
  }

  func folderSample(for folder: MediaFolder) -> LibraryMedia? {
    homeRows(.rediscover).first {
      $0.kind == .photo && $0.libraryID == folder.library.id &&
        (folder.id == folder.library.id || $0.photoInfo?.parentID == folder.id)
    }
  }
}
