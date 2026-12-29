import Foundation

struct LibraryBookmarkSelection: Hashable, Sendable {
  let item: LibraryMedia
  let page: Int
}

struct LibraryBookBookmarks: Identifiable, Sendable {
  struct ID: Hashable, Sendable {
    let library: String
    let item: String
  }

  let item: LibraryMedia
  let library: MediaLibrary
  let guide: BookGuide
  var id: ID { ID(library: library.id, item: item.id) }

  @concurrent static func load(
    libraries: [MediaLibrary], from service: any MediaPageReading, access: CatalogSnapshotAccess
  ) async throws -> [Self] {
    let keys = try await access.storage.bookGuideKeys(access)
    guard !keys.isEmpty else { return [] }
    var rows: [Self] = []
    var visited = Set<String>()
    for library in libraries where library.section == .books && visited.insert(library.id).inserted {
      try await check(library, access: access)
      let request = MediaQuery(library: library, kind: .book, projection: .sortKeys)
      var offset = 0
      var seen = Set<String>()
      while true {
        try await check(library, access: access)
        let page = try await service.mediaPage(request, offset: offset)
        try await check(library, access: access)
        guard page.items.count <= request.limit else { throw ClientError.invalidResponse }
        let initial = seen.count
        let candidates = try page.items.filter { item in
          guard item.libraryID == library.id, item.kind == .book else { throw ClientError.invalidResponse }
          return seen.insert(item.id).inserted
        }
        let guides = try await access.storage.bookmarkedGuides(candidates, in: library.id, keys: keys, access: access)
        if !guides.isEmpty {
          let ids = candidates.map(\.id).filter { guides[$0] != nil }
          let details = MediaQuery(library: library, kind: .book, ids: ids, limit: ids.count)
          var remaining = Set(ids)
          var detailOffset = 0
          while !remaining.isEmpty {
            try await check(library, access: access)
            let batch = try await service.mediaPage(details, offset: detailOffset)
            try await check(library, access: access)
            guard batch.items.count <= details.limit else { throw ClientError.invalidResponse }
            let count = remaining.count
            for book in batch.items {
              guard book.libraryID == library.id, book.kind == .book, remaining.remove(book.id) != nil,
                let guide = guides[book.id] else { throw ClientError.invalidResponse }
              rows.append(Self(item: book, library: library, guide: guide))
            }
            guard let next = batch.next else { break }
            guard next > detailOffset, remaining.count < count else { throw ClientError.invalidResponse }
            detailOffset = next
          }
        }
        guard let next = page.next else { break }
        guard next > offset, seen.count > initial else { throw ClientError.invalidResponse }
        offset = next
      }
    }
    for library in libraries where library.section == .books {
      try await check(library, access: access)
    }
    return rows.sorted { lhs, rhs in
      let title = lhs.item.title.localizedStandardCompare(rhs.item.title)
      if title != .orderedSame { return title == .orderedAscending }
      if lhs.library.id != rhs.library.id { return lhs.library.id < rhs.library.id }
      return lhs.item.id < rhs.item.id
    }
  }

  private static func check(_ library: MediaLibrary, access: CatalogSnapshotAccess) async throws {
    try Task.checkCancellation()
    guard await access.storage.allowsReading(access, in: library.id) else { throw CancellationError() }
    try Task.checkCancellation()
  }
}
