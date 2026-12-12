import XCTest

@testable import JukeboxCore

@MainActor final class MediaCatalogTests: XCTestCase {
  private let views: [String: Any] = [
    "Items": [
      ["Type": "CollectionFolder", "Name": "Films", "CollectionType": "movies", "Id": "films"],
      ["Type": "UserView", "Name": "Photos", "CollectionType": "homevideos", "Id": "pics"],
      ["Type": "CollectionFolder", "Name": "Sounds", "CollectionType": "music", "Id": "songs"],
      ["Type": "UserView", "Name": "Books", "CollectionType": "books", "Id": "shelf"],
    ]
  ]

  private func client(_ transport: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://fixture.test/base"),
        userID: "listener", username: "Invented"),
      token: "ephemeral-secret", deviceID: "fixture", transport: transport)
  }

  private func page(_ ids: [String], start: Int = 0, total: Int? = nil) -> [String: Any] {
    [
      "Items": ids.map { ["Id": $0, "Name": $0, "Type": "Movie"] },
      "StartIndex": start, "TotalRecordCount": total ?? (ids.count + start),
    ]
  }

  func testScopedPagesRejectMusicAndHonorSearchSortAndFavorites() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["a", "b"], total: 4)),
      (200, page(["b", "c"], start: 2)), (200, page(["d"])),
    ])
    let browser = MediaBrowser(section: .movies, service: try client(http))
    await browser.open()
    XCTAssertEqual(browser.items.map(\.id), ["a", "b"])
    XCTAssertEqual(browser.libraries.map(\.id), ["films"])
    XCTAssertEqual(browser.nextOffset, 2)
    await browser.more()
    XCTAssertEqual(browser.items.map(\.id), ["a", "b", "c"])
    XCTAssertNil(browser.nextOffset)
    var query = try XCTUnwrap(browser.query)
    query.favorites = true
    query.text = "  here & now  "
    query.sort = .newest
    await browser.reload(query)
    XCTAssertEqual(browser.items.map(\.id), ["d"])
    let requests = await http.requests
    XCTAssertEqual(requests.count, 4)
    let last = try XCTUnwrap(requests.last)
    let url = try XCTUnwrap(last.url)
    XCTAssertEqual(url.path, "/base/Items")
    let values = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    func param(_ name: String) -> String? { values?.first { $0.name == name }?.value }
    XCTAssertEqual(param("StartIndex"), "0")
    XCTAssertEqual(param("SearchTerm"), "here & now")
    XCTAssertEqual(param("ParentId"), "films")
    XCTAssertEqual(param("IncludeItemTypes"), "Movie")
    XCTAssertEqual(param("IsFavorite"), "true")
    XCTAssertEqual(param("SortBy"), "DateCreated,SortName")
    XCTAssertFalse(url.absoluteString.contains("ephemeral-secret"))
    XCTAssertTrue(
      last.value(forHTTPHeaderField: "Authorization")?.contains("ephemeral-secret") == true)
  }

  func testLatePageCannotReplaceSearchAndRevocationClearsVisibleRows() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["first"], total: 2)),
      (200, page(["second"], start: 1)), (200, page(["search"])), (403, [:]),
    ])
    let browser = MediaBrowser(section: .movies, service: try client(http))
    await browser.open()
    await http.holdNext("Items")
    let pending = Task { await browser.more() }
    for _ in 0..<500 where !(await http.waiting) { await Task.yield() }
    let waiting = await http.waiting
    XCTAssertTrue(waiting)
    var query = try XCTUnwrap(browser.query)
    query.text = "new"
    await browser.reload(query)
    await http.release()
    await pending.value
    XCTAssertEqual(browser.items.map(\.id), ["search"])
    await browser.reload(query)
    XCTAssertTrue(browser.items.isEmpty)
    XCTAssertTrue(browser.libraries.isEmpty)
    XCTAssertNil(browser.query)
    guard case .failed = browser.phase else { return XCTFail("Access loss needs a retry path") }
  }

  func testFailedRefreshDoesNotAppendStalePagesOrDropSavedResults() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["first"], total: 3)),
      (503, [:]), (200, views), (200, page(["new"])),
    ])
    let browser = MediaBrowser(section: .movies, service: try client(http))
    await browser.open()
    await browser.open()
    XCTAssertEqual(browser.items.map(\.id), ["first"])
    XCTAssertNil(browser.nextOffset)
    await browser.open()
    XCTAssertEqual(browser.items.map(\.id), ["new"])
  }

  func testCrossLibraryRowsAndMalformedIDsFailBeforeCreatingPlaybackURL() async throws {
    let http = ScriptedHTTP([(200, views), (200, page(["movie"]))])
    let service = try client(http)
    let browser = MediaBrowser(section: .photos, service: service)
    await browser.open()
    XCTAssertTrue(browser.items.isEmpty)
    guard case .failed = browser.phase else { return XCTFail("Unexpected movie on photo page") }
    do {
      _ = try await service.stream(
        LibraryMedia(id: "../wrong", title: "", kind: .video), transcode: true)
      XCTFail("Invalid ID accepted")
    } catch { XCTAssertEqual(error as? ClientError, .invalidResponse) }
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews", "/base/Items"])
  }

  func testManifestOnlyServesSegmentsForThisMovie() throws {
    let path = "hls1/main/0.ts?runtimeTicks=0&actualSegmentLengthTicks=30000000&ignored=something"
    let manifest = "#EXTM3U\n#EXTINF:3,\n\(path)\n#EXT-X-ENDLIST\n"
    let playlist = try VideoPlaylist(Data(manifest.utf8))
    let local = String(decoding: playlist.manifest, as: UTF8.self)
    XCTAssertFalse(local.contains("ignored"))
    XCTAssertTrue(local.contains("\n0.ts\n"))
    let source = try XCTUnwrap(
      URL(string: "https://fixture.test/base/Videos/id/main.m3u8?VideoCodec=h264"))
    let segment = try XCTUnwrap(playlist.segment("0.ts", from: source))
    XCTAssertEqual(segment.path, "/base/Videos/id/hls1/main/0.ts")
    XCTAssertFalse(segment.absoluteString.contains("ignored"))
    XCTAssertNil(playlist.segment("../0.ts", from: source))
    XCTAssertNil(playlist.segment("1.ts", from: source))
    for bad in [
      "https://elsewhere.test/" + path, "hls1/main/3.ts",
      path.replacingOccurrences(of: "30000000", with: "-2"),
    ] {
      XCTAssertThrowsError(
        try VideoPlaylist(Data(manifest.replacingOccurrences(of: path, with: bad).utf8)))
    }
  }

  func testVideoResponseCannotBeDeliveredThroughMusicEndpoint() throws {
    let response = try XCTUnwrap(
      HTTPURLResponse(
        url: URL(string: "https://fixture.test/file")!,
        statusCode: 200, httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "video/mp2t", "Content-Length": "55"]))
    let request = MediaBridgeRequest(method: "GET", path: "/", range: nil)
    XCTAssertThrowsError(try MediaBridgeResponse(response, request: request))
    XCTAssertEqual(
      try MediaBridgeResponse(response, request: request, content: .video).bodyLength, 55)
  }

  func testGamesReadMetadataOnlyAndIgnoreHiddenUnrelatedOrLinkedFiles() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in ["Race 10.ISO", "Race 2.chd", "notes.txt", ".hidden.iso"] {
      try Data([1, 2]).write(to: folder.appendingPathComponent(name))
    }
    try FileManager.default.createSymbolicLink(
      at: folder.appendingPathComponent("link.iso"),
      withDestinationURL: folder.appendingPathComponent("notes.txt"))
    let games = try await GameDirectory.read(folder)
    XCTAssertEqual(games.map(\.title), ["Race 2", "Race 10"])
    XCTAssertEqual(games.map(\.bytes), [2, 2])
  }

  func testReadingPositionAndGameBookmarksAreAccountScopedAndErased() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let other = String(repeating: "b", count: 64)
    func scope(_ id: String) async -> CatalogSnapshotAccess {
      let lease = await storage.lease(account: id)
      return CatalogSnapshotAccess(storage: storage, account: id, lease: lease)
    }
    let access = await scope(account)
    try await storage.saveMediaPosition(42.25, item: "movie", access: access)
    try await storage.saveGamesFolder(Data([3]), access: access)
    let reading = try await storage.mediaPosition("movie", access: access)
    XCTAssertEqual(reading, 42.25)
    let separate = try await storage.gamesFolder(scope(other))
    XCTAssertNil(separate)
    try await storage.retire(account: account, erase: true)
    let next = await scope(account)
    do {
      try await storage.saveMediaPosition(100, item: "movie", access: access)
      XCTFail("Old writes must be discarded")
    } catch is CancellationError {}
    let folder = try await storage.gamesFolder(next)
    let resumed = try await storage.mediaPosition("movie", access: next)
    XCTAssertNil(folder)
    XCTAssertNil(resumed)
  }
}
