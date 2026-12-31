import XCTest

@testable import JukeboxCore

@MainActor final class MovieHomeTests: XCTestCase {
  private let library = MediaLibrary(id: "films", title: "Movies", section: .movies)

  private func client(_ http: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"), userID: "viewer", username: "Sample"),
      token: "test", deviceID: "fixture", transport: http)
  }

  private func film(_ id: String, minutes: Double? = nil, genre: String = "Drama") -> LibraryMedia {
    LibraryMedia(id: id, title: id, kind: .movie, duration: minutes.map { $0 * 60 },
      libraryID: library.id, genres: [genre])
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
    await space.prepareMovies(space.movieRequests)
    XCTAssertTrue(try XCTUnwrap(space.movieHome(budget: .any)).fresh)
    let cold = await http.requests
    XCTAssertEqual(cold.count, 5)
    XCTAssertEqual(cold.filter { query($0)["EnableImageTypes"] == "Primary,Backdrop,Thumb" }.count, 1)
    for budget in MovieHome.Budget.allCases {
      let date = Date(timeIntervalSince1970: Double(budget.rawValue) * 86_400)
      _ = space.movieHome(budget: budget, now: date)
      await space.prepareMovies(space.movieRequests)
    }
    let warmed = await http.requests.count
    XCTAssertEqual(warmed, 5)
    space.setLocalPosition(20, for: film("film", minutes: 1))
    XCTAssertEqual(space.movieHome(budget: .any)?.movies[.watching]?.map(\.id), ["film"])
    await space.prepareMovies(space.movieRequests)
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
    await space.prepareMovies(space.movieRequests)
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
