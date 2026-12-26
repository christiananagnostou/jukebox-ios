struct BookHome: Equatable {
  struct Shelf: Identifiable, Equatable {
    enum ID: String { case wanted, favorites, recordings, series, finished, newest }

    let id: ID
    let title: String
    let items: [LibraryMedia]
    let query: MediaQuery
  }

  let books: [LibraryMedia]
  let audiobooks: [LibraryMedia]
  let shelves: [Shelf]
  enum Slot: Hashable { case reader, audio, shelves }
  private(set) var loading = Set<Slot>()

  var isEmpty: Bool { loading.isEmpty && books.isEmpty && audiobooks.isEmpty && shelves.isEmpty }

  init(
    library: MediaLibrary, rows: [MediaShelf: [LibraryMedia]], lists: BookLists,
    pending: Set<MediaShelf> = []
  ) {
    let finished = Set(lists.finished)
    var inProgress = finished
    let reading = pending.contains(.local) ? [] : ((rows[.local] ?? []) + (rows[.resume] ?? [])).filter {
      inProgress.insert($0.id).inserted
    }
    audiobooks = reading.filter { $0.kind == .audioBook }
    var titles = reading.filter { $0.kind == .book }
    var waiting: Set<Slot> = []
    if pending.contains(.local) {
      waiting = [.reader, .audio]
    } else {
      if audiobooks.isEmpty, pending.contains(.resume) { waiting.insert(.audio) }
      for source in [MediaShelf.wanted, .newest, .favorites] where titles.isEmpty {
        if pending.contains(source) {
          waiting.insert(.reader)
          break
        }
        if let item = rows[source]?.first(where: { $0.kind == .book && !finished.contains($0.id) }) {
          titles.append(item)
        }
      }
    }
    books = titles
    if !pending.isEmpty {
      shelves = []
      loading = waiting.union([.shelves])
      return
    }
    let saved = rows[.wanted] ?? []
    let latest = rows[.newest] ?? []
    let favorites = rows[.favorites] ?? []
    let recordings = rows[.recordings] ?? []
    var result: [Shelf] = []
    var shown = Set((books + audiobooks).map(\.id))
    func add(_ id: Shelf.ID, _ title: String, _ items: [LibraryMedia], _ query: MediaQuery) {
      guard !items.isEmpty else { return }
      result.append(Shelf(id: id, title: title, items: items, query: query))
      shown.formUnion(items.map(\.id))
    }

    add(.wanted, BookTab.wanted.rawValue, saved.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .wanted))
    add(.favorites, "Favorites", favorites, MediaQuery(library: library, favorites: true))
    add(.recordings, BookTab.audio.rawValue, recordings.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .audio))

    if let name = books.first?.series, !name.isEmpty {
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
    if let pending = progressRequests[request.shelf], pending.request == request,
      feed.query == request.query, feed.nextOffset != nil {
      await advanceProgress(request, in: feed, kind: pending.kind)
    } else {
      progressRequests[request.shelf] = nil
      await feed.prepare(request.query)
      if request.shelf == .resume || request.shelf == .local,
        feed.phase == .ready, feed.nextOffset != nil,
        !feed.items.contains(where: { showsProgress($0, on: request.shelf) }) {
        await advanceProgress(request, in: feed, kind: nil)
      }
    }
  }

  func moreBookProgress(after item: LibraryMedia) async {
    guard !Task.isCancelled, section == .books, let selected, item.libraryID == selected.id else { return }
    let localEnd = shelfItems(.local).last { $0.kind == item.kind }
    for shelf in [MediaShelf.local, .resume] {
      guard let feed = shelves[shelf], feed.phase == .ready, feed.nextOffset != nil,
        feed.query == homeQuery(shelf) else { continue }
      let end = shelf == .local ? localEnd : shelfItems(.resume).last { $0.kind == item.kind } ?? localEnd
      guard end?.id == item.id else { continue }
      guard let query = feed.query else { continue }
      let request = BookRequest(shelf: shelf, query: query, refresh: feed.refreshToken)
      await advanceProgress(request, in: feed, kind: item.kind)
      return
    }
  }

  private func advanceProgress(
    _ request: BookRequest, in feed: MediaBrowser, kind: LibraryMedia.Kind?
  ) async {
    guard !Task.isCancelled, feed.nextOffset != nil, feed.phase != .loadingMore,
      feed.refreshToken == request.refresh, feed.query == request.query,
      homeQuery(request.shelf) == request.query else { return }
    progressRequests[request.shelf] = (request, kind)
    for _ in 0..<2 {
      let count = feed.items.count
      await feed.more()
      guard !Task.isCancelled, feed.phase == .ready, feed.refreshToken == request.refresh,
        feed.query == request.query, homeQuery(request.shelf) == request.query else { return }
      let found = feed.items.dropFirst(count).contains {
        (kind == nil || $0.kind == kind) && showsProgress($0, on: request.shelf)
      }
      guard found || feed.nextOffset == nil else { continue }
      progressRequests[request.shelf] = nil
      if !found, request.shelf == .local, let kind, let server = shelves[.resume],
        server.phase == .ready, !shelfItems(.resume).contains(where: { $0.kind == kind }),
        let next = bookRequests.first(where: { $0.shelf == .resume }) {
        await advanceProgress(next, in: server, kind: kind)
      }
      return
    }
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
    if shelves[.local]?.nextOffset != nil, let local = rows[.local] {
      let kinds = Set(local.map(\.kind))
      rows[.resume]?.removeAll { kinds.contains($0.kind) }
    }
    return BookHome(library: library, rows: rows, lists: bookLists, pending: pending)
  }

  private func cachedBooks(for query: MediaQuery) -> [LibraryMedia]? {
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

  func listeningPoint(for item: LibraryMedia) -> MediaResumePoint {
    MediaResumePoint(localPlace(for: item)?.position ?? item.resume, duration: item.duration)
  }
}
