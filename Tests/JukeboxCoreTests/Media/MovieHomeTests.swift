import XCTest

@testable import JukeboxCore

@MainActor final class MovieHomeTests: XCTestCase {
  private let library = MediaLibrary(id: "films", title: "Movies", section: .movies)
  private var movieRoots: [String: Any] {
    ["Items": [["Name": "Movies", "Type": "UserView", "CollectionType": "movies", "Id": library.id]]]
  }

  private func client(_ http: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"), userID: "viewer", username: "Sample"),
      token: "test", deviceID: "fixture", transport: http)
  }

  private func film(_ id: String, minutes: Double? = nil, genre: String = "Drama") -> LibraryMedia {
    LibraryMedia(id: id, title: id, kind: .movie, duration: minutes.map { $0 * 60 },
      libraryID: library.id, genres: [genre])
  }

  func testHomePullWaitsForVisibleMoviesAndSharesTheShelfRead() async throws {
    let http = ScriptedHTTP([
      (200, movieRoots), (200, ["Items": [["Id": "first", "Type": "Movie"]]]),
      (200, movieRoots), (200, ["Items": [["Id": "second", "Type": "Movie"]]]),
      (503, [:]), (403, [:]),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    await space.prepareHome(space.movieRequests(visible: [.newest]))
    var finished = false
    let gesture = await hold("Items", on: http) {
      await space.refreshHome(in: root, visible: .movies([.newest]))
      finished = true
    }
    XCTAssertFalse(finished)
    XCTAssertEqual(space.shelfItems(.newest).map(\.id), ["first"])
    let view = Task { await space.prepareHome(space.movieRequests(visible: [.newest])) }
    await http.release()
    await gesture.value
    await view.value
    XCTAssertTrue(finished)
    XCTAssertEqual(space.shelfItems(.newest).map(\.id), ["second"])
    await space.refreshHome(in: root, visible: .movies([.newest]))
    XCTAssertEqual(space.shelfItems(.newest).map(\.id), ["second"])
    await space.refreshHome(in: root, visible: .movies([.newest]))
    XCTAssertNil(space.selected)
    XCTAssertTrue(space.shelfItems(.newest).isEmpty)
    let calls = await http.requests.map { $0.url?.lastPathComponent }
    XCTAssertEqual(calls, ["UserViews", "Items", "UserViews", "Items", "UserViews", "UserViews"])
  }

  func testLibraryAndSearchPullWaitForResultsAndIgnoreAChangedTerm() async throws {
    for tab in [MediaTab.library, .search] {
      let http = ScriptedHTTP([
        (200, movieRoots), (200, ["Items": [["Id": "first", "Type": "Movie"]]]),
        (200, movieRoots), (200, ["Items": [["Id": "next", "Type": "Movie"]]]),
        (200, movieRoots),
      ])
      let space = MediaSpace(section: .movies, service: try client(http))
      await space.open()
      if tab == .search { space.searchText = "Dawn" }
      let query = try XCTUnwrap(space.request(for: tab))
      let browser = tab == .search ? space.search : space.library
      await browser.prepare(query)
      var finished = false
      let pull = await hold("Items", on: http) {
        await space.refreshResults(on: tab, for: query, reading: [.catalog])
        finished = true
      }
      XCTAssertFalse(finished)
      XCTAssertEqual(browser.items.map(\.id), ["first"])
      await http.release()
      await pull.value
      XCTAssertTrue(finished)
      XCTAssertEqual(browser.items.map(\.id), ["next"])
      if tab == .search {
        let stale = await hold("UserViews", on: http) {
          await space.refreshResults(on: tab, for: query, reading: [.catalog])
        }
        space.searchText = "Evening"
        await http.release()
        await stale.value
      }
      let calls = await http.requests.filter { $0.url?.lastPathComponent == "Items" }
      XCTAssertEqual(calls.count, 2)
    }
  }

  func testLoadingReservesOneMovieLayoutInSavedOrder() {
    typealias Shelf = MovieHome.Shelf
    XCTAssertEqual(Shelf.reserved(Shelf.allCases), [.watching, .links, .favorites, .unwatched, .newest])
    XCTAssertEqual(Shelf.reserved([.links, .genres, .watching, .newest, .shortFilms]),
      [.links, .genres, .newest, .shortFilms])
    XCTAssertEqual(Shelf.reserved([.newest, .links]), [.newest, .links])
    XCTAssertTrue(Shelf.reserved([]).isEmpty)
  }

  func testNewUserScenesAndShortFilmsUseRealMetadataWithoutHistory() {
    let items = [film("short", minutes: 89), film("boundary", minutes: 90),
      film("unknown", genre: "Adventure"), film("invalid", minutes: -1, genre: " ")]
    let page = MovieHome(rows: [.newest: items, .unwatched: items], hasPlaces: false, day: 0, budget: .any)
    XCTAssertTrue(page.fresh)
    XCTAssertEqual(page.shelves, [.genres, .links, .shortFilms, .newest])
    XCTAssertEqual(page.genres.map(\.id), ["Drama", "Adventure"])
    XCTAssertEqual(page.movies[.shortFilms]?.map(\.id), ["short"])
    XCTAssertEqual(page.movies[.newest]?.map(\.id), ["boundary", "unknown", "invalid"])
    let bare = MovieHome(rows: [.newest: [film("x", genre: "")]], hasPlaces: false, day: 1, budget: .any)
    XCTAssertEqual(bare.shelves, [.links, .newest])
    XCTAssertEqual(MovieHome(rows: [:], hasPlaces: false, day: 1, budget: .any).shelves, [.links])
  }

  func testEveryLayoutRequestsOnlyVisibleMovieSourcesInStableOrder() async throws {
    let http = ScriptedHTTP([(200, movieRoots)])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let shelves = MovieHome.Shelf.allCases
    for hasPlaces in [false, true] {
      if hasPlaces { space.setLocalPosition(20, for: film("progress")) }
      for mask in 0..<(1 << shelves.count) {
        let visible = shelves.indices.filter { mask & (1 << $0) != 0 }.map { shelves[$0] }
        let discover = !hasPlaces && (visible.contains(.genres) || visible.contains(.shortFilms))
        var expected: [MediaShelf] = []
        if visible.contains(.watching) { expected += hasPlaces ? [.local, .resume] : [.resume] }
        if discover || visible.contains(.newest) { expected.append(.newest) }
        if visible.contains(.favorites) { expected.append(.favorites) }
        if discover || visible.contains(.unwatched) { expected.append(.unwatched) }
        let requests = space.movieRequests(visible: visible)
        XCTAssertEqual(requests.map(\.shelf), expected, "\(visible)")
        XCTAssertEqual(space.movieRequests(visible: visible.reversed()), requests)
      }
    }
  }

  func testRestoringPositionsDuringColdLoadAddsOnlyTheLocalRequest() async throws {
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, movieRoots)] + Array(repeating: (200, empty), count: 5))
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let visible = MovieHome.Shelf.allCases
    let initial = space.movieRequests(visible: visible)
    XCTAssertEqual(initial.map(\.shelf), [.resume, .newest, .favorites, .unwatched])
    let held = await hold("Items", on: http) { await space.prepareHome(initial) }
    space.setLocalPosition(20, for: film("progress"))
    let restored = space.movieRequests(visible: visible)
    XCTAssertEqual(restored.filter { $0.shelf != .local }, initial)
    if let local = restored.first(where: { $0.shelf == .local }) { await space.prepareShelf(local) }
    let stillWaiting = await http.waiting
    XCTAssertTrue(stillWaiting)
    await http.release()
    await held.value
    let items = await http.requests.filter { $0.url?.lastPathComponent == "Items" }
    XCTAssertEqual(items.count, 5)
    XCTAssertEqual(items.compactMap { query($0)["Ids"] }, ["progress"])
    XCTAssertNotNil(space.movieHome(budget: .any))
  }

  func testMissingSavedMovieKeepsServerResumeAndFallsBackOnlyWhenBothPagesAreEmpty() async throws {
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let server: [String: Any] = ["Items": [["Id": "remote", "Type": "Movie",
      "UserData": ["PlaybackPositionTicks": 140_000_000]]], "TotalRecordCount": 1]
    let short: [String: Any] = ["Items": [["Id": "short", "Type": "Movie",
      "RunTimeTicks": 600_000_000]], "TotalRecordCount": 1]
    let visible: [MovieHome.Shelf] = [.watching, .shortFilms]
    for available in [true, false] {
      let http = ScriptedHTTP([(200, movieRoots), (200, empty), (200, available ? server : empty),
        (200, short), (200, empty)])
      let space = MediaSpace(section: .movies, service: try client(http))
      await space.open()
      space.setLocalPosition(20, for: film("missing"))
      let initial = space.movieRequests(visible: visible)
      XCTAssertEqual(initial.map(\.shelf), [.local, .resume])
      for request in initial { await space.prepareShelf(request) }
      let fallback = space.movieRequests(visible: visible).filter { !initial.contains($0) }
      XCTAssertEqual(fallback.map(\.shelf), available ? [] : [.newest, .unwatched])
      for request in fallback { await space.prepareShelf(request) }
      let page = try XCTUnwrap(space.movieHome(budget: .any, visible: visible))
      XCTAssertEqual(page.shelves, available ? [.watching] : [.shortFilms])
      XCTAssertEqual(page.movies[available ? .watching : .shortFilms]?.first?.id, available ? "remote" : "short")
      let requests = await http.requests
      XCTAssertEqual(requests.count, available ? 3 : 5)
    }
  }

  func testHiddenRowsNeverClaimTheVisibleMovies() {
    let films = [film("short", minutes: 30), film("long", minutes: 120)]
    let rows: [MediaShelf: [LibraryMedia]] = [.newest: films, .unwatched: films]
    let first = MovieHome(rows: rows, hasPlaces: false, day: 0, budget: .any, visible: [.newest, .genres])
    XCTAssertEqual(first.shelves, [.newest, .genres])
    XCTAssertEqual(first.movies[.newest], films)
    let solo = MovieHome(rows: rows, hasPlaces: false, day: 0, budget: .any, visible: [.unwatched])
    XCTAssertEqual(solo.shelves, [.unwatched])
    XCTAssertEqual(solo.movies[.unwatched], films)
    let known = MovieHome(
      rows: [.local: films, .resume: films, .favorites: films, .unwatched: films, .newest: films],
      hasPlaces: true, day: 0, budget: .any, visible: [.newest, .links])
    XCTAssertEqual(known.shelves, [.newest, .links])
    XCTAssertEqual(known.movies[.newest], films)
  }

  func testConfirmedMovieMarksUpdateWarmPicksBeforeShelfRefreshAndUndoWithoutExtraReads() async throws {
    let short: [String: Any] = ["Id": "short", "Type": "Movie", "RunTimeTicks": 600_000_000]
    let page: [String: Any] = ["Items": [short], "TotalRecordCount": 1]
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let visible: [MovieHome.Shelf] = [.links, .shortFilms, .unwatched, .newest]
    for mark in [MediaMark.played, .favorite] {
      let field = mark == .played ? "Played" : "IsFavorite"
      let http = ScriptedHTTP([
        (200, movieRoots), (200, mark == .played ? page : empty), (200, page),
        (200, page), (200, [field: true]), (200, page), (200, [field: false]),
      ])
      let space = MediaSpace(section: .movies, service: try client(http))
      await space.open()
      for request in space.movieRequests(visible: visible) { await space.prepareHome([request]) }
      func home() -> MovieHome? { space.movieHome(budget: .any, visible: visible) }
      let item = try XCTUnwrap(home()?.movies[.shortFilms]?.first)
      await space.toggle(mark, on: item)
      let changed = try XCTUnwrap(home())
      XCTAssertFalse(changed.fresh)
      XCTAssertFalse(changed.shelves.contains(.shortFilms))
      if mark == .played {
        XCTAssertFalse(changed.shelves.contains(.unwatched))
        XCTAssertEqual(changed.movies[.newest]?.first?.played, true)
      } else {
        XCTAssertEqual(changed.movies[.unwatched]?.first?.favorite, true)
      }
      await space.toggle(mark, on: item)
      XCTAssertEqual(home()?.movies[.shortFilms], [item])
      let requests = await http.requests
      XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "GET", "GET", "POST", "GET", "DELETE"])
    }
  }

  func testMovieEmptyRequiresAVisibleSuccessfulUnfilteredZeroCount() async throws {
    let zero: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, movieRoots), (200, ["Items": []]), (200, zero), (200, zero), (500, [:])])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    await space.prepareHome(space.movieRequests(visible: [.links]))
    XCTAssertEqual(space.movieHome(budget: .any, visible: [.links])?.shelves, [.links])
    let first = await http.requests.count
    XCTAssertEqual(first, 1)
    let newest = space.movieRequests(visible: [.newest])
    XCTAssertNil(space.movieHome(budget: .any, visible: [.newest]))
    await space.prepareHome(newest)
    let unknown = try XCTUnwrap(space.movieHome(budget: .any, visible: [.newest]))
    XCTAssertFalse(unknown.libraryEmpty)
    XCTAssertTrue(unknown.shelves.isEmpty)
    let feed = try XCTUnwrap(space.shelves[.newest])
    await feed.reload(try XCTUnwrap(newest.first?.query))
    XCTAssertTrue(try XCTUnwrap(space.movieHome(budget: .any, visible: [.newest])).libraryEmpty)
    XCTAssertFalse(try XCTUnwrap(space.movieHome(budget: .any, visible: [.links])).libraryEmpty)
    await space.prepareHome(space.movieRequests(visible: [.favorites]))
    XCTAssertFalse(try XCTUnwrap(space.movieHome(budget: .any, visible: [.favorites])).libraryEmpty)
    await feed.reload(try XCTUnwrap(newest.first?.query))
    guard case .failed = feed.phase else { return XCTFail("Expected a failed refresh") }
    XCTAssertFalse(try XCTUnwrap(space.movieHome(budget: .any, visible: [.newest])).libraryEmpty)
    await space.prepareHome(space.movieRequests(visible: [.favorites]))
    let requests = await http.requests
    XCTAssertEqual(requests.count, 5)
    XCTAssertEqual(query(requests[3])["IsFavorite"], "true")
    XCTAssertEqual(requests.filter { query($0)["Filters"] != nil }.count, 0)
  }

  func testDailyRotationAndRuntimeFilteringNeverChangeContinueOrNewest() throws {
    let progress = film("progress", minutes: 102)
    let favorite = film("favorite")
    let newest = [film("new"), film("newer")]
    let unseen = [film("unknown"), film("short", minutes: 29), film("edge", minutes: 30),
      film("long", minutes: 30.01), film("invalid", minutes: 0)]
    let rows: [MediaShelf: [LibraryMedia]] = [
      .local: [progress], .resume: [progress], .favorites: [favorite],
      .unwatched: [favorite, progress] + unseen, .newest: [progress, favorite] + unseen + newest,
    ]
    var starts = Set<String>()
    for day in 0..<unseen.count {
      let page = MovieHome(rows: rows, hasPlaces: true, day: day, budget: .any)
      XCTAssertEqual(page.shelves, [.watching, .links, .favorites, .unwatched, .newest])
      starts.insert(try XCTUnwrap(page.movies[.unwatched]?.first?.id))
      for budget in MovieHome.Budget.allCases {
        let filtered = MovieHome(rows: rows, hasPlaces: true, day: day, budget: budget)
        XCTAssertEqual(filtered.movies[.watching], [progress])
        XCTAssertEqual(filtered.movies[.newest], newest)
        XCTAssertEqual(filtered.movies[.favorites], [favorite])
        if budget == .halfHour {
          XCTAssertEqual(Set(filtered.movies[.unwatched]?.map(\.id) ?? []), ["short", "edge"])
        }
      }
    }
    XCTAssertEqual(starts, Set(unseen.map(\.id)))
  }

  func testContinueImagesPreferOnlyTheFirstBackdropThenThumbAndKeepPosterIndependent() async throws {
    let row: [String: Any] = [
      "Id": "film", "Type": "Movie", "BackdropImageTags": ["tag", "skip"],
      "ImageTags": ["Primary": "tag", "Thumb": "tag"],
    ]
    let http = ScriptedHTTP([(200, ["Items": [row]]), (200, [:]), (200, [:]), (200, [:])])
    let service = try client(http)
    let result = try await service.mediaPage(MediaQuery(library: library, playback: .resume), offset: 0)
    let item = try XCTUnwrap(result.items.first)
    let stills = try XCTUnwrap(item.movieStills)
    XCTAssertEqual(stills.map(\.source), [.backdrop, .thumb])
    XCTAssertEqual(stills.map(\.tag), ["tag", "tag"])
    XCTAssertEqual(item.imageTag, "tag")
    let keys = stills.map { item.thumbnailKey(still: $0) } + [item.thumbnailKey]
    XCTAssertEqual(Set(keys).count, 3)
    XCTAssertTrue(keys.allSatisfy { $0.library == library.id && $0.section == .movies })
    for still in stills { _ = try await service.mediaImage(item, still: still) }
    _ = try await service.mediaImage(item, fullSize: false)
    let requests = await http.requests
    XCTAssertEqual(requests.map { $0.url?.path }, [
      "/base/Items", "/base/Items/film/Images/Backdrop/0", "/base/Items/film/Images/Thumb",
      "/base/Items/film/Images/Primary",
    ])
    XCTAssertEqual(query(requests[0])["EnableImageTypes"], "Primary,Backdrop,Thumb")
    XCTAssertEqual(query(requests[0])["ImageTypeLimit"], "1")
    XCTAssertEqual(requests.dropFirst().map { query($0)["MaxWidth"] }, ["960", "960", "480"])
    XCTAssertNil(MovieStill.candidates(backdrop: nil, thumb: "   "))
    XCTAssertEqual(MovieStill.candidates(backdrop: "", thumb: "tag")?.map(\.source), [.thumb])
  }

  func testFiveColdReadsNoWarmFilterOrRotationReadsAndOneAddedLocalPage() async throws {
    let views = Data(#"{"Items":[{"Name":"Movies","Type":"UserView","CollectionType":"movies","Id":"films"}]}"#.utf8)
    let empty = Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8)
    let page = Data(#"{"Items":[{"Id":"film","Type":"Movie","RunTimeTicks":600000000}],"TotalRecordCount":1}"#.utf8)
    let http = ScriptedHTTP { request in
      if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: views, status: 200) }
      let fields = query(request)
      let data = fields["Filters"] != nil || fields["IsFavorite"] != nil ? empty : page
      return HTTPReply(data: data, status: 200)
    }
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    XCTAssertNil(space.movieHome(budget: .any))
    await space.prepareHome(space.homeRequests)
    XCTAssertTrue(try XCTUnwrap(space.movieHome(budget: .any)).fresh)
    let cold = await http.requests
    XCTAssertEqual(cold.count, 5)
    XCTAssertEqual(cold.filter { query($0)["EnableImageTypes"] == "Primary,Backdrop,Thumb" }.count, 1)
    for budget in MovieHome.Budget.allCases {
      let date = Date(timeIntervalSince1970: Double(budget.rawValue) * 86_400)
      _ = space.movieHome(budget: budget, now: date)
      await space.prepareHome(space.homeRequests)
    }
    let warmed = await http.requests.count
    XCTAssertEqual(warmed, 5)
    space.setLocalPosition(20, for: film("film", minutes: 1))
    XCTAssertEqual(space.movieHome(budget: .any)?.movies[.watching]?.map(\.id), ["film"])
    await space.prepareHome(space.homeRequests)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 6)
    let local = try XCTUnwrap(requests.last)
    XCTAssertEqual(query(local)["Ids"], "film")
    XCTAssertEqual(query(local)["EnableImageTypes"], "Primary,Backdrop,Thumb")
    XCTAssertEqual(space.movieHome(budget: .any)?.movies[.watching]?.map(\.id), ["film"])
    space.setLocalPosition(0, for: film("film", minutes: 1))
    XCTAssertTrue(space.movieHome(budget: .any)?.movies[.watching]?.isEmpty == true)
  }

  func testFailedRefreshKeepsLastMovieAndRevocationDropsIt() async throws {
    let roots = Data(#"{"Items":[{"Name":"Movies","Type":"UserView","CollectionType":"movies","Id":"films"}]}"#.utf8)
    let film = Data(#"{"Items":[{"Id":"ab","Type":"Movie","UserData":{"PlaybackPositionTicks":140000000}}]}"#.utf8)
    let http = ScriptedHTTP { request in
      let data = request.url?.lastPathComponent == "UserViews" ? roots : film
      return HTTPReply(data: data, status: 200)
    }
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    await space.prepareHome(space.homeRequests)
    let failed = try XCTUnwrap(space.shelves[.resume])
    let request = try XCTUnwrap(space.homeQuery(.resume))
    let held = await hold("Items", on: http) { await failed.reload(request) }
    XCTAssertEqual(space.movieHome(budget: .any)?.movies[.watching]?.map(\.id), ["ab"])
    await http.release(error: ClientError.unavailable)
    await held.value
    XCTAssertEqual(space.movieHome(budget: .any)?.movies[.watching]?.map(\.id), ["ab"])
    await http.replaceRoots(HTTPReply(data: Data(#"{"Items":[]}"#.utf8), status: 200))
    await space.open(refresh: true)
    XCTAssertNil(space.selected)
    XCTAssertNil(space.movieHome(budget: .any)?.movies[.watching])
  }
}
