import XCTest

@testable import JukeboxCore

@MainActor final class BookHomeTests: XCTestCase {
  private let library = MediaLibrary(id: "shelf", title: "Books", section: .books)

  func testPullFinishesTheVisibleShelfAfterTheRefreshControlDetaches() async throws {
    let http = ScriptedHTTP([(200, roots()), (200, roots()), (200, books(["new"]))])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    let gesture = await hold("Items", on: http) {
      await space.refreshHome(in: root, visible: .books([.newest]))
    }
    gesture.cancel()
    await gesture.value
    let feed = try XCTUnwrap(space.shelves[.newest])
    await http.release()
    for _ in 0..<1_000 where !feed.hasCurrentPage { await Task.yield() }
    XCTAssertTrue(feed.hasCurrentPage)
    XCTAssertEqual(space.shelfItems(.newest).map(\.id), ["new"])
    let calls = await http.requests.map { $0.url?.lastPathComponent }
    XCTAssertEqual(calls, ["UserViews", "UserViews", "Items"])
  }

  func testHeroAndRecordingArriveIndependentlyOfSlowerShelves() {
    let reader = LibraryMedia(id: "read", title: "Night swim", kind: .book)
    let sound = LibraryMedia(id: "sound", title: "Low tide", kind: .audioBook, resume: 6)
    let partial: [MediaShelf: [LibraryMedia]] = [.newest: [reader], .resume: [sound]]
    let pending = BookHome(library: library, rows: partial, lists: .init(), pending: [.local, .favorites])
    XCTAssertEqual(pending.loading, [.reader, .audio, .shelves])
    XCTAssertFalse(pending.isEmpty)
    let ready = BookHome(library: library, rows: partial, lists: .init(), pending: [.favorites, .recordings])
    XCTAssertEqual(ready.books, [reader])
    XCTAssertEqual(ready.audiobooks, [sound])
    XCTAssertEqual(ready.loading, [.shelves])
    let saved = BookHome(library: library, rows: partial, lists: .init(), pending: [.wanted])
    XCTAssertTrue(saved.books.isEmpty)
    XCTAssertEqual(saved.audiobooks, [sound])
    XCTAssertEqual(saved.loading, [.reader, .shelves])
  }

  func testReadingAndAudioHaveSeparatePlacesAndPersonalShelvesStayReachable() {
    let reader = LibraryMedia(id: "a", title: "First", kind: .book, series: "Estuary", volume: 2)
    let first = LibraryMedia(id: "b", title: "Before", kind: .book, series: "Estuary", volume: 1)
    let second = LibraryMedia(id: "c", title: "Second", kind: .book)
    let wanted = LibraryMedia(id: "d", title: "Tomorrow", kind: .book)
    let sound = LibraryMedia(id: "e", title: "Dusk", kind: .audioBook, resume: 60)
    let more = LibraryMedia(id: "f", title: "Dawn", kind: .audioBook)
    let finished = LibraryMedia(id: "g", title: "Yesterday", kind: .book)
    var lists = BookLists()
    lists.toggle(wanted.id, in: .wanted)
    lists.toggle(finished.id, in: .finished)
    let rows: [MediaShelf: [LibraryMedia]] = [
      .local: [reader, second], .resume: [second, sound, finished], .wanted: [wanted],
      .favorites: [reader], .newest: [first, reader, second, wanted, finished],
      .recordings: [sound, more], .finished: [finished],
    ]
    let page = BookHome(library: library, rows: rows, lists: lists)
    XCTAssertEqual(page.books, [reader, second])
    XCTAssertEqual(page.audiobooks, [sound])
    XCTAssertEqual(page.shelves.map(\.id), [.wanted, .recordings, .favorites, .newest, .finished])
    XCTAssertEqual(page.shelves.map(\.items), [[wanted], [more], [reader], [first], [finished]])
    XCTAssertEqual(page.shelves.map(\.query.bookTab), [.wanted, .audio, .all, .all, .finished])
    XCTAssertEqual(page.shelves.first { $0.id == .favorites }?.query.favorites, true)
    XCTAssertFalse(page.shelves.contains { $0.id == .series })
  }

  func testSavedBookBeatsLatestAndCompletedTitlesNeverReplaceIt() {
    let latest = LibraryMedia(id: "a", title: "Fog", kind: .book)
    let saved = LibraryMedia(id: "b", title: "Rain", kind: .book)
    var lists = BookLists()
    lists.toggle(saved.id, in: .wanted)
    let page = BookHome(library: library, rows: [.wanted: [saved], .newest: [latest, saved]], lists: lists)
    XCTAssertEqual(page.books, [saved])
    XCTAssertTrue(page.audiobooks.isEmpty)
    XCTAssertEqual(page.shelves.map(\.items), [[latest]])
    lists.toggle(saved.id, in: .finished)
    let done = BookHome(library: library, rows: [.local: [saved], .newest: [saved], .finished: [saved]], lists: lists)
    XCTAssertTrue(done.books.isEmpty)
    XCTAssertEqual(done.shelves.map(\.id), [.finished])
    XCTAssertTrue(BookHome(library: library, rows: [:], lists: .init()).isEmpty)
  }

