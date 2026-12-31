import Foundation

struct BookHome: Equatable {
  struct Shelf: Identifiable, Equatable {
    enum ID: String, CaseIterable, Sendable {
      case reader, audio, series, wanted, recordings, favorites, explore, newest, finished

      fileprivate func sources(hasDirectory: Bool) -> [MediaShelf] {
        switch self {
        case .reader, .audio: [.local, .resume]
        case .series: hasDirectory ? [.local, .resume, .wanted, .newest, .favorites] : []
        case .wanted: [.wanted]
        case .recordings: [.recordings]
        case .favorites: [.favorites]
        case .explore: [.local, .resume, .newest]
        case .newest: [.newest]
        case .finished: [.finished]
        }
      }
    }

    let id: ID
    let title: String
    let items: [LibraryMedia]
    let query: MediaQuery
  }

  let books: [LibraryMedia]
  let audiobooks: [LibraryMedia]
  let shelves: [Shelf]
  let requests: [MediaSpace.HomeRequest]
  let syncFinished: Bool
  enum Slot: Hashable { case reader, audio, shelves }
  private(set) var loading = Set<Slot>()

  var isEmpty: Bool { loading.isEmpty && books.isEmpty && audiobooks.isEmpty && shelves.isEmpty }

  init(
    library: MediaLibrary, rows: [MediaShelf: [LibraryMedia]], lists: BookLists,
    pending: Set<MediaShelf> = [], directory: BookDirectory? = nil,
    selectedBook: String? = nil, started: [String] = [],
    visible: Set<Shelf.ID> = Set(Shelf.ID.allCases), requests: [MediaSpace.HomeRequest] = []
  ) {
    self.requests = requests
    syncFinished = visible.contains(.finished) || requests.contains { $0.shelf == .resume }
    let finished = Set(lists.finished)
    var inProgress = finished
    let reading = pending.contains(.local) ? [] : ((rows[.local] ?? []) + (rows[.resume] ?? [])).filter {
      inProgress.insert($0.id).inserted
    }
    audiobooks = visible.contains(.audio) ? reading.filter { $0.kind == .audioBook } : []
    var titles = reading.filter { $0.kind == .book }
    var waiting: Set<Slot> = []
    if visible.contains(.audio), audiobooks.isEmpty, !pending.isDisjoint(with: [.local, .resume]) {
      waiting.insert(.audio)
    }
    if visible.contains(.reader), pending.contains(.local) {
      waiting.insert(.reader)
    } else if visible.contains(.reader), titles.isEmpty {
      for source in [MediaShelf.wanted, .newest, .favorites] {
        if pending.contains(source) {
          waiting.insert(.reader)
          break
        }
        if let item = rows[source]?.first(where: { $0.kind == .book && !finished.contains($0.id) }) {
          titles.append(item)
          break
        }
      }
      if titles.isEmpty, pending.contains(.resume) { waiting.insert(.reader) }
    }
    let latest = rows[.newest] ?? []
    let favorites = rows[.favorites] ?? []
    let discovering = visible.contains(.explore) && reading.isEmpty && lists.wanted.isEmpty
      && finished.isEmpty && started.isEmpty && (latest.count > 1 || !visible.contains(.reader))
    if discovering, visible.contains(.reader), !pending.isEmpty { waiting.insert(.reader) }
    books = visible.contains(.reader) && !discovering ? titles : []
    if !pending.isEmpty {
      shelves = []
      if visible.contains(where: { $0 != .reader && $0 != .audio }) { waiting.insert(.shelves) }
      loading = waiting
      return
    }
    let saved = rows[.wanted] ?? []
    let recordings = rows[.recordings] ?? []
    var result: [Shelf] = []
    var shown = Set((books + audiobooks).map(\.id))
    func add(_ id: Shelf.ID, _ title: String, _ items: [LibraryMedia], _ query: MediaQuery) {
      guard visible.contains(id), !items.isEmpty else { return }
      result.append(Shelf(id: id, title: title, items: items, query: query))
      shown.formUnion(items.map(\.id))
    }

    let wanted = saved.filter { !shown.contains($0.id) }
    if visible.contains(.series), let directory,
      let current = titles.first(where: { $0.id == selectedBook }) ?? titles.first,
      inProgress.contains(current.id), let name = current.series,
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let credit = BookCredit(role: .series, name: name)
      if let id = directory.nextID(after: current, in: credit), !inProgress.contains(id), !started.contains(id),
        !(rows[.finished] ?? []).contains(where: { $0.id == id }) {
        let matches = (saved + favorites + latest).filter { $0.id == id }
        if let next = matches.first, matches.allSatisfy({ Self.canPair(current, $0, in: library) }) {
          add(.series, name, [current, next], MediaQuery(library: library, credit: credit))
        }
      }
    }
    add(.wanted, BookTab.wanted.rawValue, wanted,
      MediaQuery(library: library, bookTab: .wanted))
    add(.recordings, BookTab.audio.rawValue, recordings.filter { !shown.contains($0.id) },
      MediaQuery(library: library, bookTab: .audio))
    add(.favorites, "Favorites", favorites, MediaQuery(library: library, favorites: true))
    if discovering {
      let available = latest.filter { !shown.contains($0.id) }
      let picks = visible.contains(.newest) && available.count >= 6 ? available.dropFirst(3) : available[...]
      add(.explore, "Discover books", Array(picks), MediaQuery(library: library, kind: .book))
    }
    let newest = latest.filter {
      !shown.contains($0.id) && (!visible.contains(.finished) || !finished.contains($0.id))
    }
    add(.newest, "Recently added", newest,
      MediaQuery(library: library, sort: .newest, kind: .book))
    add(.finished, BookTab.finished.rawValue, rows[.finished] ?? [],
      MediaQuery(library: library, bookTab: .finished))
    shelves = result
  }

  static func selection(_ current: String?, from old: [String], to new: [String]) -> String? {
    guard let current, !new.isEmpty else { return new.first }
    if new.contains(current) { return current }
    guard let index = old.firstIndex(of: current) else { return new.first }
    let surviving = Set(new)
    for distance in 1..<old.count {
      for neighbor in [index + distance, index - distance] where old.indices.contains(neighbor) {
        if surviving.contains(old[neighbor]) { return old[neighbor] }
      }
    }
    return new.first
  }

  private static func canPair(_ current: LibraryMedia, _ next: LibraryMedia, in library: MediaLibrary) -> Bool {
    guard library.section == .books, current.libraryID == library.id, next.libraryID == library.id,
      current.kind == .book, next.kind == .book, !current.played, !next.played, next.resume == 0,
      current.series == next.series, let volume = current.volume, volume < .max, next.volume == volume + 1,
      current.canDownload != false, next.canDownload != false,
      let format = next.format, DownloadedBook.documents.contains(format.lowercased()) else { return false }
    return current.authors.contains {
      !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && next.authors.contains($0)
    }
  }
}

