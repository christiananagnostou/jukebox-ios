import Foundation

struct MovieHome {
  enum Shelf: String, CaseIterable, Identifiable {
    case watching, genres, links, favorites, unwatched, shortFilms, newest
    var id: Self { self }

    var title: String {
      switch self {
      case .watching: "Continue watching"
      case .links: "Shortcuts"
      case .favorites: "Favorites"
      case .unwatched: "Unwatched"
      case .newest: "Recently added"
      case .genres: "Browse by genre"
      case .shortFilms: "Under 90 minutes"
      }
    }
  }

  enum Budget: Int, CaseIterable {
    case any = 0, halfHour = 30, hour = 60, ninety = 90, twoHours = 120

    func includes(_ item: LibraryMedia) -> Bool {
      guard self != .any else { return true }
      guard let duration = item.duration, duration > 0 else { return false }
      return duration <= Double(rawValue * 60)
    }
  }

  struct Genre: Identifiable {
    let name: String
    let item: LibraryMedia
    var id: String { name.genreTitle }
  }

  let fresh: Bool
  let shelves: [Shelf]
  let movies: [Shelf: [LibraryMedia]]
  let genres: [Genre]

  init(rows: [MediaShelf: [LibraryMedia]], hasPlaces: Bool, day: Int, budget: Budget) {
    var seen = Set<String>()
    let watching = ((rows[.local] ?? []) + (rows[.resume] ?? [])).filter { seen.insert($0.id).inserted }
    let newest = rows[.newest] ?? []
    let favorites = rows[.favorites] ?? []
    let unplayed = rows[.unwatched] ?? []
    let firstVisit = !hasPlaces && watching.isEmpty && favorites.isEmpty
      && !newest.contains { $0.played || $0.lastPlayed != nil || $0.resume > 0 || $0.favorite }
    fresh = firstVisit
    if firstVisit {
      let sample = (newest + unplayed).filter { seen.insert($0.id).inserted }
      let rotated = AlbumRecommendations.rotated(sample, by: max(day, 0))
      var names = Set<String>()
      var scenes: [Genre] = []
      for item in rotated {
        if let name = item.genres.first(where: {
          !$0.genreTitle.isEmpty && names.insert($0.genreTitle).inserted
        }) {
          scenes.append(Genre(name: name, item: item))
        }
        if scenes.count == 6 { break }
      }
      genres = scenes
      let short = rotated.filter { Budget.ninety.includes($0) && ($0.duration ?? 0) < 90 * 60 }
      let latest = Set(newest.map(\.id))
      let different = short.filter { !latest.contains($0.id) }
      let picks = different.count >= 3 ? different : short
      let featured = Set(picks.map(\.id))
      let rest = newest.filter { !featured.contains($0.id) }
      movies = [.shortFilms: picks, .newest: rest]
      shelves = [scenes.isEmpty ? nil : Shelf.genres, .links, picks.isEmpty ? nil : .shortFilms,
        rest.isEmpty ? nil : .newest].compactMap { $0 }
    } else {
      genres = []
      seen.formUnion(favorites.map(\.id))
      let unwatched = unplayed.filter { !$0.played && seen.insert($0.id).inserted }
      let rest = newest.filter { !seen.contains($0.id) }
      movies = [.watching: watching, .favorites: FavoriteShelf.featured(favorites, day: day),
        .unwatched: AlbumRecommendations.rotated(unwatched.filter(budget.includes), by: max(day, 0)),
        .newest: rest]
      shelves = [watching.isEmpty ? nil : Shelf.watching, .links, favorites.isEmpty ? nil : .favorites,
        unwatched.isEmpty ? nil : .unwatched, rest.isEmpty ? nil : .newest].compactMap { $0 }
    }
  }
}

extension MediaSpace {
  struct MovieRequest: Equatable, Sendable {
    let shelf: MediaShelf
    let query: MediaQuery
    let refresh: Int
  }

  var movieRequests: [MovieRequest] {
    guard section == .movies else { return [] }
    return homeShelves.compactMap { shelf in
      guard let query = homeQuery(shelf), let feed = shelves[shelf] else { return nil }
      return MovieRequest(shelf: shelf, query: query, refresh: feed.refreshToken)
    }
  }

  func prepareMovies(_ requests: [MovieRequest]) async {
    await withTaskGroup(of: Void.self) { group in
      for request in requests {
        group.addTask { await self.prepareMovieShelf(request) }
      }
    }
  }

  private func prepareMovieShelf(_ request: MovieRequest) async {
    guard !Task.isCancelled, let feed = shelves[request.shelf],
      feed.refreshToken == request.refresh, homeQuery(request.shelf) == request.query else { return }
    await feed.prepare(request.query)
  }

  func movieHome(budget: MovieHome.Budget, now: Date = .now) -> MovieHome? {
    guard section == .movies, selected != nil else { return nil }
    var rows = [MediaShelf: [LibraryMedia]]()
    for request in movieRequests {
      guard let feed = shelves[request.shelf] else { return nil }
      let matches = feed.query == request.query
      if matches, feed.hasPage {
        rows[request.shelf] = shelfItems(request.shelf)
      } else if request.shelf == .local, let cached = cachedTitles(for: request.query) {
        rows[.local] = cached.filter { localPlace(for: $0) != nil }
      } else if matches, case .failed = feed.phase {
        continue
      } else {
        return nil
      }
    }
    let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
    return MovieHome(rows: rows, hasPlaces: !places.isEmpty, day: day, budget: budget)
  }
}
