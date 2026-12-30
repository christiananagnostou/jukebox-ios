import Foundation

enum PhotoTab: String, CaseIterable, Identifiable {
  case all = "All"
  case folders = "Folders"
  case years = "Years"

  var id: Self { self }
}

struct MediaFolder: Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let parentID: String?
  let library: MediaLibrary
  var imageTag: String?

  static func root(_ library: MediaLibrary) -> Self {
    Self(id: library.id, name: library.title, parentID: nil, library: library)
  }
}

struct PhotoFolders: Sendable {
  let id = UUID()
  let entries: [MediaFolder]
  private let parents: [String: MediaFolder]
  private let children: [String: [MediaFolder]]

  init(_ folders: [MediaFolder] = []) {
    var seen = Set<String>()
    entries = folders.filter { seen.insert($0.id).inserted }.sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
    let lookup = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    parents = lookup
    children = Dictionary(grouping: entries) { folder in
      if let id = folder.parentID, let parent = lookup[id], parent.library == folder.library,
        id != folder.id
      {
        return id
      }
      return folder.library.id
    }
  }

  @concurrent static func load(_ libraries: [MediaLibrary], from service: any MediaCatalogServing)
    async throws -> PhotoFolders
  {
    var entries: [MediaFolder] = []
    for library in libraries {
      try Task.checkCancellation()
      entries += try await service.mediaFolders(library)
    }
    try Task.checkCancellation()
    return PhotoFolders(entries)
  }

  @concurrent func matching(_ term: String, in roots: [MediaLibrary] = []) async throws -> [MediaFolder] {
    try (roots.map(MediaFolder.root) + entries).filter {
      try Task.checkCancellation()
      return $0.name.localizedStandardContains(term)
    }
  }

  func pinned(_ ids: [String], in roots: [MediaLibrary]) -> [MediaFolder] {
    ids.compactMap { id in
      parents[id] ?? roots.first(where: { $0.id == id }).map(MediaFolder.root)
    }
  }

  func children(of id: String) -> [MediaFolder] { children[id] ?? [] }

  func folder(id: String, in library: MediaLibrary) -> MediaFolder? {
    if id == library.id { return .root(library) }
    guard let folder = parents[id], folder.library == library else { return nil }
    return folder
  }

  func path(to folder: MediaFolder) -> String {
    if folder.id == folder.library.id { return "" }
    var names = [String]()
    var seen: Set<String> = [folder.id]
    var parent = folder.parentID
    while let id = parent, let item = parents[id], item.library == folder.library,
      seen.insert(id).inserted
    {
      names.append(item.name)
      parent = item.parentID
    }
    return ([folder.library.title] + names.reversed()).joined(separator: " › ")
  }
}

struct MediaSortKey: Comparable {
  let id: String
  private let name: String
  private let date: Date
  private let priority: Double

  init(_ item: LibraryMedia, by sort: MediaQuery.Sort) {
    id = item.id
    name = item.sortName ?? item.title
    date = item.sortDate ?? .distantPast
    priority = switch sort {
    case .rating where item.isBook: item.rating ?? -1
    case .released where item.isBook: item.sortDate == nil ? Double(item.year ?? 0) : .infinity
    default: 0
    }
  }

  static func < (lhs: Self, rhs: Self) -> Bool {
    if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
    if lhs.date != rhs.date { return lhs.date > rhs.date }
    let order = lhs.name.localizedStandardCompare(rhs.name)
    return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
  }
}

struct CombinedPhotoPage {
  var offsets: [String: Int] = [:]
  private var counts: [String: Int] = [:]
  private var buffers: [String: ArraySlice<LibraryMedia>] = [:]

  mutating func load(
    _ query: MediaQuery, service: any MediaPageReading, offset: Int
  ) async throws -> MediaPage {
    let roots = query.sources
    guard roots.count <= 128, roots.contains(query.library), query.folder == nil,
      roots.allSatisfy({ $0.section == .photos }), Set(roots.map(\.id)).count == roots.count
    else { throw ClientError.invalidResponse }
    let pending = roots.filter { buffers[$0.id] == nil && (offset == 0 || offsets[$0.id] != nil) }
    var pages: [String: MediaPage] = [:]
    for start in stride(from: 0, to: pending.count, by: 4) {
      try Task.checkCancellation()
      try await withThrowingTaskGroup(of: (String, MediaPage).self) { group in
        for root in pending.dropFirst(start).prefix(4) {
          let cursor = offsets[root.id] ?? 0
          var scoped = query
          scoped.sources = []
          scoped.library = root
          group.addTask { [scoped] in
            let page = try await service.mediaPage(scoped, offset: cursor)
            guard page.items.allSatisfy({ $0.libraryID == root.id }),
              page.next.map({ $0 > cursor && !page.items.isEmpty }) ?? true
            else { throw ClientError.invalidResponse }
            return (root.id, page)
          }
        }
        for try await (id, result) in group { pages[id] = result }
      }
    }
    for (id, page) in pages {
      offsets[id] = page.next
      counts[id] = page.total
      if !page.items.isEmpty { buffers[id] = page.items[...] }
    }
    var items: [LibraryMedia] = []
    let mix = query.sort == .random || (query.sort == .newest
      && buffers.values.allSatisfy { $0.allSatisfy { $0.sortDate == nil } })
    if mix {
      let ordered = roots.compactMap { buffers[$0.id] }
      for index in 0..<(ordered.map(\.count).max() ?? 0) {
        for rows in ordered where index < rows.count { items.append(rows[rows.startIndex + index]) }
      }
      buffers.removeAll()
    } else {
      while items.count < query.limit,
        let first = buffers.values.lazy.compactMap(\.first).min(by: {
          MediaSortKey($0, by: query.sort) < MediaSortKey($1, by: query.sort)
        }),
        let id = first.libraryID
      {
        items.append(first)
        buffers[id]?.removeFirst()
        if buffers[id]?.isEmpty == true {
          buffers[id] = nil
          if offsets[id] != nil { break }
        }
      }
    }
    let total =
      counts.count == roots.count && counts.values.allSatisfy { (0...Int(Int32.max)).contains($0) }
      ? counts.values.reduce(0, +) : nil
    return MediaPage(items: items, next: offsets.isEmpty && buffers.isEmpty ? nil : offset + items.count, total: total)
  }
}

enum PhotoPull: Equatable, Sendable {
  case stay, showDetails, hideDetails, dismiss

  static func resolve(distance: Double, velocity: Double, showingDetails: Bool) -> Self {
    guard distance.isFinite, velocity.isFinite, abs(distance) > 12 else { return .stay }
    let projected = distance + min(140, max(-140, velocity * 0.12))
    if distance > 0, projected >= 90 {
      return showingDetails ? .hideDetails : .dismiss
    }
    return !showingDetails && distance < 0 && projected <= -68 ? .showDetails : .stay
  }
}
