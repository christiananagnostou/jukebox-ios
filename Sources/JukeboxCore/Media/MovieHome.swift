import Foundation

struct MovieHome {
  enum Shelf: String, CaseIterable, Sendable {
    case watching, genres, links, favorites, unwatched, shortFilms, newest

    func sources(hasPlaces: Bool) -> [MediaShelf] {
      switch self {
      case .watching: [.local, .resume]
      case .genres, .shortFilms: hasPlaces ? [] : [.newest, .unwatched]
      case .links: []
      case .favorites: [.favorites]
      case .unwatched: [.unwatched]
      case .newest: [.newest]
      }
    }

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
  let libraryEmpty: Bool
  let shelves: [Shelf]
  let movies: [Shelf: [LibraryMedia]]
  let genres: [Genre]

  init(
    rows: [MediaShelf: [LibraryMedia]], hasPlaces: Bool, day: Int, budget: Budget,
    visible: [Shelf] = Shelf.allCases, libraryEmpty: Bool = false
  ) {
    self.libraryEmpty = libraryEmpty
    var available: Set<Shelf> = [.links]
    var seen = Set<String>()
    let progress = (rows[.local] ?? []) + (rows[.resume] ?? [])
    let watching = visible.contains(.watching) ? progress.filter { seen.insert($0.id).inserted } : []
    let newest = rows[.newest] ?? []
    let favorites = visible.contains(.favorites) ? rows[.favorites] ?? [] : []
    let unplayed = rows[.unwatched] ?? []
    let firstVisit = !hasPlaces && watching.isEmpty && favorites.isEmpty
      && !newest.contains { $0.played || $0.lastPlayed != nil || $0.resume > 0 || $0.favorite }
      && !unplayed.contains { $0.played || $0.favorite }
    fresh = firstVisit
    if firstVisit && (visible.contains(.genres) || visible.contains(.shortFilms)) {
      let sample = (newest + unplayed).filter { seen.insert($0.id).inserted }
      let rotated = AlbumRecommendations.rotated(sample, by: max(day, 0))
      var names = Set<String>()
      var scenes: [Genre] = []
      if visible.contains(.genres) {
        for item in rotated {
          if let name = item.genres.first(where: {
            !$0.genreTitle.isEmpty && names.insert($0.genreTitle).inserted
          }) {
            scenes.append(Genre(name: name, item: item))
          }
          if scenes.count == 6 { break }
        }
      }
      genres = scenes
      var picks = [LibraryMedia]()
      if visible.contains(.shortFilms) {
        picks = rotated.filter { Budget.ninety.includes($0) && ($0.duration ?? 0) < 90 * 60 }
        if visible.contains(.newest) {
          let latest = Set(newest.map(\.id))
          let different = picks.filter { !latest.contains($0.id) }
          if different.count >= 3 { picks = different }
        }
      }
      let featured = Set(picks.map(\.id))
      let rest = newest.filter { !featured.contains($0.id) }
      movies = [.shortFilms: picks, .newest: rest]
      if !scenes.isEmpty { available.insert(.genres) }
      if !picks.isEmpty { available.insert(.shortFilms) }
      if !rest.isEmpty { available.insert(.newest) }
    } else {
      genres = []
      seen.formUnion(favorites.map(\.id))
      let unwatched = visible.contains(.unwatched)
        ? unplayed.filter { !$0.played && seen.insert($0.id).inserted } : []
      let rest = newest.filter { !seen.contains($0.id) }
      movies = [.watching: watching, .favorites: FavoriteShelf.featured(favorites, day: day),
        .unwatched: AlbumRecommendations.rotated(unwatched.filter(budget.includes), by: max(day, 0)),
        .newest: rest]
      if !watching.isEmpty { available.insert(.watching) }
      if !favorites.isEmpty { available.insert(.favorites) }
      if !unwatched.isEmpty { available.insert(.unwatched) }
      if !rest.isEmpty { available.insert(.newest) }
    }
    shelves = visible.filter(available.contains)
  }
}

extension MediaSpace {
  private func hasMoviePlaces(_ visible: [MovieHome.Shelf]) -> Bool {
    guard !places.isEmpty else { return false }
    // The saved titles may have left the library. Keep the fallback once both
    // matching pages are empty, including while their cached rows refresh.
    guard visible.contains(.watching) else { return true }
    return ![MediaShelf.local, .resume].allSatisfy { shelf in
      guard let query = homeQuery(shelf), let feed = shelves[shelf], feed.query == query else { return false }
      return feed.hasPage && feed.items.isEmpty
    }
  }

  func movieRequests(visible: [MovieHome.Shelf]) -> [HomeRequest] {
    guard section == .movies else { return [] }
    let hasPlaces = hasMoviePlaces(visible)
    return homeRequests(for: Set(visible.flatMap { $0.sources(hasPlaces: hasPlaces) }))
  }

  func prepareMovies(_ requests: [HomeRequest]) async {
    await withTaskGroup(of: Void.self) { group in
      for request in requests {
        group.addTask { await self.prepareMovieShelf(request) }
      }
    }
  }

  func prepareMovieShelf(_ request: HomeRequest) async {
    guard !Task.isCancelled, let feed = shelves[request.shelf],
      feed.refreshToken == request.refresh, homeQuery(request.shelf) == request.query else { return }
    await feed.prepare(request.query)
  }

  func movieHome(
    budget: MovieHome.Budget, now: Date = .now, visible: [MovieHome.Shelf] = MovieHome.Shelf.allCases
  ) -> MovieHome? {
    guard section == .movies, selected != nil else { return nil }
    var rows = [MediaShelf: [LibraryMedia]]()
    let requests = movieRequests(visible: visible)
    for request in requests {
      guard let feed = shelves[request.shelf] else { return nil }
      let matches = feed.query == request.query
      var items: [LibraryMedia]
      if matches, feed.hasPage {
        items = shelfItems(request.shelf)
      } else if request.shelf == .local, let cached = cachedTitles(for: request.query) {
        items = cached.filter { localPlace(for: $0) != nil }
      } else if matches, case .failed = feed.phase {
        continue
      } else {
        return nil
      }
      for index in items.indices {
        let played = has(.played, on: items[index])
        let favorite = has(.favorite, on: items[index])
        if items[index].played != played { items[index].played = played }
        if items[index].favorite != favorite { items[index].favorite = favorite }
      }
      rows[request.shelf] = items
    }
    let day = Calendar.current.ordinality(of: .day, in: .era, for: now) ?? 0
    let empty = rows[.newest] != nil && rows.count == requests.count
      && rows.values.allSatisfy(\.isEmpty) && confirmedEmpty(.newest)
    return MovieHome(rows: rows, hasPlaces: hasMoviePlaces(visible), day: day, budget: budget,
      visible: visible, libraryEmpty: empty)
  }
}