  func testOnlyAudiobooksAndUnavailableDurationStillHaveAHome() {
    let recording = LibraryMedia(id: "a", title: "Tide", kind: .audioBook, resume: 14)
    let page = BookHome(library: library, rows: [.resume: [recording], .recordings: [recording]], lists: .init())
    XCTAssertTrue(page.books.isEmpty)
    XCTAssertEqual(page.audiobooks, [recording])
    XCTAssertTrue(page.shelves.isEmpty)
    let fresh = BookHome(library: library, rows: [.recordings: [recording]], lists: .init())
    XCTAssertEqual(fresh.shelves.first?.query.bookTab, .audio)
  }

  private func opened(_ http: ScriptedHTTP) async throws -> MediaSpace {
    let catalog = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://example.test"), userID: "test", username: "Sample"),
      token: "fixture", deviceID: "demo", transport: http)
    let space = MediaSpace(section: .books, service: catalog)
    await space.open()
    return space
  }

  func testWarmHomeReusesAllFourPagesAndLocalProgressOnlyFetchesTheChangedList() async throws {
    let respond: @Sendable (URLRequest) -> HTTPReply = { request in
      if request.url?.lastPathComponent == "UserViews" {
        return HTTPReply(data: Data(#"{"Items":[{"Id":"shelf","Type":"UserView","CollectionType":"books","Name":"Books"}]}"#.utf8), status: 200)
      }
      let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      if query.contains(.init(name: "IncludeItemTypes", value: "Book")) || query.contains(.init(name: "Ids", value: "a")) {
        return HTTPReply(data: Data(#"{"Items":[{"Id":"a","Type":"Book","Name":"Rain"}],"TotalRecordCount":1}"#.utf8), status: 200)
      }
      return HTTPReply(data: Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8), status: 200)
    }
    let http = ScriptedHTTP(respond: respond)
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    XCTAssertEqual(space.homeRequests.map(\.shelf), [.resume, .favorites, .recordings, .newest])
    await space.prepareHome(space.homeRequests)
    let page = space.bookHome(in: root)
    let book = try XCTUnwrap(page.books.first)
    let cold = await http.requests
    XCTAssertEqual(cold.count, 5)
    let bytes = cold.reduce(0) { $0 + respond($1).data.count }
    await space.prepareHome(space.homeRequests)
    let warm = await http.requests.count
    XCTAssertEqual(warm, cold.count)
    XCTAssertEqual(space.bookHome(in: root), page)
    space.setLocalPosition(7, for: book, pageCount: 33)
    await space.prepareHome(space.homeRequests)
    let changed = await http.requests.count
    XCTAssertEqual(changed, cold.count + 1)
    XCTAssertEqual(space.shelfItems(.local).map(\.id), [book.id])
    XCTAssertEqual(space.localPlace(for: book)?.bookProgress?.pageLabel, "Page 8 of 33")

    let relaunch = try await opened(http)
    await relaunch.prepareHome(relaunch.homeRequests)
    let fresh = await http.requests.dropFirst(changed)
    XCTAssertEqual(fresh.count, cold.count)
    XCTAssertEqual(fresh.reduce(0) { $0 + respond($1).data.count }, bytes)
    XCTAssertEqual(relaunch.bookHome(in: root), page)
  }

  private func roots(_ ids: [String] = ["shelf"]) -> [String: Any] {
    ["Items": ids.map { ["Id": $0, "Type": "UserView", "CollectionType": "books", "Name": $0] }]
  }

  private func books(_ ids: [String]) -> [String: Any] {
    ["Items": ids.map { ["Id": $0, "Name": $0, "Type": "Book"] }, "TotalRecordCount": ids.count]
  }

  func testWantedAloneRequestsOnlySavedIDsAndKeepsItsOnlyBookOnWarmReturn() async throws {
    let http = ScriptedHTTP([(200, roots()), (200, books(["one"]))])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    space.setLocalPosition(2, for: volume("other", 3))
    await space.toggleBook(volume("one", 1), in: .wanted)
    XCTAssertTrue(space.bookHome(in: root, visible: []).requests.isEmpty)
    let pending = space.bookHome(in: root, visible: [.wanted])
    XCTAssertEqual(pending.requests.map(\.shelf), [.wanted])
    XCTAssertFalse(pending.syncFinished)
    XCTAssertEqual(pending.loading, [.shelves])
    await space.prepareHome(pending.requests)
    let saved = space.bookHome(in: root, visible: [.wanted])
    XCTAssertTrue(saved.books.isEmpty)
    XCTAssertEqual(saved.shelves.map(\.id), [.wanted])
    XCTAssertEqual(saved.shelves.first?.items.map(\.id), ["one"])
    await space.prepareHome(saved.requests)
    let calls = await http.requests
    XCTAssertEqual(calls.count, 2)
    XCTAssertEqual(query(try XCTUnwrap(calls.last))["Ids"], "one")
    XCTAssertEqual(space.bookHome(in: root, visible: [.wanted]), saved)
  }

  func testVisibleBooksDistinguishNoMatchesFromTwoConfirmedEmptyCatalogs() async throws {
    let http = ScriptedHTTP([(200, roots()), (200, books([])), (503, [:]), (200, books([])), (200, books([]))])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    XCTAssertTrue(space.bookHome(in: root, visible: [.wanted]).isEmpty)
    XCTAssertFalse(space.emptyBookLibrary)
    let recent = space.bookHome(in: root, visible: [.newest])
    XCTAssertEqual(recent.requests.map(\.shelf), [.newest])
    await space.prepareHome(recent.requests)
    XCTAssertFalse(space.emptyBookLibrary)
    let audio = space.bookHome(in: root, visible: [.recordings])
    XCTAssertEqual(audio.requests.map(\.shelf), [.recordings])
    await space.prepareHome(audio.requests)
    XCTAssertFalse(space.emptyBookLibrary)
    await space.prepareHome(audio.requests)
    XCTAssertTrue(space.emptyBookLibrary)
    let feed = try XCTUnwrap(space.shelves[.recordings])
    feed.markForRefresh()
    XCTAssertTrue(feed.hasPage)
    XCTAssertFalse(space.emptyBookLibrary)
    await space.prepareHome(space.bookHome(in: root, visible: [.recordings]).requests)
    XCTAssertTrue(space.emptyBookLibrary)
  }

  func testHomePullSkipsHiddenFinishedAndNeverStartsAColdSeriesScan() async throws {
    let http = ScriptedHTTP([
      (200, roots()), (200, roots()), (200, roots()), (200, roots()), (200, books(["one"])),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    await space.toggleBook(volume("one", 1), in: .wanted)
    await space.refreshBookHome(in: root, visible: [])
    await space.refreshBookHome(in: root, visible: [.series])
    await space.refreshBookHome(in: root, visible: [.wanted])
    await space.prepareHome(space.bookHome(in: root, visible: [.wanted]).requests)
    let requests = await http.requests
    XCTAssertEqual(requests.map { $0.url?.lastPathComponent },
      ["UserViews", "UserViews", "UserViews", "UserViews", "Items"])
    XCTAssertEqual(query(try XCTUnwrap(requests.last))["Ids"], "one")
    XCTAssertNil(space.bookDirectory)
  }

  func testHomePullKeepsAWarmSeriesDuringRefreshAndRetiresItOnLibrarySwitch() async throws {
    let views = roots(["shelf", "other"])
    let volumes: [[String: Any]] = ["one", "two"].enumerated().map { offset, id in
      ["Id": id, "Name": id, "Type": "Book", "Container": "epub", "Artists": ["A. Rowan"],
        "SeriesName": "Estuary", "IndexNumber": offset + 1]
    }
    let directory: [String: Any] = ["Items": volumes, "TotalRecordCount": 2]
    let first: [String: Any] = ["Items": [volumes[0]], "TotalRecordCount": 1]
    let http = ScriptedHTTP([
      (200, views), (200, directory), (200, first), (200, books([])), (200, directory), (200, books([])),
      (200, views), (200, books([])), (200, directory),
      (200, views), (200, books([])), (503, [:]),
      (200, views), (200, books([])),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    let other = try XCTUnwrap(space.libraries.first { $0 != root })
    space.setLocalPosition(1, for: volume("one", 1))
    await space.loadBookDirectory()
    func page() -> BookHome { space.bookHome(in: root, visible: [.series]) }
    for request in page().requests { await space.prepareHome([request]) }
    let pair = try XCTUnwrap(page().shelves.first)
    XCTAssertEqual(pair.items.map(\.id), ["one", "two"])
    let original = try XCTUnwrap(space.bookDirectory?.id)
    let pull = await hold("Items", on: http) { await space.refreshBookHome(in: root, visible: [.series]) }
    XCTAssertEqual(page().shelves, [pair])
    await http.release()
    await pull.value
    let renewed = try XCTUnwrap(space.bookDirectory?.id)
    XCTAssertNotEqual(original, renewed)
    XCTAssertEqual(page().shelves, [pair])
    await space.refreshBookHome(in: root, visible: [.series])
    XCTAssertEqual(space.bookDirectory?.id, renewed)
    XCTAssertEqual(page().shelves, [pair])
    XCTAssertNotNil(space.notice)
    let stale = await hold("Items", on: http) { await space.refreshBookHome(in: root, visible: [.series]) }
    space.select(other)
    await http.release()
    await stale.value
    XCTAssertNil(space.bookDirectory)
    XCTAssertTrue(page().shelves.isEmpty)
    let requests = await http.requests
    XCTAssertEqual(requests.filter { query($0)["Fields"] == "People,Tags" }.count, 3)
    XCTAssertEqual(requests.filter { query($0)["IsPlayed"] == "true" }.count, 3)
  }

  func testHiddenShelvesNeverReserveTheirBooksOrAudio() {
    let books = (1...6).map { volume("book-\($0)", $0) }
    let audio = volume("sound", 2, kind: .audioBook)
    let rows: [MediaShelf: [LibraryMedia]] = [
      .newest: books, .favorites: [books[0]], .wanted: [books[1]],
      .resume: [audio], .recordings: [audio],
    ]
    let page = BookHome(library: library, rows: rows, lists: .init(), visible: [.newest, .recordings])
    XCTAssertEqual(page.shelves.map(\.items), [[audio], books])
    XCTAssertTrue(page.books.isEmpty)
    XCTAssertTrue(page.audiobooks.isEmpty)
    for id in [BookHome.Shelf.ID.newest, .explore] {
      let alone = BookHome(library: library, rows: [.newest: books], lists: .init(), visible: [id])
      XCTAssertEqual(alone.shelves.map(\.id), [id])
      XCTAssertEqual(alone.shelves.first?.items, books)
    }
  }

  private func seedProgress(_ ids: [String], in root: MediaLibrary, on space: MediaSpace) {
    for id in ids.reversed() {
      let book = LibraryMedia(id: id, title: id, kind: .book, libraryID: root.id)
      space.setLocalPosition(1, for: book, pageCount: 3)
    }
  }

  func testProgressPagesStayInReadingOrderAndOnlyLoadMoreAtTheEnd() async throws {
    let ids = (1...29).map { "book\($0)" }
    let http = ScriptedHTTP([
      (200, roots()), (200, books(ids.prefix(12).reversed())), (503, [:]),
      (200, books(ids[12..<24].reversed())), (200, books(ids.suffix(5).reversed())),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    seedProgress(ids, in: root, on: space)
    let local = try XCTUnwrap(space.homeRequests.first { $0.shelf == .local })
    await space.prepareHome([local])
    let initial = space.bookHome(in: root).books
    XCTAssertEqual(initial.map(\.id), Array(ids.prefix(12)))
    await space.moreBookProgress(after: try XCTUnwrap(initial.first))
    let early = await http.requests.count
    XCTAssertEqual(early, 2)
    await space.moreBookProgress(after: try XCTUnwrap(initial.last))
    XCTAssertEqual(space.bookHome(in: root).books, initial)
    await space.prepareHome([local])
    let middle = space.bookHome(in: root).books
    XCTAssertEqual(middle.map(\.id), Array(ids.prefix(24)))
    await space.moreBookProgress(after: try XCTUnwrap(middle.last))
    let all = space.bookHome(in: root).books
    XCTAssertEqual(all.map(\.id), ids)
    await space.moreBookProgress(after: try XCTUnwrap(all.last))
    let calls = await http.requests.dropFirst()
    XCTAssertEqual(calls.count, 4)
    XCTAssertTrue(calls.allSatisfy { ($0.url?.absoluteString.count ?? .max) < 2048 })
  }

  func testProgressPagesReachLocalAndServerTailsEvenWhenServerRowsOverlap() async throws {
    let ids = (1...15).map { "book\($0)" }
    for overlap in [11, 12] {
      let extra = overlap == 11 ? ["server"] : []
      var server = books(Array(ids.prefix(overlap)) + extra)
      server["TotalRecordCount"] = 13
      let localTail = books(Array(ids.suffix(3)))
      let serverTail = books(["tail"])
      let http = ScriptedHTTP([
        (200, roots()), (200, books(Array(ids.prefix(12)))), (200, server),
        (200, extra.isEmpty ? serverTail : localTail), (200, extra.isEmpty ? localTail : serverTail),
      ])
      let space = try await opened(http)
      let root = try XCTUnwrap(space.selected)
      seedProgress(ids, in: root, on: space)
      for shelf in [MediaShelf.local, .resume] {
        await space.prepareHome([try XCTUnwrap(space.homeRequests.first { $0.shelf == shelf })])
      }
      let first = space.bookHome(in: root).books
      XCTAssertEqual(first.map(\.id), Array(ids.prefix(12)))
      await space.moreBookProgress(after: try XCTUnwrap(first.last))
      let second = space.bookHome(in: root).books
      XCTAssertEqual(second.map(\.id), ids + (extra.isEmpty ? ["tail"] : extra))
      await space.moreBookProgress(after: try XCTUnwrap(second.last))
      XCTAssertEqual(space.bookHome(in: root).books.map(\.id), ids + extra + ["tail"])
      let calls = await http.requests.count
      XCTAssertEqual(calls, 5)
    }
  }

  func testFailedHomeRefreshKeepsLocalContinuationAheadOfServerBooks() async throws {
    let ids = (1...13).map { "book\($0)" }
    let http = ScriptedHTTP([
      (200, roots()), (200, books(Array(ids.prefix(12)))), (200, books(["server"])),
      (503, [:]), (200, books(["book13"])),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    seedProgress(ids, in: root, on: space)
    func titles() -> [LibraryMedia] { space.bookHome(in: root, visible: [.reader]).books }
    for request in space.bookHome(in: root, visible: [.reader]).requests { await space.prepareHome([request]) }
    let first = titles()
    let last = try XCTUnwrap(first.last)
    XCTAssertEqual(first.map(\.id), Array(ids.prefix(12)))
    let refresh = await hold("UserViews", on: http) { await space.refreshBookHome(in: root, visible: [.reader]) }
    XCTAssertEqual(titles(), first)
    await http.release()
    await refresh.value
    XCTAssertNotNil(space.notice)
    XCTAssertEqual(titles(), first)
    XCTAssertEqual(space.bookProgressSource(after: last), .local)
    await space.moreBookProgress(after: last)
    XCTAssertEqual(titles().map(\.id), ids + ["server"])
    let requests = await http.requests
    XCTAssertEqual(requests.count, 5)
    XCTAssertEqual(query(try XCTUnwrap(requests.last))["Ids"], "book13")
  }

  func testFailedHomeRefreshRearmsServerPagingAfterRetryWithTheSameLastTitle() async throws {
    let ids = (1...12).map { "book\($0)" }
    var first = books(ids)
    first["TotalRecordCount"] = 13
    var tail = books(["tail"])
    tail["TotalRecordCount"] = 13
    tail["StartIndex"] = 12
    let http = ScriptedHTTP([
      (200, roots()), (200, first), (503, [:]), (200, first), (200, tail),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    let request = try XCTUnwrap(space.homeRequests.first { $0.shelf == .resume })
    await space.prepareHome([request])
    let last = try XCTUnwrap(space.bookHome(in: root).books.last)
    XCTAssertEqual(space.bookProgressSource(after: last), .resume)
    await space.refreshBookHome(in: root, visible: [.reader])
    guard case .retryFirst = space.shelves[.resume]?.pageAction else { return XCTFail("Expected shelf retry") }
    XCTAssertNil(space.bookProgressSource(after: last))
    await space.prepareHome([request])
    XCTAssertEqual(space.bookProgressSource(after: last), .resume)
    let paging = await hold("Items", on: http) { await space.moreBookProgress(after: last) }
    XCTAssertEqual(space.shelves[.resume]?.phase, .loadingMore)
    XCTAssertEqual(space.bookProgressSource(after: last), .resume)
    await http.release()
    await paging.value
    XCTAssertTrue(space.progressRequests.isEmpty)
    XCTAssertEqual(space.bookHome(in: root).books.map(\.id), ids + ["tail"])
    let calls = await http.requests.filter { $0.url?.lastPathComponent == "Items" }
    XCTAssertEqual(calls.map { query($0)["StartIndex"] }, ["0", "0", "12"])
  }

  func testHomeRefreshRevocationDiscardsInflightLocalContinuation() async throws {
    let ids = (1...13).map { "book\($0)" }
    let http = ScriptedHTTP([
      (200, roots()), (200, books(Array(ids.prefix(12)))), (200, books(["book13"])), (403, [:]),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    seedProgress(ids, in: root, on: space)
    let local = try XCTUnwrap(space.homeRequests.first { $0.shelf == .local })
    await space.prepareHome([local])
    let last = try XCTUnwrap(space.bookHome(in: root).books.last)
    let paging = await hold("Items", on: http) { await space.moreBookProgress(after: last) }
    await space.refreshBookHome(in: root, visible: [.reader])
    await http.release()
    await paging.value
    XCTAssertNil(space.selected)
    XCTAssertNil(space.bookProgressSource(after: last))
    XCTAssertTrue(space.progressRequests.isEmpty)
    XCTAssertTrue(space.bookHome(in: root).isEmpty)
    XCTAssertTrue(space.shelves.values.allSatisfy { $0.items.isEmpty && !$0.hasPage })
  }

  func testRetryKeepsTheAudioDemandAndPausesBeforeScanningEveryBook() async throws {
    let ids = (0...36).map { "row\($0)" }
    func kind(_ id: String) -> LibraryMedia.Kind {
      id == ids.first || id == ids.last ? .audioBook : .book
    }
    func page(_ range: Range<Int>) -> [String: Any] {
      ["Items": ids[range].map { ["Id": $0, "Name": $0, "Type": kind($0).rawValue] },
        "TotalRecordCount": range.count]
    }
    let http = ScriptedHTTP([
      (200, roots()), (200, page(0..<12)), (503, [:]), (200, page(12..<24)),
      (200, page(24..<36)), (200, page(36..<37)),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    for id in ids.reversed() {
      let item = LibraryMedia(id: id, title: id, kind: kind(id), libraryID: root.id)
      space.setLocalPosition(1, for: item, pageCount: item.kind == .book ? 3 : nil)
    }
    let local = try XCTUnwrap(space.homeRequests.first { $0.shelf == .local })
    await space.prepareHome([local])
    let first = try XCTUnwrap(space.bookHome(in: root).audiobooks.first)
    await space.moreBookProgress(after: first)
    guard case .retryMore = space.shelves[.local]?.pageAction else { return XCTFail("Missing retry") }
    await space.prepareHome([local])
    let calls = await http.requests.count
    XCTAssertEqual(calls, 5)
    XCTAssertEqual(space.bookHome(in: root).books.count, 35)
    XCTAssertEqual(space.progressRequests[.local]?.kind, .audioBook)
    await space.prepareHome([local])
    XCTAssertEqual(space.bookHome(in: root).audiobooks.map(\.id), ["row0", "row36"])
    XCTAssertTrue(space.progressRequests.isEmpty)
  }

  func testProgressSkipsClearedAndFinishedPagesBeforeAndAfterFirstVisibleRecording() async throws {
    func audio(_ id: String) -> LibraryMedia {
      LibraryMedia(id: id, title: id, kind: .audioBook, resume: 10, libraryID: library.id)
    }
    func recordings(_ ids: [String], played: Bool = false) -> [String: Any] {
      let rows: [[String: Any]] = ids.map {
        ["Id": $0, "Name": $0, "Type": "AudioBook", "UserData": ["Played": played]]
      }
      return ["Items": rows, "TotalRecordCount": played ? rows.count : 26]
    }
    let cleared = (1...12).map { "cleared\($0)" }
    let finished = (1...12).map { "finished\($0)" }
    let http = ScriptedHTTP([
      (200, roots()), (200, recordings(finished, played: true)),
      (200, recordings(cleared)), (200, recordings(["first"])),
      (200, recordings(finished)), (200, recordings(["last"])),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    for id in cleared { space.setLocalPosition(0, for: audio(id)) }
    await space.loadFinished()
    XCTAssertEqual(Set(space.bookLists.finished), Set(finished))
    let resume = try XCTUnwrap(space.homeRequests.first { $0.shelf == .resume })
    await space.prepareHome([resume])
    let first = space.bookHome(in: root).audiobooks
    XCTAssertEqual(first.map(\.id), ["first"])
    let initial = await http.requests
    XCTAssertEqual(initial.count, 4)
    let sync = try XCTUnwrap(initial.dropFirst().first)
    XCTAssertEqual(query(sync)["IsPlayed"], "true")
    await space.moreBookProgress(after: try XCTUnwrap(first.last))
    XCTAssertEqual(space.bookHome(in: root).audiobooks.map(\.id), ["first", "last"])
    let pages = await http.requests.dropFirst(2)
    XCTAssertEqual(pages.map { query($0)["StartIndex"] }, ["0", "12", "13", "25"])
    XCTAssertNil(space.shelves[.resume]?.nextOffset)
  }

  private func hold(
    _ request: MediaSpace.HomeRequest, in space: MediaSpace, on http: ScriptedHTTP
  ) async -> Task<Void, Never> {
    await hold("Items", on: http) { await space.prepareHome([request]) }
  }

  func testChangedHeroUsesKnownTitleThenWaitsForUnseenTitleInsteadOfOfferingWrongBook() async throws {
    let http = ScriptedHTTP([
      (200, roots()), (200, books(["first", "second"])), (503, [:]), (200, books(["second", "third"])),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    let newest = try XCTUnwrap(space.homeRequests.first { $0.shelf == .newest })
    await space.prepareHome([newest])
    let item = try XCTUnwrap(space.shelfItems(.newest).last)
    space.setLocalPosition(1, for: item)
    let local = try XCTUnwrap(space.homeRequests.first { $0.shelf == .local })
    let delayed = await hold(local, in: space, on: http)
    XCTAssertEqual(space.bookHome(in: root).books.first?.id, "second")
    await http.release()
    await delayed.value
    XCTAssertEqual(space.bookHome(in: root).books.first?.id, "second")

    space.setLocalPosition(7, for: LibraryMedia(id: "third", title: "Third", kind: .book, libraryID: root.id))
    let updated = try XCTUnwrap(space.homeRequests.first { $0.shelf == .local })
    let waiting = await hold(updated, in: space, on: http)
    XCTAssertTrue(space.bookHome(in: root).loading.contains(.reader))
    XCTAssertTrue(space.bookHome(in: root).books.isEmpty)
    await space.prepareHome([local])
    await http.release()
    await waiting.value
    XCTAssertEqual(space.bookHome(in: root).books.first?.id, "third")
  }

  func testFavoriteRemainsOnCachedRefreshFailureUntilRevoked() async throws {
    let http = ScriptedHTTP([
      (200, roots()), (200, books(["a"])), (200, books(["a"])), (200, ["IsFavorite": true]),
      (200, roots()), (503, [:]), (403, [:]),
    ])
    let space = try await opened(http)
    let root = try XCTUnwrap(space.selected)
    let initial = try XCTUnwrap(space.homeRequests.first { $0.shelf == .newest })
    await space.prepareHome([initial])
    let book = try XCTUnwrap(space.bookHome(in: root).books.first)
    await space.toggle(.favorite, on: book)
    await space.open(refresh: true)
    let refresh = try XCTUnwrap(space.homeRequests.first { $0.shelf == .newest })
    XCTAssertNotEqual(initial.refresh, refresh.refresh)
    XCTAssertEqual(space.bookHome(in: root).books.first?.favorite, true)
    let waiting = await hold(refresh, in: space, on: http)
    await space.prepareHome([initial])
    XCTAssertEqual(space.bookHome(in: root).books.first?.favorite, true)
    await http.release()
    await waiting.value
    XCTAssertEqual(space.bookHome(in: root).books.first?.favorite, true)
    await space.prepareHome([refresh])
    XCTAssertNil(space.selected)
    XCTAssertTrue(space.bookHome(in: root).isEmpty)
    XCTAssertTrue(space.shelves.values.allSatisfy { $0.items.isEmpty && !$0.hasPage })
  }

  func testCancelledLibraryCannotPublishOverCurrentHome() async throws {
    let http = ScriptedHTTP([
      (200, roots(["first", "second"])), (200, books(["old"])), (200, books(["new"])),
    ])
    let space = try await opened(http)
    let first = try XCTUnwrap(space.selected)
    let second = try XCTUnwrap(space.libraries.first { $0 != first })
    let stale = try XCTUnwrap(space.homeRequests.first { $0.shelf == .newest })
    let delayed = await hold(stale, in: space, on: http)
    delayed.cancel()
    space.select(second)
    let fresh = try XCTUnwrap(space.homeRequests.first { $0.shelf == .newest })
    await space.prepareHome([fresh])
    await http.release()
    await delayed.value
    XCTAssertTrue(space.bookHome(in: first).isEmpty)
    XCTAssertEqual(space.bookHome(in: second).books.first?.id, "new")
  }
}

extension BookHomeTests {
  private struct Credits: MediaPageReading {
    let items: [LibraryMedia]
    var total: Int?

    func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
      guard query.projection == .credits, offset < items.count else { throw ClientError.invalidResponse }
      let end = offset + 1
      return MediaPage(items: [items[offset]], next: end < items.count ? end : nil, total: total ?? items.count)
    }
  }

  private func volume(_ id: String, _ number: Int, kind: LibraryMedia.Kind = .book) -> LibraryMedia {
    LibraryMedia(id: id, title: id, kind: kind, format: kind == .book ? "epub" : "m4b",
      authors: ["A. Rowan"], libraryID: library.id, series: "Estuary", volume: number)
  }

  func testSeriesFollowsSelectionUsesKnownBooksAndLinksToTheCompleteDirectory() async throws {
    let current = volume("one", 1)
    let next = volume("two", 2)
    let later = volume("three", 3)
    let other = LibraryMedia(id: "other", title: "Other", kind: .book)
    let index = try await BookDirectory.load(library, from: Credits(items: [later, current, next]))
    let rows: [MediaShelf: [LibraryMedia]] = [.local: [other, current], .newest: [later, current, next]]
    let page = BookHome(library: library, rows: rows, lists: .init(), directory: index, selectedBook: current.id)
    let series = try XCTUnwrap(page.shelves.first { $0.id == .series })
    XCTAssertEqual(series.items, [current, next])
    XCTAssertEqual(series.title, "Estuary")
    let credit = try XCTUnwrap(series.query.credit)
    XCTAssertEqual(credit, BookCredit(role: .series, name: "Estuary"))
    XCTAssertEqual(index.ids(for: credit), [current.id, next.id, later.id])
    XCTAssertEqual(series.query.library, library)
    XCTAssertEqual(page.shelves.first { $0.id == .newest }?.items, [later])
    let changed = BookHome(library: library, rows: rows, lists: .init(), directory: index, selectedBook: other.id)
    XCTAssertFalse(changed.shelves.contains { $0.id == .series })
    let missing = BookHome(library: library, rows: [.local: [current]], lists: .init(), directory: index)
    XCTAssertFalse(missing.shelves.contains { $0.id == .series })
    let final = BookHome(library: library, rows: [.local: [later], .newest: [next]], lists: .init(), directory: index)
    XCTAssertFalse(final.shelves.contains { $0.id == .series })
  }

  func testIncompleteDuplicateGappedOrOutOfScopeVolumeNumbersNeverSuggestASuccessor() async throws {
    let one = volume("one", 1)
    let two = volume("two", 2)
    var unknown = volume("unlisted", 3)
    unknown.volume = nil
    var denied = two
    denied.canDownload = false
    let cases = [
      Credits(items: [one, denied]),
      Credits(items: [one, volume("two", 2, kind: .audioBook)]),
      Credits(items: [one, two], total: 3),
      Credits(items: [one, two, unknown]),
      Credits(items: [one, two, unknown, volume("largest", .max)]),
      Credits(items: [one, two, one]),
      Credits(items: [one, two, volume("duplicate", 1)]),
      Credits(items: [one, two, volume("duplicate", 2)]),
      Credits(items: [one, volume("two", 3)]),
      Credits(items: [one, volume("three", 3)]),
      Credits(items: [one, two, volume("audio", 2, kind: .audioBook)]),
    ]
    let rows: [MediaShelf: [LibraryMedia]] = [.local: [one], .newest: [two]]
    for input in cases {
      let directory = try await BookDirectory.load(library, from: input)
      let page = BookHome(library: library, rows: rows, lists: .init(), directory: directory)
      XCTAssertFalse(page.shelves.contains { $0.id == .series })
    }
    let extreme = volume("large", .max)
    let directory = try await BookDirectory.load(library, from: Credits(items: [one, two, extreme]))
    let series = BookCredit(role: .series, name: "Estuary")
    XCTAssertNil(directory.nextID(after: extreme, in: series))
    let other = MediaLibrary(id: "other", title: "Other", section: .books)
    let wrong = BookHome(library: other, rows: rows, lists: .init(), directory: directory)
    XCTAssertFalse(wrong.shelves.contains { $0.id == .series })
  }

  func testUnstartedReadableBooksOnlyAndNeverAnAudioTrackOrFinishedVolume() async throws {
    let one = volume("one", 1)
    let two = volume("two", 2)
    let directory = try await BookDirectory.load(library, from: Credits(items: [one, two]))
    func hasPair(_ next: LibraryMedia, lists: BookLists = .init(), started: [String] = []) -> Bool {
      let rows: [MediaShelf: [LibraryMedia]] = [.local: [one], .newest: [next]]
      let page = BookHome(library: library, rows: rows, lists: lists, directory: directory, started: started)
      return page.shelves.contains { $0.id == .series }
    }
    XCTAssertTrue(hasPair(two))
    XCTAssertFalse(hasPair(volume("two", 2, kind: .audioBook)))
    XCTAssertFalse(hasPair(two, started: [two.id]))
    var finished = BookLists()
    finished.toggle(two.id, in: .finished)
    XCTAssertFalse(hasPair(two, lists: finished))
    let exclusions: [(inout LibraryMedia) -> Void] = [
      { $0.played = true }, { $0.resume = 4 }, { $0.canDownload = false }, { $0.libraryID = "other" },
      { $0.volume = nil }, { $0.series = nil }, { $0.format = nil }, { $0.format = "mobi" },
      { $0.authors = [] }, { $0.authors = ["Unrelated"] },
    ]
    for exclude in exclusions {
      var candidate = two
      exclude(&candidate)
      XCTAssertFalse(hasPair(candidate))
    }
  }

  func testDiscoveryNeverFabricatesProgressAndDoesNotRepeatRecentBooks() {
    for count in 2...12 {
      let books = (1...count).map { volume("title-\($0)", $0) }
      let page = BookHome(library: library, rows: [.newest: books], lists: .init())
      XCTAssertTrue(page.books.isEmpty)
      XCTAssertTrue(page.audiobooks.isEmpty)
      XCTAssertEqual(page.shelves.map(\.id), count >= 6 ? [.explore, .newest] : [.explore])
      XCTAssertEqual(page.shelves.flatMap(\.items).count, count)
      XCTAssertEqual(Set(page.shelves.flatMap(\.items)), Set(books))
      XCTAssertEqual(page.shelves.first?.query.kind, .book)
    }
  }
}
