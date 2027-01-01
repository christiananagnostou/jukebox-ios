extension MediaSpace {
  enum HomeShelves: Sendable {
    case movies([MovieHome.Shelf])
    case photos([PhotoHomeSection])
    case books([BookHome.Shelf.ID])

    var section: MediaSection {
      switch self {
      case .movies: .movies
      case .books: .books
      case .photos: .photos
      }
    }
  }

  func prepareVisibleHome(_ visible: HomeShelves, in root: MediaLibrary) async {
    guard selected == root, !Task.isCancelled else { return }
    switch visible {
    case .movies(let shelves):
      await prepareHome(movieRequests(visible: shelves))
    case .books(let shelves):
      await prepareHome(bookHome(in: root, visible: shelves).requests)
    case .photos(let shelves):
      let requests = homeRequests(for: Set(shelves.compactMap(\.shelf)))
      async let photos: Void = prepareHome(requests)
      if PhotoHomeSection.needsFolders(shelves) { await loadFolders() }
      await photos
    }
  }

  struct HomeRequest: Identifiable, Equatable, Sendable {
    var id: MediaShelf { shelf }

    let shelf: MediaShelf
    let query: MediaQuery
    let refresh: Int
  }

  func confirmedEmpty(_ shelf: MediaShelf) -> Bool {
    guard let feed = shelves[shelf], let query = homeQuery(shelf), feed.query == query else { return false }
    return feed.phase == .ready && feed.hasCurrentPage && feed.items.isEmpty
      && feed.total == 0 && feed.nextOffset == nil
  }

  var homeRequests: [HomeRequest] { homeRequests(for: Set(homeShelves)) }

  func homeRequests(for visible: Set<MediaShelf>) -> [HomeRequest] {
    homeShelves.compactMap { visible.contains($0) ? homeRequest(for: $0) : nil }
  }

  func homeRequest(for shelf: MediaShelf) -> HomeRequest? {
    guard let query = homeQuery(shelf), let feed = shelves[shelf] else { return nil }
    return HomeRequest(shelf: shelf, query: query, refresh: feed.refreshToken)
  }

  func cachedTitles(for query: MediaQuery) -> [LibraryMedia]? {
    let ids = query.selection?.prefix(query.limit) ?? query.ids[...]
    guard !ids.isEmpty else { return nil }
    var missing = Set(ids)
    var found: [String: LibraryMedia] = [:]
    for shelf in homeShelves {
      guard let feed = shelves[shelf], feed.query?.library == query.library else { continue }
      for item in feed.items where item.libraryID == query.library.id && missing.remove(item.id) != nil {
        found[item.id] = item
      }
      if missing.isEmpty { return ids.compactMap { found[$0] } }
    }
    return nil
  }

  func homeQuery(_ shelf: MediaShelf) -> MediaQuery? {
    guard let selected, let request = shelf.request(in: selected, places: places, lists: bookLists) else {
      return nil
    }
    if shelf == .rediscover, let query = photoYears?.query(for: chosenPhotoYear) { return query }
    return shelf == .local ? request : acrossPhotos(request)
  }

  func failedHomeRequests(_ requests: [HomeRequest]) -> [HomeRequest] {
    requests.filter { request in
      guard let feed = shelves[request.shelf], feed.query == request.query,
        case .failed = feed.phase else { return false }
      return true
    }
  }

  func prepareHome(_ requests: [HomeRequest]) async {
    await withTaskGroup(of: Void.self) { group in
      for request in requests {
        group.addTask { await self.prepareShelf(request) }
      }
    }
  }

  func prepareShelf(_ request: HomeRequest) async {
    guard !Task.isCancelled, homeRequest(for: request.shelf) == request,
      let feed = shelves[request.shelf] else { return }
    if request.shelf == .rediscover {
      await prepareTimeline(request, in: feed)
    } else if section == .books, request.shelf == .local || request.shelf == .resume {
      await prepareBookProgress(request, in: feed)
    } else {
      await feed.prepare(request.query)
    }
  }
}
