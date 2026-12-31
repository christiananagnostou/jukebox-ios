import Foundation

enum PhotoHomeSection: String, CaseIterable, Identifiable, Sendable {
  case timeline, links, folders, local, favorites, videos

  var id: Self { self }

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

struct PhotoSample {
  private let groups: [Int: [LibraryMedia]]
  let years: [Int]

  init(_ items: [LibraryMedia]) {
    var seen = Set<String>()
    var groups: [Int: [LibraryMedia]] = [:]
    for item in items where item.kind == .photo {
      guard let year = item.year, (1...9999).contains(year), seen.insert(item.id).inserted else { continue }
      groups[year, default: []].append(item)
    }
    self.groups = groups
    years = groups.keys.sorted()
  }

  static var today: Int { Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0 }

  func collage(year: Int?, day: Int) -> PhotoCollage? {
    guard years.count > 1, let latest = years.last else { return nil }
    let selected = year.flatMap { groups[$0] == nil ? nil : $0 } ?? latest
    guard let group = groups[selected], !group.isEmpty else { return nil }
    let seed = UInt(bitPattern: day) &+ UInt(selected)
    let step = group.count > 6 ? 3 : 1
    let start = Int(seed % UInt(group.count)) * step
    let items = (0..<min(group.count, 4)).map { group[(start + $0) % group.count] }
    let layouts = PhotoCollage.Layout.allCases
    return PhotoCollage(year: selected, items: items, layout: layouts[Int(seed % UInt(layouts.count))])
  }
}

struct PhotoCollage: Sendable {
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
    var confirmedEmpty = Set<MediaShelf>()
    for shelf in visible.compactMap(\.shelf) {
      guard let request = homeQuery(shelf), let feed = shelves[shelf] else { continue }
      guard feed.query == request, feed.hasPage, feed.phase == .ready else { return .shelves }
      let rows = homeRows(shelf)
      if shelf == .rediscover {
        if PhotoSample(rows).years.count > 1 { return .shelves }
      } else if !rows.isEmpty {
        return .shelves
      }
      if feed.total == 0, feed.nextOffset == nil, feed.items.isEmpty { confirmedEmpty.insert(shelf) }
    }
    if confirmedEmpty.isSuperset(of: [.rediscover, .videos]) { return .empty }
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
