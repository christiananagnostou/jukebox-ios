import Foundation

extension MediaQuery {
  var isYearCollage: Bool {
    library.section == .photos && kind == .photo && sort == .random && year != nil
  }

  func displayPolicy(offset: Int, refresh: Bool) -> QueryPolicy {
    let stable = offset == 0 && selection == nil && projection == .display
      && text.isEmpty && !favorites && playback == .any && sort != .recent && (sort != .random || isYearCollage)
      && (sort != .newest || ids.isEmpty)
    return .display(retain: stable, refresh: refresh)
  }
}

struct MediaPageReader: MediaPageReading {
  struct Key: Hashable, Sendable {
    let query: MediaQuery
    let offset: Int
  }
  typealias Cache = QueryCache<Key, MediaPage>

  let service: any MediaCatalogServing
  let cache: Cache
  var policy: QueryPolicy = .concurrent

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    guard offset >= 0, (1...query.maximumLimit).contains(query.limit) else { throw ClientError.invalidResponse }
    let readPolicy: QueryPolicy = service is OfflineBooksCatalog || query.projection == .progress
      || (query.sort == .random && !query.isYearCollage) ? .direct : policy
    return try await cache.read(Key(query: query, offset: offset), policy: readPolicy) { [service] in
      let page = try await service.mediaPage(query, offset: offset)
      let expected = Set(query.ids)
      let kinds = query.kinds
      guard page.items.count <= query.limit, page.items.allSatisfy({
        $0.libraryID == query.library.id && kinds.contains($0.kind) && (expected.isEmpty || expected.contains($0.id))
          && (!query.isYearCollage || $0.year == query.year)
      }),
        page.next.map({ $0 > offset && !page.items.isEmpty }) ?? true
      else { throw ClientError.invalidResponse }
      return page
    }
  }
}

extension MediaCatalogServing {
  func verifiedItem(_ id: String, kind: LibraryMedia.Kind, in library: MediaLibrary) async throws -> LibraryMedia {
    try Task.checkCancellation()
    let request = MediaQuery(library: library, kind: kind, ids: [id], limit: 1)
    let match = try await mediaPage(request, offset: 0)
    try Task.checkCancellation()
    guard match.items.count == 1, let item = match.items.first, item.id == id,
      item.libraryID == library.id, item.kind == kind else { throw ClientError.forbidden }
    return item
  }
}
