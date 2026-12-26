struct BookHome: Equatable {
  struct Shelf: Identifiable, Equatable {
    enum ID: String { case local = "also-reading", wanted, favorites, recordings, series, finished, newest }

    let id: ID
    let title: String
    let items: [LibraryMedia]
    let query: MediaQuery
  }

  let book: LibraryMedia?
  let audio: LibraryMedia?
  let shelves: [Shelf]
  enum Slot: Hashable { case reader, audio, shelves }
  private(set) var loading = Set<Slot>()

  var isEmpty: Bool { loading.isEmpty && book == nil && audio == nil && shelves.isEmpty }

  init(
    library: MediaLibrary, rows: [MediaShelf: [LibraryMedia]], lists: BookLists,
    pending: Set<MediaShelf> = []
  ) {
    let finished = Set(lists.finished)
    var waiting: Set<Slot> = []
    func first(_ kind: LibraryMedia.Kind, in priority: [MediaShelf]) -> LibraryMedia? {
      for source in priority {
        if pending.contains(source) {
          waiting.insert(kind == .book ? .reader : .audio)
          return nil
        }
        if let item = rows[source]?.first(where: { $0.kind == kind && !finished.contains($0.id) }) {
          return item
        }
      }
      return nil
    }
    let hero = first(.book, in: [.local, .wanted, .newest, .favorites])
    let listening = first(.audioBook, in: [.local, .resume])
    book = hero
    audio = listening
    if !pending.isEmpty {
      shelves = []
      loading = waiting.union([.shelves])
      return
    }
    var inProgress = Set<String>()
    let reading = ((rows[.local] ?? []) + (rows[.resume] ?? [])).filter {
      !finished.contains($0.id) && inProgress.insert($0.id).inserted
    }
    let saved = rows[.wanted] ?? []
    let latest = rows[.newest] ?? []
    let favorites = rows[.favorites] ?? []
    let recordings = rows[.recordings] ?? []
    var result: [Shelf] = []
    var shown = Set([hero?.id, listening?.id].compactMap { $0 })
    func add(_ id: Shelf.ID, _ title: String, _ items: [LibraryMedia], _ query: MediaQuery) {
      guard !items.isEmpty else { return }
      result.append(Shelf(id: id, title: title, items: items, query: query))
      shown.formUnion(items.map(\.id))
    }

    add(.local, "Also reading", reading.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .reading))
    add(.wanted, BookTab.wanted.rawValue, saved.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .wanted))
    add(.favorites, "Favorites", favorites, MediaQuery(library: library, favorites: true))
    add(.recordings, BookTab.audio.rawValue, recordings.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .audio))

    if let name = hero?.series, !name.isEmpty {
      var seen = Set<String>()
      let candidates = (reading + saved) + (latest + favorites) + recordings
      let volumes = candidates
        .filter { $0.series == name && seen.insert($0.id).inserted }
        .sorted { ($0.volume ?? .max) < ($1.volume ?? .max) }
      if volumes.count > 1 {
        add(.series, name, volumes, MediaQuery(library: library, credit: .init(role: .series, name: name)))
      }
    }
    add(.finished, BookTab.finished.rawValue, rows[.finished] ?? [],
      MediaQuery(library: library, bookTab: .finished))
    add(.newest, "Recently added", latest.filter { !shown.contains($0.id) && !finished.contains($0.id) },
      MediaQuery(library: library, sort: .newest, kind: .book))
    shelves = result
  }
}

extension MediaSpace {
  struct BookRequest: Equatable, Sendable {
    let shelf: MediaShelf
    let query: MediaQuery
    let refresh: Int
  }

  var bookRequests: [BookRequest] {
    homeShelves.compactMap { shelf in
      guard let query = homeQuery(shelf), let feed = shelves[shelf] else { return nil }
      return BookRequest(shelf: shelf, query: query, refresh: feed.refreshToken)
    }
  }

  func prepareBooks(_ requests: [BookRequest]) async {
    await withTaskGroup(of: Void.self) { group in
      for request in requests {
        group.addTask { await self.prepareBookShelf(request) }
      }
    }
  }

  private func prepareBookShelf(_ request: BookRequest) async {
    guard !Task.isCancelled, let feed = shelves[request.shelf],
      feed.refreshToken == request.refresh, homeQuery(request.shelf) == request.query
    else { return }
    await feed.prepare(request.query)
  }

  func bookHome(in library: MediaLibrary) -> BookHome {
    guard library == selected else { return BookHome(library: library, rows: [:], lists: .init()) }
    var pending = Set<MediaShelf>()
    var rows: [MediaShelf: [LibraryMedia]] = [:]
    for request in bookRequests {
      guard let feed = shelves[request.shelf] else { continue }
      let matches = feed.query == request.query
      if matches, feed.hasPage {
        rows[request.shelf] = shelfItems(request.shelf)
      } else if let cached = cachedBooks(for: request.query) {
        rows[request.shelf] = request.shelf == .local ? cached.filter { localPlace(for: $0) != nil } : cached
      } else if matches, case .failed = feed.phase {
        continue
      } else {
        pending.insert(request.shelf)
      }
    }
    return BookHome(library: library, rows: rows, lists: bookLists, pending: pending)
  }

  private func cachedBooks(for query: MediaQuery) -> [LibraryMedia]? {
    guard !query.ids.isEmpty else { return nil }
    var missing = Set(query.ids)
    var found: [String: LibraryMedia] = [:]
    for shelf in homeShelves {
      guard let feed = shelves[shelf], feed.query?.library == query.library else { continue }
      for item in feed.items where item.libraryID == query.library.id && missing.remove(item.id) != nil {
        found[item.id] = item
      }
      if missing.isEmpty { return query.ids.compactMap { found[$0] } }
    }
    return nil
  }

  func listeningPoint(for item: LibraryMedia) -> MediaResumePoint {
    MediaResumePoint(localPlace(for: item)?.position ?? item.resume, duration: item.duration)
  }
}
