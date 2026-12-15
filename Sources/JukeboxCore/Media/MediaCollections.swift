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

extension MediaCatalogServing {
  func mediaFolders(_ library: MediaLibrary) async throws -> [MediaFolder] { [] }
}

struct CombinedPhotoPage {
  var offsets: [String: Int] = [:]
  private var counts: [String: Int] = [:]
  private var buffers: [String: ArraySlice<LibraryMedia>] = [:]

  private static func precedes(_ lhs: LibraryMedia, _ rhs: LibraryMedia) -> Bool {
    if lhs.sortDate != rhs.sortDate {
      return (lhs.sortDate ?? .distantPast) > (rhs.sortDate ?? .distantPast)
    }
    let order = (lhs.sortName ?? lhs.title).localizedStandardCompare(rhs.sortName ?? rhs.title)
    return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
  }

  mutating func load(
    _ query: MediaQuery, service: any MediaCatalogServing, offset: Int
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
        let first = buffers.values.lazy.compactMap(\.first).min(by: Self.precedes),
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

struct PhotoScrub: Equatable, Sendable {
  let level: Int
  init(displacement: Double, width: Double) {
    guard width > 0, width.isFinite, displacement.isFinite, abs(displacement) > 10 else {
      level = 0
      return
    }
    let fraction = min(1, abs(displacement) / max(1, width * 0.46))
    level = (displacement > 0 ? 1 : -1) * max(1, Int((fraction * 8).rounded()))
  }

  var direction: Int { level.signum() }
  var interval: Duration {
    .milliseconds(550 / (1 + abs(level) * abs(level) / 6))
  }

  func next(in photos: PhotoSequence, after current: String?) -> String? {
    guard direction != 0, let index = photos.index(of: current),
      photos.images.indices.contains(index + direction)
    else { return nil }
    return photos.images[index + direction].id
  }
}
