import Foundation

extension CatalogQuery {
  func displayPolicy(force: Bool) -> QueryPolicy {
    if albumCoverTagsOnly { return .concurrent }
    let stable = offset == 0 && search.isEmpty && ids.isEmpty && shelf == nil && !includeDetails
      && !rankArtistSongs && !options.favoritesOnly && options.sort != .recentlyAdded
    return .display(retain: stable, refresh: force)
  }
}

@MainActor final class MusicQueries {
  struct Artist: Hashable, Sendable {
    let library: String
    let item: MusicItem
  }
  struct Genres: Hashable, Sendable {
    let library: String
    let offset: Int
  }

  let albums = AlbumPageCache()
  let pages = QueryCache<CatalogQuery, CatalogPage>()
  let artists = QueryCache<Artist, MusicItem>()
  let genres = QueryCache<Genres, MusicGenrePage>()
  let homeGenres = QueryCache<String, [HomeGenre]>()
  let years = QueryCache<String, CatalogYearFacet>(capacity: 0)

  func page(
    _ query: CatalogQuery, from service: any MusicCatalogServing, policy: QueryPolicy
  ) async throws -> CatalogPage {
    try await pages.read(query, policy: service is OfflineCatalog ? .direct : policy) {
      let page = try await service.catalogPage(query)
      if query.albumCoverTagsOnly || query.displayPolicy(force: false) == .browse {
        guard (0...query.pageLimit).contains(page.rawCount), page.items.count <= page.rawCount
        else { throw ClientError.invalidResponse }
      }
      return page
    }
  }

  func invalidate() {
    pages.invalidate()
    artists.invalidate()
    genres.invalidate()
    homeGenres.invalidate()
    years.invalidate()
  }

  func clear() {
    albums.clear()
    pages.clear()
    artists.clear()
    genres.clear()
    homeGenres.clear()
    years.clear()
  }
}