extension MediaSpace {
  var emptyBookLibrary: Bool {
    section == .books && confirmedEmpty(.newest) && confirmedEmpty(.recordings)
  }

  func prepareBooks(_ requests: [HomeRequest]) async {
    await withTaskGroup(of: Void.self) { group in
      for request in requests {
        group.addTask { await self.prepareBookShelf(request) }
      }
    }
  }

  private func prepareBookShelf(_ request: HomeRequest) async {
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

  func bookProgressSource(after item: LibraryMedia) -> MediaShelf? {
    guard section == .books, let selected, item.libraryID == selected.id else { return nil }
    let localEnd = shelfItems(.local).last { $0.kind == item.kind }
    for shelf in [MediaShelf.local, .resume] {
      guard let feed = shelves[shelf], feed.hasCurrentPage, feed.nextOffset != nil,
        feed.query == homeQuery(shelf) else { continue }
      let end = shelf == .local ? localEnd : shelfItems(.resume).last { $0.kind == item.kind } ?? localEnd
      if end?.id == item.id { return shelf }
    }
    return nil
  }

  func moreBookProgress(after item: LibraryMedia) async {
    guard !Task.isCancelled, let shelf = bookProgressSource(after: item),
      let feed = shelves[shelf], feed.phase == .ready, let query = feed.query else { return }
    let request = HomeRequest(shelf: shelf, query: query, refresh: feed.refreshToken)
    await advanceProgress(request, in: feed, kind: item.kind)
  }

  private func advanceProgress(
    _ request: HomeRequest, in feed: MediaBrowser, kind: LibraryMedia.Kind?
  ) async {
    guard !Task.isCancelled, feed.nextOffset != nil, feed.phase != .loadingMore,
      feed.refreshToken == request.refresh, feed.query == request.query,
      homeQuery(request.shelf) == request.query else { return }
    progressRequests[request.shelf] = (request, kind)
    for _ in 0..<2 {
      guard !Task.isCancelled else { return }
      let count = feed.items.count
      await feed.more()
      guard feed.hasCurrentPage, feed.phase == .ready, feed.refreshToken == request.refresh,
        feed.query == request.query, homeQuery(request.shelf) == request.query else { return }
      let found = feed.items.dropFirst(count).contains {
        (kind == nil || $0.kind == kind) && showsProgress($0, on: request.shelf)
      }
      guard found || feed.nextOffset == nil else { continue }
      progressRequests[request.shelf] = nil
      if !found, request.shelf == .local, let kind, let server = shelves[.resume],
        server.phase == .ready, !shelfItems(.resume).contains(where: { $0.kind == kind }),
        let next = homeRequests.first(where: { $0.shelf == .resume }) {
        await advanceProgress(next, in: server, kind: kind)
      }
      return
    }
  }

  func bookHome(
    in library: MediaLibrary, selectedBook: String? = nil,
    visible: [BookHome.Shelf.ID] = BookHome.Shelf.ID.allCases
  ) -> BookHome {
    guard library == selected else { return BookHome(library: library, rows: [:], lists: .init()) }
    let hasDirectory = bookDirectory != nil && !offlineBooks
    let sources = Set(visible.flatMap { $0.sources(hasDirectory: hasDirectory) })
    let requests = homeRequests(for: sources)
    var pending = Set<MediaShelf>()
    var rows: [MediaShelf: [LibraryMedia]] = [:]
    var started: [String] = []
    for request in requests {
      if request.shelf == .local { started = request.query.selection ?? request.query.ids }
      guard let feed = shelves[request.shelf] else { continue }
      let matches = feed.query == request.query
      if matches, feed.hasPage {
        rows[request.shelf] = shelfItems(request.shelf)
      } else if let cached = cachedTitles(for: request.query) {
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
    return BookHome(
      library: library, rows: rows, lists: bookLists, pending: pending,
      directory: finishedFailed || offlineBooks ? nil : bookDirectory, selectedBook: selectedBook, started: started,
      visible: Set(visible), requests: requests)
  }

  func listeningPoint(for item: LibraryMedia) -> MediaResumePoint {
    MediaResumePoint(localPlace(for: item)?.position ?? item.resume, duration: item.duration)
  }
}
