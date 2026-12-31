import Synchronization
import XCTest

@testable import JukeboxCore

@MainActor final class MediaCatalogTests: XCTestCase, StoreTestSupport {
  func testGenreTitlesUseSentenceCaseWithoutChangingJellyfinIdentity() {
    XCTAssertEqual("  sCIENCE FICTION  ".genreTitle, "Science fiction")
    XCTAssertEqual("électronique".genreTitle, "Électronique")
    XCTAssertEqual("r&b".genreTitle, "R&B")
    XCTAssertEqual("EDM".genreTitle, "EDM")
    XCTAssertEqual("  ".genreTitle, "")
  }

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

  func testResumeAcceptsPartialPlaybackAndNeverSeeksPastTheEnd() {
    for seconds in [Double.nan, .infinity, -.infinity, -2, 0.8, 89.9, 90, 100] {
      let point = MediaResumePoint(seconds, duration: 90)
      XCTAssertEqual(point.seconds, 0)
      XCTAssertEqual(point.fraction, 0)
    }
    let partial = MediaResumePoint(22.5, duration: 90)
    XCTAssertEqual(partial.seconds, 22.5)
    XCTAssertEqual(partial.fraction, 0.25)
    for unknown in [nil, Double.nan, .infinity, -5, 0] {
      let point = MediaResumePoint(12, duration: unknown)
      XCTAssertEqual(point.seconds, 12)
      XCTAssertNil(point.fraction)
    }
    XCTAssertEqual(MediaResumePoint(nil, duration: nil).seconds, 0)
    XCTAssertEqual(MediaResumePoint(.greatestFiniteMagnitude, duration: nil).seconds, 0)
  }

  func testPlaybackCheckpointRetriesUnchangedProgressAndRejectsStaleLeases() async throws {
    let root = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: root)
    let owner = await access(storage)
    let file = root.appendingPathComponent(owner.account + ".media.json")
    let audio = LibraryMedia(id: "sound", title: "Recording", kind: .audioBook, libraryID: "shelf")
    let checkpoint = MediaCheckpoint(item: audio, access: owner)
    try Data("{".utf8).write(to: file)
    checkpoint.record(42)
    do {
      try await checkpoint.pending?.value
      XCTFail("The malformed preferences file must prevent a write.")
    } catch is DecodingError {}
    try FileManager.default.removeItem(at: file)
    let saved = try await checkpoint.finish()
    XCTAssertEqual(saved, 42)
    let restored = try await storage.resumePosition(audio, access: owner)
    XCTAssertEqual(restored, 42)
    checkpoint.record(60)
    checkpoint.record(0)
    let cleared = try await checkpoint.finish()
    XCTAssertEqual(cleared, 0)
    let next = await access(storage)
    checkpoint.record(15)
    do {
      _ = try await checkpoint.finish()
      XCTFail("A retired session must not publish or retry playback progress.")
    } catch is CancellationError {}
    let unchanged = try await storage.resumePosition(audio, access: next)
    XCTAssertEqual(unchanged, 0)
  }

  func testPlaybackCloseOffersPendingPointAndOrdersClearAfterWrite() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let space = MediaSpace(section: .books, service: try client(ScriptedHTTP([(200, views)])), access: owner)
    await space.open()
    let audio = LibraryMedia(id: "sound", title: "Recording", kind: .audioBook, resume: 10, libraryID: "shelf")
    let checkpoint = MediaCheckpoint(item: audio, access: owner)
    let gate = StorageWriteGate()
    defer { gate.release() }
    Task.detached { await storage.holdWritesForTest(gate) }
    try await wait { gate.entered }
    checkpoint.record(60)
    checkpoint.close(in: space, current: { true }) { space.setLocalPosition($0, for: audio) }
    XCTAssertEqual(space.listeningPoint(for: audio).seconds, 60)
    XCTAssertNotNil(space.pendingPositionSave)
    Task { @MainActor in gate.release() }
    await space.clearBookProgress(audio)
    let stored = try await storage.resumePosition(audio, access: owner)
    XCTAssertEqual(stored, 0)
    XCTAssertEqual(space.listeningPoint(for: audio).seconds, 0)
  }

  func testOfflineProgressHonorsRecencyAndRetainsOnlyCurrentDownloadsOnReadFailure() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let file = await storage.directory.appendingPathComponent(owner.account + ".media.json")
    var audio = LibraryMedia(id: "sound", title: "Recording", kind: .audioBook,
      resume: 60, lastPlayed: .distantFuture, libraryID: "shelf")
    func copy(_ item: LibraryMedia) -> DownloadedBook { .init(item: item, bytes: 1, saved: .distantPast) }
    let book = copy(LibraryMedia(id: "page", title: "Book", kind: .book, libraryID: "shelf"))
    try await storage.saveMediaPosition(10, item: audio.id, library: "shelf", audiobook: true, access: owner)
    try await storage.saveMediaPosition(1, item: book.item.id, library: "shelf", pageCount: 5, access: owner)
    let ids: Set<DownloadedBook.ID> = [book.id, .init(audio)]
    let initial = await DownloadedBookPlaces(ids, access: owner, cached: nil)
    XCTAssertNil(initial.place(for: copy(audio), access: owner))
    audio.played = true
    audio.resume = 0
    XCTAssertEqual(initial.place(for: copy(audio), access: owner)?.position, 10)
    audio.lastPlayed = .distantPast
    try await storage.saveMediaPosition(0, item: audio.id, library: "shelf", audiobook: true, access: owner)
    let cleared = await DownloadedBookPlaces(ids, access: owner, cached: initial)
    XCTAssertEqual(cleared.place(for: copy(audio), access: owner)?.position, 0)
    try Data("{".utf8).write(to: file)
    let warm = await DownloadedBookPlaces([book.id], access: owner, cached: cleared)
    XCTAssertEqual(warm.place(for: book, access: owner)?.bookProgress?.page, 2)
    XCTAssertNil(warm.place(for: copy(audio), access: owner))
    try FileManager.default.removeItem(at: file)
    let empty = await DownloadedBookPlaces(ids, access: owner, cached: warm)
    XCTAssertNil(empty.place(for: book, access: owner))
    let next = await access(storage)
    XCTAssertNil(warm.place(for: book, access: next))
    let revoked = await DownloadedBookPlaces(ids, access: owner, cached: warm)
    XCTAssertNil(revoked.place(for: book, access: owner))
  }

  func testCancelledCleanupCannotRestoreRemovedBookLibrary() async throws {
    let (storage, _, _) = try diskStoreContext()
    let owner = await access(storage)
    let book = LibraryMedia(id: "page", title: "Book", kind: .book, libraryID: "shelf")
    let staged = await storage.directory.appendingPathComponent("page.pdf")
    try Data([1]).write(to: staged)
    let saved = try await storage.installBook(book, staged: staged, cover: nil, access: owner)
    let installed = try await storage.downloadedBookFile(book, access: owner)
    let file = try XCTUnwrap(installed)
    let page: [String: Any] = [
      "Items": [["Id": book.id, "Name": book.title, "Type": "Book"]], "TotalRecordCount": 1,
    ]
    let catalog = try client(ScriptedHTTP([(200, views), (200, page), (200, ["Items": []])]))
    let downloads = BookDownloads(saved: [saved], access: owner, service: catalog)
    let space = MediaSpace(section: .books, service: catalog, access: owner, bookDownloads: downloads)
    await space.open()
    await space.library.prepare(try XCTUnwrap(space.libraryOptions))
    XCTAssertEqual(space.library.items.map(\.id), [book.id])
    var revoked = Set<String>()
    space.onArtworkRevoked = { revoked = $0 }
    let gate = StorageWriteGate()
    defer { gate.release() }
    Task.detached { await storage.holdWritesForTest(gate) }
    try await wait { gate.entered }
    let refresh = Task { await space.open(refresh: true) }
    try await wait { downloads.saved.isEmpty }
    refresh.cancel()
    XCTAssertNil(space.selected)
    XCTAssertTrue(space.library.items.isEmpty)
    XCTAssertEqual(revoked, ["shelf"])
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    gate.release()
    await refresh.value
    XCTAssertEqual(space.phase, .empty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  func testFilmstripFollowsMixedPagesInOrderWithoutDuplicates() {
    var sequence = PhotoSequence()
    XCTAssertNil(sequence.image(nil))
    for batch in 0..<100 {
      let page = (0..<60).map { index -> LibraryMedia in
        let n = batch * 60 + index
        return LibraryMedia(
          id: String(n), title: "Coast", kind: n.isMultiple(of: 3) ? .video : .photo)
      }
      sequence.append(page)
      sequence.append(page)
    }
    XCTAssertEqual(sequence.images.count, 4_000)
    XCTAssertNil(sequence.image("0"))
    XCTAssertEqual(sequence.images.prefix(5).map(\.id), ["1", "2", "4", "5", "7"])
    for (index, image) in sequence.images.enumerated() {
      XCTAssertEqual(sequence.image(image.id), image)
      XCTAssertEqual(sequence.index(of: image.id), index)
      XCTAssertEqual(sequence.isNearEnd(image.id), index >= 3_997)
    }
    XCTAssertNil(sequence.image("invalid"))
    XCTAssertEqual(sequence.images.last?.id, "5999")
  }

  func testPhotoGalleryDropsAllItemsWhenScopeIsLost() async throws {
    let response: [String: Any] = [
      "Items": [["Id": "sea", "Name": "Blue hour", "Type": "Photo"]],
      "StartIndex": 0, "TotalRecordCount": 2,
    ]
    let api = ScriptedHTTP([(200, views), (200, response), (403, [:])])
    let space = MediaSpace(section: .photos, service: try client(api))
    let browser = space.library
    await space.open()
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
    XCTAssertEqual(browser.photos.image("sea")?.title, "Blue hour")
    await browser.more()
    XCTAssertTrue(browser.photos.images.isEmpty)
    XCTAssertNil(browser.photos.index(of: "sea"))
    XCTAssertTrue(browser.items.isEmpty)
  }

  func testEveryMediaSortPairsOneDirectionWithEachKeyIncludingRandomShelves() async throws {
    let photos = MediaLibrary(id: "pics", title: "Photos", section: .photos)
    let books = MediaLibrary(id: "books", title: "Books", section: .books)
    var queries = MediaQuery.Sort.allCases.map { MediaQuery(library: photos, sort: $0) }
    let shuffle = try XCTUnwrap(MediaShelf.rediscover.request(in: photos, places: []))
    XCTAssertEqual(shuffle.sort, .random)
    queries.append(shuffle)
    XCTAssertNil(MediaShelf.rediscover.request(in: books, places: []))
    queries.append(try XCTUnwrap(MediaShelf.newest.request(in: books, places: [])))
    let http = ScriptedHTTP { _ in
      HTTPReply(data: Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8), status: 200)
    }
    let service = try client(http)
    for query in queries { _ = try await service.mediaPage(query, offset: 0) }
    let requests = await http.requests
    XCTAssertEqual(requests.count, queries.count)
    for (query, request) in zip(queries, requests) {
      let url = try XCTUnwrap(request.url)
      let args = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
      func fields(_ name: String) -> [String] {
        args.filter { $0.name == name }.compactMap(\.value)
          .flatMap { $0.split(separator: ",").map(String.init) }
      }
      let keys = fields("SortBy")
      let orders = fields("SortOrder")
      XCTAssertFalse(keys.isEmpty)
      XCTAssertEqual(keys.count, orders.count, query.sort.rawValue)
      if query.sort == .random {
        XCTAssertEqual(keys, ["Random"])
        XCTAssertEqual(orders, ["Ascending"])
      }
    }
  }

  func testShelfServerErrorIsDistinctFromLostConnectivityAndRetryRecovers() async throws {
    let http = ScriptedHTTP([(200, views), (500, ["error": "private"]), (200, page(["a"]))])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let shelf = try XCTUnwrap(space.shelves[.newest])
    let query = try XCTUnwrap(space.homeQuery(.newest))
    await shelf.prepare(query)
    guard case .failed(let message) = shelf.phase else { return XCTFail("Expected a failed shelf") }
    XCTAssertTrue(message.contains("HTTP 500"))
    XCTAssertFalse(message.contains("connection"))
    XCTAssertFalse(message.contains("private"))
    await shelf.retry()
    XCTAssertEqual(shelf.phase, .ready)
    XCTAssertEqual(space.homeRows(.newest).map(\.id), ["a"])
  }

  func testPhotoInfoUsesPhotoFieldsOnTheExistingPageWithoutConfusingImportAndPhotoDates() async throws {
    let rows: [[String: Any]] = [
      [
        "Type": "Photo", "Id": "coast", "PremiereDate": "2025-01-01T00:00:00.0000000Z",
        "DateCreated": "2026-01-01T00:00:00Z", "Width": 800, "Height": 600,
        "CameraMake": " Meridian ", "CameraModel": " X2 ", "IsoSpeedRating": 100,
        "Aperture": 2.8, "ExposureTime": 0.004, "FocalLength": 24,
        "MediaSources": [["Size": 4_567_890_123]],
      ],
      ["Type": "Photo", "Id": "print", "DateCreated": "2026-01-01T00:00:00Z"],
      [
        "Type": "Photo", "Id": "old", "PremiereDate": "unknown", "CameraMake": "  ",
        "CameraModel": "", "Width": -1, "Height": 0, "IsoSpeedRating": "auto",
        "ExposureTime": -1, "FocalLength": 0, "Aperture": 0, "MediaSources": [["Size": -1]],
      ],
      [
        "Type": "Photo", "Id": "light", "CameraMake": "MERIDIAN", "CameraModel": "Meridian X2",
        "MediaSources": [["Size": "unknown"]],
      ],
      ["Type": "Video", "Id": "clip", "Width": 320, "Height": 180],
    ]
    let http = ScriptedHTTP([(200, ["Items": rows])])
    let library = MediaLibrary(id: "pics", title: "Photos", section: .photos)
    let page = try await client(http).mediaPage(MediaQuery(library: library, sort: .newest), offset: 0)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 1)
    let url = try XCTUnwrap(requests.first?.url)
    let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    let fields = try XCTUnwrap(params?.first { $0.name == "Fields" }?.value).split(separator: ",")
    XCTAssertTrue(fields.contains("Width") && fields.contains("Height"))
    XCTAssertEqual(page.items.first?.sortDate, Date(timeIntervalSince1970: 1_767_225_600))
    let expected = PhotoInfo(
      date: Date(timeIntervalSince1970: 1_735_689_600), width: 800, height: 600,
      byteCount: 4_567_890_123, camera: "Meridian X2", iso: 100, aperture: 2.8,
      exposureTime: 0.004, focalLength: 24)
    XCTAssertEqual(
      page.items.map(\.photoInfo), [expected, nil, nil, PhotoInfo(camera: "Meridian X2"), nil])
  }

  func testScopedPagesRejectMusicAndHonorSearchSortAndFavorites() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["a", "b"], total: 4)),
      (200, page(["b", "c"], start: 2)), (200, page(["d"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    let browser = space.library
    await space.open()
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
    XCTAssertEqual(browser.items.map(\.id), ["a", "b"])
    XCTAssertEqual(space.libraries.map(\.id), ["films"])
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
    let space = MediaSpace(section: .movies, service: try client(http))
    let browser = space.library
    await space.open()
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
    let pending = await hold("Items", on: http) { await browser.more() }
    var query = try XCTUnwrap(browser.query)
    query.text = "new"
    await browser.reload(query)
    await http.release()
    await pending.value
    XCTAssertEqual(browser.items.map(\.id), ["search"])
    await browser.reload(query)
    XCTAssertTrue(browser.items.isEmpty)
    XCTAssertTrue(space.libraries.isEmpty)
    XCTAssertNil(browser.query)
    guard case .failed = space.phase else { return XCTFail("Access loss needs a retry path") }
  }

  func testFailedRefreshDoesNotAppendStalePagesOrDropSavedResults() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["first"], total: 3)),
      (503, [:]), (200, views), (200, page(["new"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    let browser = space.library
    await space.open()
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
    await space.open(refresh: true)
    XCTAssertEqual(browser.items.map(\.id), ["first"])
    XCTAssertNil(browser.nextOffset)
    guard case .retryFirst = browser.pageAction else { return XCTFail("The old cursor needs a fresh first page") }
    await space.open(refresh: true)
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
    XCTAssertEqual(browser.items.map(\.id), ["new"])
    XCTAssertNil(browser.pageAction)
  }

  func testFailedLibraryRefreshLetsSearchRetryFromPageOneWithoutAppendingALatePage() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["first"], total: 2)), (200, page(["late"], start: 1)),
      (503, [:]), (200, page(["new"], total: 2)), (200, page(["last"], start: 1)),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    space.searchText = "coast"
    let browser = space.search
    await browser.prepare(try XCTUnwrap(space.request(for: .search)))
    let pending = await hold("Items", on: http) { await browser.more() }
    await space.open(refresh: true)
    await http.release()
    await pending.value
    XCTAssertEqual(browser.items.map(\.id), ["first"])
    XCTAssertEqual(browser.total, 2)
    XCTAssertNil(browser.nextOffset)
    guard case .retryFirst = browser.pageAction else { return XCTFail("Expected a retry without an old offset") }
    await browser.more()
    let beforeRetry = await http.requests.count
    XCTAssertEqual(beforeRetry, 4)
    await browser.retry()
    XCTAssertEqual(browser.items.map(\.id), ["new"])
    XCTAssertEqual(browser.pageAction, .loadMore(1))
    await browser.more()
    XCTAssertEqual(browser.items.map(\.id), ["new", "last"])
    XCTAssertNil(browser.pageAction)
    let calls = await http.requests.filter { $0.url?.lastPathComponent == "Items" }.map(query)
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "0", "1"])
    XCTAssertEqual(calls.compactMap { $0["SearchTerm"] }, Array(repeating: "coast", count: 4))
  }

  func testFailedLibraryRefreshDoesNotInterruptACompletePageOrANewerSearch() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["complete"])), (200, page(["old"], total: 2)),
      (503, [:]), (200, page(["new"], total: 2)), (403, [:]),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    await space.library.prepare(try XCTUnwrap(space.libraryOptions))
    space.searchText = "old"
    await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
    let refresh = await hold("UserViews", on: http) { await space.open(refresh: true) }
    XCTAssertNil(space.search.pageAction)
    space.searchText = "new"
    await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
    await http.release()
    await refresh.value
    XCTAssertEqual(space.library.items.map(\.id), ["complete"])
    XCTAssertNil(space.library.pageAction)
    XCTAssertEqual(space.search.items.map(\.id), ["new"])
    XCTAssertEqual(space.search.pageAction, .loadMore(1))

    await space.open(refresh: true)
    XCTAssertNil(space.selected)
    for browser in [space.library, space.search] {
      XCTAssertTrue(browser.items.isEmpty)
      XCTAssertNil(browser.pageAction)
    }
  }

  func testCrossLibraryRowsAndMalformedIDsFailBeforeCreatingPlaybackURL() async throws {
    let http = ScriptedHTTP([(200, views), (200, page(["movie"]))])
    let service = try client(http)
    let space = MediaSpace(section: .photos, service: service)
    let browser = space.library
    await space.open()
    await browser.prepare(try XCTUnwrap(space.libraryOptions))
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

  func testRetiringAnAccountErasesOnlyItsLegacyCatalogCache() async throws {
    let root = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: root)
    let account = String(repeating: "a", count: 64)
    let own = root.appendingPathComponent(account + ".games.json")
    let other = root.appendingPathComponent(String(repeating: "b", count: 64) + ".games.json")
    try Data([1]).write(to: own)
    try Data([2]).write(to: other)
    try await storage.retire(account: account, erase: true)
    XCTAssertFalse(FileManager.default.fileExists(atPath: own.path))
    XCTAssertEqual(try Data(contentsOf: other), Data([2]))
  }

  func testMediaPositionsPinsAndPhotoDestinationAreAccountScopedAndErased() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let other = String(repeating: "b", count: 64)
    func scope(_ id: String) async -> CatalogSnapshotAccess {
      await self.access(storage, account: id)
    }
    let access = await scope(account)
    try await storage.saveMediaPosition(42.25, item: "movie", access: access)
    try await storage.savePhotoDestination(Data([4]), access: access)
    try await storage.savePinnedFolders(["shore"], access: access)
    let original = try await storage.photoDestination(access)
    XCTAssertEqual(original, Data([4]))
    let separatePhoto = try await storage.photoDestination(scope(other))
    let separatePins = try await storage.pinnedFolders(scope(other))
    XCTAssertNil(separatePhoto)
    XCTAssertTrue(separatePins.isEmpty)
    let movie = LibraryMedia(id: "movie", title: "Sea", kind: .movie, resume: 7, libraryID: "films")
    let reading = try await storage.resumePosition(movie, access: access)
    XCTAssertEqual(reading, 42.25)
    try await storage.retire(account: account, erase: true)
    let next = await scope(account)
    do {
      try await storage.saveMediaPosition(100, item: "movie", access: access)
      XCTFail("Old writes must be discarded")
    } catch is CancellationError {}
    let photos = try await storage.photoDestination(next)
    let pins = try await storage.pinnedFolders(next)
    XCTAssertNil(photos)
    XCTAssertTrue(pins.isEmpty)
    let resumed = try await storage.resumePosition(movie, access: next)
    XCTAssertEqual(resumed, movie.resume)
  }

  func testConcurrentTabsShareDiscoveryAndFilterRequestsUntilResultsAreReady() async throws {
    let roots = try JSONSerialization.data(withJSONObject: views)
    let filters = Data(#"{"Years":[1990]}"#.utf8)
    let http = ScriptedHTTP { request in
      HTTPReply(data: request.url?.lastPathComponent == "UserViews" ? roots : filters, status: 200)
    }
    let space = MediaSpace(section: .movies, service: try client(http))
    @MainActor func overlap(_ path: String, _ read: @MainActor @escaping () async -> Void) async {
      let first = await hold(path, on: http, read)
      var started = 0
      let tabs = [MediaTab.search, .library].map { _ in
        Task {
          started += 1
          await read()
        }
      }
      for _ in 0..<1000 where started < tabs.count { await Task.yield() }
      XCTAssertEqual(started, tabs.count)
      await http.release()
      await first.value
      for tab in tabs { await tab.value }
    }
    await overlap("UserViews") {
      await space.open()
      XCTAssertEqual(space.phase, .ready)
    }
    await overlap("Filters2") {
      await space.loadIndex()
      XCTAssertEqual(space.index?.years, [1990])
    }
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews", "/base/Items/Filters2"])
  }

  func testLeavingFirstTabKeepsDiscoveryAliveForAnotherTab() async throws {
    let http = ScriptedHTTP([(200, views)])
    let space = MediaSpace(section: .movies, service: try client(http))
    let first = await hold("UserViews", on: http) { await space.open() }
    var joined = false
    let second = Task {
      joined = true
      await space.open()
      return space.phase
    }
    for _ in 0..<1000 where !joined { await Task.yield() }
    XCTAssertTrue(joined)
    first.cancel()
    await http.release()
    let phase = await second.value
    await first.value
    XCTAssertEqual(phase, .ready)
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews"])
  }

  func testExplicitRefreshSupersedesDiscoveryAndRejectsStaleFilterDenials() async throws {
    let http = ScriptedHTTP([
      (403, [:]), (200, views), (403, [:]), (200, views), (200, ["Years": [2020]]), (403, [:]),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    let opening = await hold("UserViews", on: http) { await space.open() }
    await space.open(refresh: true)
    await http.release()
    await opening.value
    XCTAssertEqual(space.phase, .ready)
    let filters = await hold("Filters2", on: http) { await space.loadIndex() }
    await space.open(refresh: true)
    await space.loadIndex()
    await http.release()
    await filters.value
    XCTAssertEqual(space.index?.years, [2020])
    await space.open(refresh: true)
    XCTAssertNil(space.selected)
    XCTAssertNil(space.index)
    guard case .failed = space.phase else { return XCTFail("Current access loss must revoke the library") }
  }

  func testSeparateTabsReuseLibraryDiscoveryAndDoNotOverwriteEachOthersPages() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["movie", "other"])), (200, page(["search"])),
      (200, page(["new"])), (403, [:]),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.request(for: .library))
    space.layout = .wall
    await space.library.prepare(request)
    space.searchText = "   hello   "
    let search = try XCTUnwrap(space.request(for: .search))
    XCTAssertEqual(search.text, "hello")
    await space.search.prepare(search)
    await space.open()
    await space.library.prepare(request)
    let newest = try XCTUnwrap(MediaShelf.newest.request(in: request.library, places: []))
    await space.shelves[.newest]?.prepare(newest)
    XCTAssertEqual(space.library.items.map(\.id), ["movie", "other"])
    XCTAssertEqual(space.search.items.map(\.id), ["search"])
    XCTAssertEqual(space.shelves[.newest]?.items.map(\.id), ["new"])
    XCTAssertEqual(space.layout, .wall)
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews", "/base/Items", "/base/Items", "/base/Items"])
    await space.search.reload(search)
    XCTAssertNil(space.selected)
    XCTAssertTrue(space.searchText.isEmpty)
    XCTAssertTrue(space.library.items.isEmpty)
    XCTAssertTrue(space.shelves.values.allSatisfy { $0.items.isEmpty })
    guard case .failed = space.phase else { return XCTFail("Show the account error") }
  }

  func testSwitchingCollectionsClearsOldPhotosFiltersAnchorsAndLateResponses() async throws {
    let both = [
      "Items": [
        ["Type": "UserView", "Name": "Photo", "CollectionType": "photos", "Id": "one"],
        ["Type": "UserView", "Name": "Scans", "CollectionType": "photos", "Id": "two"],
      ]
    ]
    let response = ["Items": [["Id": "photo", "Type": "Photo", "Name": "Light"]]]
    let updated = ["Items": [["Id": "new", "Type": "Photo", "Name": "New light"]]]
    let http = ScriptedHTTP([(200, both), (200, response), (200, response), (200, updated)])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    let old = try XCTUnwrap(space.libraryOptions)
    await space.library.prepare(old)
    XCTAssertEqual(space.library.photos.images.count, 1)
    space.searchText = "Light"
    space.searchAnchor = "photo"
    space.layout = .list
    let search = MediaQuery(library: old.library, text: space.searchText)
    let delayed = await hold("Items", on: http) { await space.search.prepare(search) }
    space.select(try XCTUnwrap(space.libraries.last))
    await http.release()
    await delayed.value
    XCTAssertEqual(space.layout, .list)
    XCTAssertEqual(space.libraryOptions?.library.id, "two")
    XCTAssertEqual(space.searchOptions?.library.id, "two")
    XCTAssertTrue(space.searchText.isEmpty)
    XCTAssertNil(space.searchAnchor)
    XCTAssertTrue(space.library.photos.images.isEmpty)
    XCTAssertTrue(space.search.items.isEmpty)
    space.select(old.library)
    await space.library.prepare(old)
    XCTAssertEqual(space.library.items.map(\.id), ["new"])
  }

  func testFilterResetRestoresEachLibraryOrderAndPreservesSearchAndLayout() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    for section in [MediaSection.movies, .photos, .books] {
      let space = MediaSpace(section: section, service: fixture)
      await space.open()
      let original = try XCTUnwrap(space.request(for: .library))
      let library = original.library
      XCTAssertEqual(original.sort, section == .photos ? .newest : .title)
      XCTAssertEqual(original.supportsPlaybackFilter, section == .movies)
      space.layout = .wall
      space.searchText = "light"
      space.searchAnchor = "unchanged"
      let search = try XCTUnwrap(space.request(for: .search))
      space.editFilters(in: library, on: .library) { query in
        query.favorites = true
        query.sort = .released
        query.year = 1998
        if section == .photos { query.kind = .video }
        if section == .books { query.kind = .audioBook }
      }
      space.editFilters(in: library, on: .library) { $0.playback = .resume }
      let filtered = try XCTUnwrap(space.request(for: .library))
      XCTAssertTrue(filtered.supportsPlaybackFilter)
      XCTAssertTrue(filtered.filtered)
      XCTAssertEqual(filtered.playback, .resume)
      XCTAssertEqual(filtered.sources, original.sources)
      if section != .movies {
        space.editFilters(in: library, on: .library) { $0.kind = nil }
        let changed = try XCTUnwrap(space.request(for: .library))
        XCTAssertEqual(changed.playback, .any)
        XCTAssertTrue(changed.favorites)
        XCTAssertEqual(changed.year, 1998)
        XCTAssertEqual(changed.sort, .released)
      }
      space.libraryAnchor = "filtered"
      space.editFilters(in: library, on: .library) { $0 = $0.resettingFilters(on: .library) }
      XCTAssertEqual(space.request(for: .library), original)
      XCTAssertEqual(space.request(for: .search), search)
      XCTAssertEqual(space.searchAnchor, "unchanged")
      XCTAssertNil(space.libraryAnchor)
      XCTAssertEqual(space.layout, .wall)
    }
  }

  func testSearchResetKeepsTheTermAndRejectsEditsFromAnOldLibrary() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    space.searchText = "light"
    let original = try XCTUnwrap(space.request(for: .search))
    space.editFilters(in: original.library, on: .search) { $0.year = 2024 }
    XCTAssertEqual(space.request(for: .search)?.year, 2024)
    space.editFilters(in: original.library, on: .search) { $0 = $0.resettingFilters(on: .search) }
    XCTAssertEqual(space.request(for: .search), original)
    space.select(try XCTUnwrap(space.libraries.last))
    space.libraryAnchor = "print"
    space.editFilters(in: original.library, on: .library) { $0.favorites = true }
    XCTAssertEqual(space.libraryAnchor, "print")
    XCTAssertEqual(space.request(for: .library)?.favorites, false)
  }

  func testOverviewUsesScopedJellyfinFacetsAndDrillsDownWithoutScanningAllPages() async throws {
    let filters: [String: Any] = [
      "Years": [1990, 1998, 2001, 2001, 0, 11000],
      "Genres": [
        ["Id": "a", "Name": "Drama"], ["Id": "a", "Name": "Drama"],
        ["Id": "../invalid", "Name": "Unknown"],
      ],
    ]
    let http = ScriptedHTTP([(200, views), (200, filters), (200, page(["a"]))])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    await space.loadIndex()
    await space.loadIndex()
    let index = try XCTUnwrap(space.index)
    XCTAssertEqual(index.decades.map(\.start), [2000, 1990])
    XCTAssertEqual(index.decades.last?.years, [1998, 1990])
    XCTAssertEqual(index.genres.map(\.name), ["Drama"])
    var query = try XCTUnwrap(space.libraryOptions)
    query.year = 1990
    query.genre = index.genres.first
    query.playback = .unplayed
    query.sort = .rating
    space.layout = .index
    space.configure(query, on: .library)
    XCTAssertEqual(space.layout, .grid)
    await space.library.prepare(query)
    let requests = await http.requests
    XCTAssertEqual(requests.map { $0.url?.path }, ["/base/UserViews", "/base/Items/Filters2", "/base/Items"])
    for (index, request) in requests.enumerated().dropFirst() {
      let params = try XCTUnwrap(URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?.queryItems)
      var expected = ["ParentId": "films", "UserId": "listener", "IncludeItemTypes": "Movie"]
      if index == 2 {
        expected["Years"] = "1990"
        expected["GenreIds"] = "a"
        expected["IsPlayed"] = "false"
        expected["SortBy"] = "CommunityRating,SortName"
      }
      for (name, value) in expected {
        XCTAssertEqual(params.filter { $0.name == name }, [URLQueryItem(name: name, value: value)])
      }
    }
  }

  func testReturningToTheOverviewWhileThePreviousRequestCancelsLoadsTheNewIndex() async throws {
    let http = ScriptedHTTP([(200, views), (200, ["Years": [1990]]), (200, ["Years": [2001]])])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let previous = await hold("Filters2", on: http) { await space.loadIndex() }
    previous.cancel()
    await space.loadIndex()
    await http.release()
    await previous.value
    XCTAssertEqual(space.index?.years, [2001])
    XCTAssertFalse(space.indexFailed)
  }

  func testOverlappingPreparesShareOnlyTheCurrentRead() async throws {
    let http = ScriptedHTTP([(200, page(["a"])), (200, page(["b"])), (200, page(["c"]))])
    let feed = MediaBrowser(section: .movies, service: try client(http))
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let query = MediaQuery(library: library)
    feed.connect(library)
    let first = await hold("Items", on: http) { await feed.prepare(query) }
    Task { @MainActor in await http.release() }
    await feed.prepare(query)
    await first.value
    let reads = await http.requests.count
    XCTAssertEqual(reads, 1)
    XCTAssertEqual(feed.items.map(\.id), ["a"])
    let stale = await hold("Items", on: http) { await feed.reload(query) }
    feed.markForRefresh()
    await feed.prepare(query)
    await http.release()
    await stale.value
    XCTAssertEqual(feed.items.map(\.id), ["c"])
  }

  #if DEBUG
    func testLeavingOneBrowserDoesNotCancelAnotherBrowsersMatchingPage() async throws {
      let http = ScriptedHTTP([(200, page(["shared"]))])
      let service = try client(http)
      let pages = MediaPageReader.Cache()
      let library = MediaBrowser(section: .movies, service: service, pages: pages)
      let search = MediaBrowser(section: .movies, service: service, pages: pages)
      let root = MediaLibrary(id: "films", title: "Films", section: .movies)
      library.connect(root)
      search.connect(root)
      let request = MediaQuery(library: root)
      let first = await hold("Items", on: http) { await library.prepare(request) }
      let second = Task { await search.prepare(request) }
      do {
        try await wait { pages.pendingReaderCount == 2 }
      } catch {
        await http.release()
        throw error
      }
      first.cancel()
      await http.release()
      await first.value
      await second.value
      XCTAssertTrue(library.items.isEmpty)
      XCTAssertEqual(search.items.map(\.id), ["shared"])
      await library.prepare(request)
      XCTAssertEqual(library.items, search.items)
      let calls = await http.requests.count
      XCTAssertEqual(calls, 1)
    }
  #endif

  func testFreshMoviePageInstallsOnlyTheMatchingCursorAndRefreshStillReplacesIt() async throws {
    let http = ScriptedHTTP([
      (200, page(["one"], total: 2)), (200, page(["two"], start: 1, total: 2)),
      (200, page(["fresh"])), (200, page(["later"])),
    ])
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let req = MediaQuery(library: library)
    let space = MediaSpace(section: .movies, service: try client(http))
    await http.replaceRoots(HTTPReply(data: try JSONSerialization.data(withJSONObject: views), status: 200))
    await space.open()
    await space.library.prepare(req)
    await space.search.prepare(req)
    XCTAssertEqual(space.search.items.map(\.id), ["one"])
    XCTAssertEqual(space.search.nextOffset, 1)
    XCTAssertTrue(space.search.hasCurrentPage)
    XCTAssertEqual(space.search.total, 2)
    await space.search.more()
    XCTAssertEqual(space.search.items.map(\.id), ["one", "two"])
    XCTAssertEqual(space.library.items.map(\.id), ["one"])
    await space.library.reload(req)
    XCTAssertEqual(space.library.items.map(\.id), ["fresh"])
    var changed = req
    changed.year = 2001
    await space.search.prepare(changed)
    XCTAssertEqual(space.search.items.map(\.id), ["later"])
    let calls = await http.requests.dropFirst().map(query)
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "0", "0"])
    XCTAssertEqual(calls.compactMap { $0["Years"] }, ["2001"])
  }

  func testPhotoGridsFetchTheirVisibleCountAndContinueBeyondTheFirstRow() async throws {
    let library = MediaLibrary(id: "pics", title: "Photos", section: .photos)
    let http = ScriptedHTTP { request in
      let fields = query(request)
      let start = Int(fields["StartIndex"] ?? "") ?? -1
      let batch = Int(fields["Limit"] ?? "") ?? 0
      let type = fields["IncludeItemTypes"] == "Video" ? "Video" : "Photo"
      let rows = (0..<batch).map { ["Type": type, "Id": "frame\(start + $0)"] }
      let data = try! JSONSerialization.data(withJSONObject: ["Items": rows, "TotalRecordCount": 30])
      return HTTPReply(data: data, status: 200)
    }
    for (shelf, count) in [(MediaShelf.favorites, 6), (.videos, 3)] {
      let request = try XCTUnwrap(shelf.request(in: library, places: [MediaPlace]()))
      let feed = MediaBrowser(section: .photos, service: try client(http))
      feed.connect(library)
      await feed.prepare(request)
      XCTAssertEqual(feed.items.count, count)
      XCTAssertEqual(feed.nextOffset, count)
      if shelf == .favorites { XCTAssertEqual(feed.pendingPhotoPage(near: "frame5"), count) }
      await feed.more()
      XCTAssertEqual(feed.items.map(\.id), (0..<(count * 2)).map { "frame\($0)" })
    }
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["Limit"] }, ["6", "6", "3", "3"])
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "6", "0", "3"])
    XCTAssertTrue(calls.prefix(2).allSatisfy { $0["IsFavorite"] == "true" })
    XCTAssertTrue(calls.suffix(2).allSatisfy { $0["IncludeItemTypes"] == "Video" })
  }

  func testOnlyBookCreditsUseWidePagesAndOversizeRetriesTheSameOffsetOnce() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let rows = (0..<61).map { ["Id": "b\($0)", "Type": "Book", "Container": "pdf"] }
    let http = ScriptedHTTP([
      (200, [:]), (200, ["Items": Array(rows.prefix(60))]),
      (200, ["Items": Array(rows.suffix(1)), "StartIndex": 60]),
    ])
    let api = try client(http)
    let reader = MediaPageReader(service: api, cache: .init())
    await http.holdNext("Items")
    let directory = Task { try await BookDirectory.load(library, from: reader) }
    try await waitForCatalogHold(attempts: 100) { await http.waiting }
    await http.release(error: URLError(.dataLengthExceedsMaximum))
    let result = try await directory.value
    XCTAssertEqual(result.formats[.pdf], (0..<61).map { "b\($0)" })
    for projection in [MediaQuery.Projection.credits, .display, .progress, .sortKeys] {
      let limit = projection == .credits ? 241 : 61
      do {
        _ = try await reader.mediaPage(.init(library: library, projection: projection, limit: limit), offset: 0)
        XCTFail("Oversized request reached the transport")
      } catch ClientError.invalidResponse {}
    }
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["Limit"] }, ["240", "60", "60"])
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "0", "60"])
    XCTAssertTrue(calls.allSatisfy { $0["EnableUserData"] == "false" && $0["EnableImages"] == "false" })
  }

  func testBookDirectoryKeepsPagingWhenAnOlderServerCapsRowsAndOmitsTotals() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let rows = (0..<61).map { ["Id": "b\($0)", "Type": "Book", "Container": "epub"] }
    let http = ScriptedHTTP([
      (200, ["Items": Array(rows.prefix(60))]),
      (200, ["Items": Array(rows.suffix(1)), "StartIndex": 60]),
    ])
    let result = try await BookDirectory.load(library, from: client(http))
    XCTAssertEqual(result.formats[.epub], (0..<61).map { "b\($0)" })
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["Limit"] }, ["240", "240"])
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "60"])
  }

  func testStaleFirstPageRemainsVisibleWithoutAnOldCursorWhileVerifying() async throws {
    let clock = Mutex(ContinuousClock.now)
    let pages = MediaPageReader.Cache(now: { clock.withLock { $0 } })
    let http = ScriptedHTTP([(200, page(["a"], total: 2)), (200, page(["b"]))])
    let service = try client(http)
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let request = MediaQuery(library: library)
    let first = MediaBrowser(section: .movies, service: service, pages: pages)
    first.connect(library)
    await first.prepare(request)
    XCTAssertEqual(first.nextOffset, 1)
    clock.withLock { $0 += QueryLifetime.fresh }
    let other = MediaBrowser(section: .movies, service: service, pages: pages)
    other.connect(library)
    let refreshing = await hold("Items", on: http) { await other.prepare(request) }
    XCTAssertTrue(other.hasPage)
    XCTAssertNil(other.nextOffset)
    XCTAssertEqual(other.items.map(\.id), ["a"])
    await http.release()
    await refreshing.value
    XCTAssertEqual(other.items.map(\.id), ["b"])
    XCTAssertEqual(first.items.map(\.id), ["a"])
    let calls = await http.requests.count
    XCTAssertEqual(calls, 2)
  }

  func testGroupRefreshDeliversNewPageToExistingLibraryReader() async throws {
    let http = ScriptedHTTP([(200, views), (200, page(["old"])), (200, page(["new"]))])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.libraryOptions)
    let first = await hold("Items", on: http) { await space.library.prepare(request) }
    let group = space.groupBrowser(for: request.library)
    await group.reload(request)
    await http.release()
    await first.value
    XCTAssertEqual(space.library.items.map(\.id), ["new"])
    XCTAssertEqual(group.items, space.library.items)
    XCTAssertEqual(space.library.phase, .ready)
    let calls = await http.requests.count
    XCTAssertEqual(calls, 3)
  }

  func testMatchingLibrarySearchAndGroupPagesShareOnlyTheFirstPage() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["a"], total: 2)), (200, page(["b"], start: 1)),
      (200, page(["c"], start: 1)), (200, page(["match"])), (200, page(["latest"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.libraryOptions)
    await space.library.prepare(request)
    await space.search.prepare(request)
    await space.search.more()
    XCTAssertEqual(space.search.items.map(\.id), ["a", "b"])
    XCTAssertEqual(space.library.items.map(\.id), ["a"])
    XCTAssertEqual(space.library.nextOffset, 1)
    await space.library.more()
    XCTAssertEqual(space.library.items.map(\.id), ["a", "c"])

    let filter = MediaQuery(library: request.library, text: "other")
    await space.search.prepare(filter)
    XCTAssertEqual(space.search.items.map(\.id), ["match"])
    await space.search.prepare(request)
    XCTAssertEqual(space.search.items.map(\.id), ["a"])
    XCTAssertEqual(space.search.nextOffset, 1)

    let shelf = try XCTUnwrap(space.homeQuery(.newest))
    await space.shelves[.newest]?.prepare(shelf)
    let group = space.groupBrowser(for: request.library)
    await group.prepare(shelf)
    XCTAssertEqual(group.items.map(\.id), ["latest"])
    let calls = await http.requests.dropFirst().map(query)
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "1", "0", "0"])
    XCTAssertEqual(calls.compactMap { $0["SearchTerm"] }, ["other"])
  }

  func testPageRefreshReplacesTheSharedResultAndDenialErasesIt() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["before"])), (200, page(["after"])), (403, [:]),
      (200, views), (200, page(["restored"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.libraryOptions)
    let group = space.groupBrowser(for: request.library)
    await space.library.prepare(request)
    await group.reload(request)
    XCTAssertEqual(group.items.map(\.id), ["after"])
    await space.search.prepare(request)
    XCTAssertEqual(space.search.items.map(\.id), ["after"])
    await group.reload(MediaQuery(library: request.library, text: "denied"))
    XCTAssertNil(space.selected)
    XCTAssertTrue(group.items.isEmpty)
    XCTAssertTrue(space.library.items.isEmpty)
    XCTAssertTrue(space.search.items.isEmpty)
    await space.open(refresh: true)
    await space.library.prepare(request)
    XCTAssertEqual(space.library.items.map(\.id), ["restored"])
    let requests = await http.requests.count
    XCTAssertEqual(requests, 6)
  }

  func testConfirmedMarkInvalidatesUnfilteredPagesInOtherBrowsers() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["a"])), (200, page(["a"])), (200, ["IsFavorite": true]),
      (200, page(["a", "b"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.libraryOptions)
    await space.library.prepare(request)
    let item = try XCTUnwrap(space.library.items.first)
    await space.toggle(.favorite, on: item)
    XCTAssertTrue(space.has(.favorite, on: item))
    await space.search.prepare(request)
    XCTAssertEqual(space.search.items.map(\.id), ["a", "b"])
  }

  func testFreshBrowsersDoNotReuseVolatileMediaPages() async throws {
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let requests = [
      MediaQuery(library: library, sort: .random), MediaQuery(library: library, sort: .recent),
      MediaQuery(library: library, favorites: true), MediaQuery(library: library, playback: .resume),
      MediaQuery(library: library, projection: .progress), MediaQuery(library: library, text: "private"),
    ]
    let replies = [views] + requests.flatMap { _ in [page(["first"]), page(["second"])] }
    let http = ScriptedHTTP(replies: try replies.map {
      HTTPReply(data: try JSONSerialization.data(withJSONObject: $0), status: 200)
    })
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    for request in requests {
      for id in ["first", "second"] {
        let group = space.groupBrowser(for: library)
        await group.prepare(request)
        XCTAssertEqual(group.items.map(\.id), [id], "\(request)")
      }
    }
  }

  func testCancelledFirstPageCanBeRequestedAgainBeforeItsResponseArrives() async throws {
    let http = ScriptedHTTP([(200, page(["stale"])), (200, page(["current"]))])
    let feed = MediaBrowser(section: .movies, service: try client(http))
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let query = MediaQuery(library: library)
    feed.connect(library)
    let first = await hold("Items", on: http) { await feed.prepare(query) }
    first.cancel()
    await feed.prepare(query)
    await http.release()
    await first.value
    XCTAssertEqual(feed.items.map(\.id), ["current"])
  }

  func testFavoriteChangesOnlyAfterServerAcceptanceAndNeverForAnotherLibrary() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page(["a"])),
      (200, ["IsFavorite": true]), (200, page(["a"])), (200, ["IsFavorite": true]),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    var film = LibraryMedia(id: "a", title: "A", kind: .movie, libraryID: "another")
    await space.toggle(.favorite, on: film)
    XCTAssertFalse(space.has(.favorite, on: film))
    film.libraryID = "films"
    await space.toggle(.favorite, on: film)
    XCTAssertTrue(space.has(.favorite, on: film))
    await space.toggle(.favorite, on: film)
    XCTAssertTrue(space.has(.favorite, on: film))
    XCTAssertNotNil(space.notice)
    let requests = await http.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "GET", "DELETE"])
    XCTAssertEqual(requests.last?.url?.path, "/base/UserFavoriteItems/a")
  }

  func testBookProgressUsesDisplayedPageAndReservesFullProgressForLastPage() throws {
    for position in [0, -1, 1.5, Double.nan, .infinity, Double(Int.max)] {
      XCTAssertNil(MediaPlace(id: "a", position: position, pageCount: 180).bookProgress)
    }
    let early = try XCTUnwrap(MediaPlace(id: "a", position: 1, pageCount: 1000).bookProgress)
    XCTAssertEqual(early.accessibilityValue, "Page 2 of 1000 - less than 1%")
    let partial = try XCTUnwrap(MediaPlace(id: "a", position: 41, pageCount: 180).bookProgress)
    XCTAssertEqual(partial.pageLabel, "Page 42 of 180")
    XCTAssertEqual(partial.fraction, 42.0 / 180)
    XCTAssertEqual(partial.accessibilityValue, "Page 42 of 180 - 23%")
    let almost = try XCTUnwrap(MediaPlace(id: "a", position: 998, pageCount: 1000).bookProgress)
    XCTAssertEqual(almost.accessibilityValue, "Page 999 of 1000 - 99%")
    let last = try XCTUnwrap(MediaPlace(id: "a", position: 2, pageCount: 3).bookProgress)
    XCTAssertEqual(last.fraction, 1)
    XCTAssertEqual(last.accessibilityValue, "Page 3 of 3 - 100%")
    for total in [nil, 0, 41] {
      let old = try XCTUnwrap(MediaPlace(id: "a", position: 41, pageCount: total).bookProgress)
      XCTAssertEqual(old.pageLabel, "Page 42")
      XCTAssertEqual(old.accessibilityValue, old.pageLabel)
      XCTAssertNil(old.fraction)
    }
  }

  func testBookProgressSurvivesReloadAndUpdatesOlderBookmarksOnOpen() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let account = String(repeating: "c", count: 64)
    let access = await self.access(storage, account: account)
    let book = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, libraryID: "demo")
    try await storage.saveMediaPosition(1, item: book.id, access: access)
    try await storage.saveMediaPosition(12.5, item: "sound", library: "demo", access: access)
    let page = try await storage.restoreBookPage(book, pageCount: 3, access: access)
    XCTAssertEqual(page, 1)
    let catalog = FixtureCatalog(source: URL(fileURLWithPath: "/sample"))
    let space = MediaSpace(section: .books, service: catalog)
    await space.open()
    await space.loadPlaces(access)
    XCTAssertEqual(space.homeQuery(.local)?.ids, ["sound", "coast"])
    XCTAssertEqual(space.localPlace(for: book)?.bookProgress?.fraction, 2.0 / 3)

    try await storage.saveMediaPosition(
      2, item: book.id, library: book.libraryID, pageCount: 3, access: access)
    let reopened = try LibraryStorage(directory: directory)
    let next = await self.access(reopened, account: account)
    await space.loadPlaces(next)
    XCTAssertEqual(space.localPlace(for: book)?.bookProgress?.fraction, 1)
    let reset = try await reopened.restoreBookPage(book, pageCount: 2, access: next)
    XCTAssertEqual(reset, 0)
    await space.loadPlaces(next)
    XCTAssertEqual(space.homeQuery(.local)?.ids, ["sound"])
  }

  func testContinueUsesOnlySameLibraryCheckpointsAndRespectsCompletion() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "c", count: 64)
    let access = await self.access(storage, account: account)
    try await storage.saveMediaPosition(10, item: "foreign", library: "other", access: access)
    try await storage.saveMediaPosition(3, item: "legacy", access: access)
    try await storage.saveMediaPosition(6, item: "a", library: "films", access: access)
    try await storage.saveMediaPosition(0, item: "b", library: "films", access: access)
    try await storage.saveMediaPosition(9, item: "c", library: "films", access: access)
    let places = try await storage.mediaPlaces(in: "films", access: access)
    XCTAssertEqual(places.map(\.id), ["c", "b", "a"])
    let library = MediaLibrary(id: "films", title: "Films", section: .movies)
    let request = MediaShelf.local.request(in: library, places: places)
    XCTAssertEqual(request?.ids, ["c", "a"])
    XCTAssertEqual(request?.limit, 12)
    XCTAssertNil(MediaShelf.local.request(in: library, places: []))
    XCTAssertEqual(MediaShelf.resume.request(in: library, places: [])?.playback, .resume)
  }

  func testHomeKeepsFavoritesVisibleEvenWhenAlsoFeaturedOrRecentlyAdded() async throws {
    for section in [MediaSection.movies, .books, .photos] {
      let catalog = FixtureCatalog(source: URL(fileURLWithPath: "/sample"))
      let space = MediaSpace(section: section, service: catalog)
      await space.open()
      XCTAssertEqual(Set(space.shelves.keys), Set(space.homeShelves))
      for shelf in space.homeShelves {
        if let request = space.homeQuery(shelf) { await space.shelves[shelf]?.prepare(request) }
      }
      let favorites = try XCTUnwrap(space.shelves[.favorites])
      let query = try XCTUnwrap(space.homeQuery(.favorites))
      let item = try XCTUnwrap(space.homeShelves.flatMap { space.homeRows($0) }.first {
        !space.has(.favorite, on: $0)
      })
      await space.toggle(.favorite, on: item)
      await favorites.prepare(query)
      XCTAssertEqual(space.homeRows(.favorites).first?.id, item.id)
      XCTAssertEqual(space.homeRows(.favorites).filter { $0.id == item.id }.count, 1)
      await space.toggle(.favorite, on: item)
      await favorites.prepare(query)
      XCTAssertFalse(space.homeRows(.favorites).contains { $0.id == item.id })
    }
  }

  func testHomePrioritizesContinueWithoutRepeatingTheSameTitleOnEveryShelf() async throws {
    let catalog = FixtureCatalog(source: URL(fileURLWithPath: "/sample"))
    let space = MediaSpace(section: .books, service: catalog)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    for shelf in MediaShelf.allCases.reversed() {
      if let request = shelf.request(in: root, places: []) {
        await space.shelves[shelf]?.prepare(request)
      }
    }
    XCTAssertEqual(space.homeRows(.resume).map(\.id), ["sound"])
    XCTAssertEqual(space.bookHome(in: root).books.map(\.id), ["coast"])
    XCTAssertEqual(space.bookHome(in: root).audiobooks.map(\.id), ["sound"])
    XCTAssertTrue(space.bookHome(in: root).shelves.isEmpty)
    XCTAssertTrue(space.homeRows(.recordings).isEmpty)
    XCTAssertEqual(space.shelves[.newest]?.items.map(\.id), ["coast"])
  }

  func testRestoresLastMediaModePerAccountWithoutChangingMusicPreferences() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let lease = await storage.lease(account: account)
    var prefs = CatalogBrowsePreferences()
    prefs.favoritesOnly = true
    XCTAssertEqual(MediaMode.allCases.map(\.title), ["Music", "Movies", "Photos", "Books"])
    for (index, mode) in MediaMode.allCases.enumerated() {
      prefs.mediaMode = mode
      try await storage.saveCatalogPreferencesIfCurrent(
        prefs, account: account, lease: lease, revision: UInt64(index + 1))
      let saved = try await storage.catalogPreferences(account: account)
      XCTAssertEqual(saved.mediaMode, mode)
      XCTAssertTrue(saved.favoritesOnly)
    }
    let first = try await storage.catalogPreferences(account: String(repeating: "b", count: 64))
    XCTAssertEqual(first.mediaMode, .music)
    prefs.lastSection = "Unrecognized"
    try await storage.saveCatalogPreferencesIfCurrent(
      prefs, account: account, lease: lease, revision: UInt64(MediaMode.allCases.count + 1))
    let restored = try await storage.catalogPreferences(account: account)
    XCTAssertEqual(restored.mediaMode, .music)
    XCTAssertTrue(restored.favoritesOnly)
    prefs.mediaMode = .music
    XCTAssertNil(prefs.lastSection)
  }

  func testSameRootRefreshKeepsFolderTreeAvailable() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    XCTAssertNil(space.folders)
    await space.loadFolders()
    let folders = try XCTUnwrap(space.folders)
    await space.open(refresh: true)
    XCTAssertEqual(space.folders?.entries, folders.entries)
    await space.loadFolders()
    XCTAssertEqual(space.folders?.entries, folders.entries)
  }

  func testFolderPullRechecksChildrenWithoutLosingTheVisibleTree() async throws {
    let coast = ["Id": "coast", "Name": "Coast", "Type": "Folder", "ParentId": "pics"]
    let trip = ["Id": "trip", "Name": "Trip", "Type": "Folder", "ParentId": "coast"]
    let empty = ["Items": [[String: String]]()]
    let http = ScriptedHTTP([
      (200, views), (200, ["Items": [coast]]), (200, empty), (200, ["Items": [coast, trip]]),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    await space.loadFolders()
    let original = try XCTUnwrap(space.folders)
    let parent = try XCTUnwrap(original.entries.first)
    let group = space.groupBrowser(for: parent.library)
    let request = MediaQuery(library: parent.library, folder: parent)
    let revision = space.folderRevision
    await space.refreshGroup(request, in: group)
    XCTAssertNotEqual(space.folderRevision, revision)
    XCTAssertEqual(space.folders?.id, original.id)
    XCTAssertEqual(group.phase, .ready)
    await space.loadFolders()
    await space.loadFolders()
    XCTAssertEqual(space.folders?.children(of: parent.id).map(\.id), ["trip"])
    let calls = await http.requests
    XCTAssertEqual(calls.count, 4)
    XCTAssertEqual(query(try XCTUnwrap(calls.dropFirst(2).first))["ParentId"], "coast")
  }

  func testConfirmedMovieEditsInvalidateShortcutGroups() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"))
    let space = MediaSpace(section: .movies, service: fixture)
    await space.open()
    let library = try XCTUnwrap(space.selected)
    for mark in [MediaMark.favorite, .played] {
      var query = MediaQuery(library: library)
      if mark == .favorite { query.favorites = true } else { query.playback = .unplayed }
      let group = space.groupBrowser(for: library)
      await group.prepare(query)
      let movie = try XCTUnwrap(group.items.first)
      let count = group.items.count
      await space.toggle(mark, on: movie)
      await group.prepare(query)
      XCTAssertEqual(group.items.count, count - 1)
      XCTAssertFalse(group.items.contains { $0.id == movie.id })
    }
  }

  func testCombinedPhotosShareRootPagesButKeepSeparateMergeBuffers() async throws {
    let roots = ["Items": ["camera", "scans"].map {
      ["Id": $0, "Name": $0, "Type": "UserView", "CollectionType": "photos"]
    }]
    func photo(_ id: String) -> [String: Any] {
      ["Items": [["Id": id, "Name": id, "Type": "Photo"]], "TotalRecordCount": 1]
    }
    let http = ScriptedHTTP([(200, roots), (200, photo("b")), (200, photo("a"))])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    let request = space.acrossPhotos(MediaQuery(library: root, limit: 1))
    let group = space.groupBrowser(for: root)
    await space.library.prepare(request)
    await group.prepare(request)
    await group.more()
    XCTAssertEqual(group.photos.images.map(\.id), ["a", "b"])
    XCTAssertEqual(space.library.photos.images.map(\.id), ["a"])
    XCTAssertEqual(space.library.nextOffset, 1)
    await space.library.more()
    XCTAssertEqual(space.library.photos.images, group.photos.images)
    XCTAssertNil(space.library.nextOffset)
    let calls = await http.requests.dropFirst().map(query)
    XCTAssertEqual(calls.compactMap { $0["ParentId"] }.sorted(), ["camera", "scans"])
  }

  func testCombinedPhotosMergeUnevenPagesAndKeepTheNextRootBuffered() async throws {
    let camera = MediaLibrary(id: "camera", title: "Camera", section: .photos)
    let scans = MediaLibrary(id: "scans", title: "Scans", section: .photos)
    let http = ScriptedHTTP { request in
      let fields = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
      func value(_ key: String) -> String? { fields.first { $0.name == key }?.value }
      let offset = Int(value("StartIndex")!)!
      let days = value("ParentId") == "camera" ? [9, 8, 6, 4] : [5, 3, 1]
      let rows = days.dropFirst(offset).prefix(2).map { day in
        let nameOrder = [9: 1, 8: 2, 5: 3, 6: 4, 4: 5, 3: 6, 1: 7]
        return ["Id": "p\(day)", "Name": "Day \(day)", "Type": "Photo",
          "DateCreated": "2026-01-0\(day)T00:00:00Z", "SortName": "photo \(nameOrder[day]!)"]
      }
      let page: [String: Any] = ["Items": rows, "StartIndex": offset, "TotalRecordCount": days.count]
      return HTTPReply(data: try! JSONSerialization.data(withJSONObject: page), status: 200)
    }
    let group = MediaBrowser(section: .photos, service: try client(http))
    group.connect(camera)
    for sort in [MediaQuery.Sort.newest, .title] {
      let request = MediaQuery(library: camera, sources: [camera, scans], sort: sort, limit: 2)
      await group.prepare(request)
      XCTAssertEqual(group.items.map(\.id), ["p9", "p8"])
      for _ in 0..<5 where group.nextOffset != nil { await group.more() }
      let expected = sort == .newest
        ? ["p9", "p8", "p6", "p5", "p4", "p3", "p1"]
        : ["p9", "p8", "p5", "p6", "p4", "p3", "p1"]
      XCTAssertEqual(group.items.map(\.id), expected)
      XCTAssertNil(group.nextOffset)
      XCTAssertEqual(group.total, 7)
    }
    let calls = await http.requests.count
    XCTAssertEqual(calls, 8)
  }

  func testPhotoSortUsesInstantsAcrossTimeZonesAndBreaksTiesByName() async throws {
    let camera = MediaLibrary(id: "camera", title: "Camera", section: .photos)
    let scans = MediaLibrary(id: "scans", title: "Scans", section: .photos)
    let http = ScriptedHTTP { request in
      let fields = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
      let first = fields.contains(.init(name: "ParentId", value: "camera"))
      let date = first ? "2026-04-01T01:00:00+01:00" : "2026-04-01T00:00:00.2000000Z"
      let row = ["Id": first ? "b" : "a", "Name": first ? "Apple" : "Pear", "Type": "Photo",
        "DateCreated": date, "PremiereDate": first ? date : "2026-04-01T00:00:00Z"]
      let page: [String: Any] = ["Items": [row], "StartIndex": 0, "TotalRecordCount": 1]
      return HTTPReply(data: try! JSONSerialization.data(withJSONObject: page), status: 200)
    }
    let feed = MediaBrowser(section: .photos, service: try client(http))
    feed.connect(camera)
    await feed.prepare(MediaQuery(library: camera, sources: [camera, scans], sort: .newest))
    XCTAssertEqual(feed.items.map(\.id), ["a", "b"])
    await feed.prepare(MediaQuery(library: camera, sources: [camera, scans], sort: .released))
    XCTAssertEqual(feed.items.map(\.id), ["b", "a"])
  }

  func testFirstPageAndRefreshFailuresOfferReloadEvenWithRetainedItems() async throws {
    let http = ScriptedHTTP([
      (200, views), (503, [:]), (200, page(["a"], total: 2)), (503, [:]), (200, page(["b"])),
    ])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let browser = space.library
    let query = try XCTUnwrap(space.request(for: .library))
    await browser.prepare(query)
    guard case .retryFirst = browser.pageAction else { return XCTFail("Missing first-page retry") }
    XCTAssertTrue(browser.items.isEmpty)
    await browser.retry()
    XCTAssertEqual(browser.pageAction, .loadMore(1))
    await browser.reload(query)
    guard case .retryFirst = browser.pageAction else { return XCTFail("Missing refresh retry") }
    XCTAssertEqual(browser.items.map(\.id), ["a"])
    await browser.retry()
    XCTAssertEqual(browser.items.map(\.id), ["b"])
    XCTAssertNil(browser.pageAction)
  }

  func testRetryAfterGroupPagingFailureKeepsLoadedItems() async throws {
    let http = ScriptedHTTP([(200, views), (200, page(["a"], total: 2)), (503, [:]),
      (200, page(["b"], start: 1))])
    let space = MediaSpace(section: .movies, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    let group = space.groupBrowser(for: root)
    await group.prepare(MediaQuery(library: root, limit: 1))
    XCTAssertEqual(group.pageAction, .loadMore(1))
    let pageTask = await hold("Items", on: http) { await group.more() }
    XCTAssertEqual(group.pageAction, .loadMore(1), "Keep the lazy task alive during the fetch")
    await http.release()
    await pageTask.value
    guard case .retryMore = group.pageAction else { return XCTFail("Missing next-page retry") }
    XCTAssertEqual(group.items.map(\.id), ["a"])
    await group.retry()
    XCTAssertEqual(group.items.map(\.id), ["a", "b"])
    XCTAssertNil(group.nextOffset)
    XCTAssertNil(group.pageAction)
  }

  func testUnrelatedRootRemovalKeepsTheOpenFolderConnectedButDropsCombinedResults() async throws {
    let both: [String: Any] = ["Items": ["pics", "scans"].map {
      ["Type": "UserView", "Name": $0 == "pics" ? "Photos" : "Scans", "CollectionType": "homevideos", "Id": $0]
    }]
    func photos(_ name: String) -> [String: Any] {
      ["Items": [["Type": "Photo", "Name": name, "Id": name]], "TotalRecordCount": 1]
    }
    let http = ScriptedHTTP([
      (200, both), (200, photos("before")), (200, photos("removed")),
      (200, photos("a")), (200, photos("b")), (200, views), (200, photos("after")),
      (200, photos("only-current")),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    let folder = space.groupBrowser(for: root)
    let request = MediaQuery(library: root, folder: .root(root))
    await folder.prepare(request)
    let other = try XCTUnwrap(space.libraries.last)
    let removed = space.groupBrowser(for: other)
    await removed.prepare(MediaQuery(library: other))
    let combined = space.groupBrowser(for: root)
    await combined.prepare(try XCTUnwrap(space.request(for: .library)))
    XCTAssertEqual(removed.items.map(\.id), ["removed"])
    XCTAssertEqual(removed.photos.images, removed.items)
    XCTAssertEqual(Set(combined.items.map(\.id)), ["a", "b"])
    XCTAssertEqual(combined.photos.images, combined.items)
    let prior = try XCTUnwrap(space.request(for: .library))
    await space.library.prepare(prior)
    XCTAssertEqual(space.library.photos.images, combined.photos.images)
    space.editFilters(in: root, on: .search) { $0.favorites = true }
    XCTAssertEqual(space.request(for: .search)?.sources.count, 2)
    let old = folder.refreshToken
    await space.open(refresh: true)
    XCTAssertEqual(space.libraries, [root])
    for browser in [removed, combined, space.library] {
      XCTAssertNil(browser.query)
      XCTAssertTrue(browser.items.isEmpty)
      XCTAssertTrue(browser.photos.images.isEmpty)
    }
    XCTAssertNotEqual(folder.refreshToken, old)
    XCTAssertEqual(folder.items.map(\.id), ["before"])
    await folder.prepare(request)
    XCTAssertEqual(folder.items.map(\.id), ["after"])
    XCTAssertTrue(space.acrossPhotos(prior).sources.isEmpty)
    let search = try XCTUnwrap(space.request(for: .search))
    XCTAssertTrue(search.sources.isEmpty)
    await space.search.prepare(search)
    let reads = await http.requests.suffix(2).map(query)
    XCTAssertEqual(reads.compactMap { $0["ParentId"] }, ["pics", "pics"])
  }

  func testPhotoLibrariesCombineEveryTabButKeepFoldersAndEditsScoped() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    let library = try XCTUnwrap(space.request(for: .library))
    XCTAssertEqual(library.sources.count, 2)
    XCTAssertFalse(space.homeShelves.contains(.newest))
    for shelf in [MediaShelf.rediscover, .favorites] {
      let home = try XCTUnwrap(space.homeQuery(shelf))
      XCTAssertEqual(home.sources.count, 2)
      await space.shelves[shelf]?.prepare(home)
    }
    XCTAssertEqual(Set(space.homeRows(.rediscover).map(\.id)), ["sunrise", "print", "light", "sea"])
    XCTAssertEqual(space.homeRows(.favorites).map(\.id), ["light"])
    await space.loadIndex()
    XCTAssertEqual(space.index?.years, [2025, 2024, 2023, 1998])
    space.searchText = "print"
    await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
    XCTAssertEqual(space.search.items.map(\.id), ["print"])
    let scan = try XCTUnwrap(space.search.items.first)
    XCTAssertEqual(scan.libraryID, "scans")
    await space.toggle(.favorite, on: scan)
    XCTAssertTrue(space.has(.favorite, on: scan))
    let root = try XCTUnwrap(space.libraries.last)
    let scoped = space.acrossPhotos(MediaQuery(library: root, folder: .root(root), sort: .newest))
    XCTAssertTrue(scoped.sources.isEmpty)
    let group = space.groupBrowser(for: root)
    await group.prepare(scoped)
    XCTAssertEqual(group.items.map(\.id), ["print"])
    var request = library
    request.limit = 1
    let feed = space.library
    await feed.prepare(request)
    XCTAssertEqual(feed.items.map(\.id), ["sea", "print"])
    let page = try XCTUnwrap(feed.pendingPhotoPage(near: "sea"))
    XCTAssertEqual(feed.pendingPhotoPage(near: "print"), page)
    await feed.more()
    XCTAssertNotEqual(feed.pendingPhotoPage(near: "print"), page)
    await feed.more()
    XCTAssertEqual(feed.items.map(\.id), ["sea", "print", "light", "sunrise"])
    XCTAssertNil(feed.nextOffset)
    XCTAssertNil(feed.pendingPhotoPage(near: "sunrise"))
  }

  func testPhotoFolderSearchAndPinningAcrossLibrariesAndRelaunch() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let access = await self.access(storage, account: account)
    let space = MediaSpace(section: .photos, service: fixture, access: access)
    await space.open()
    await space.loadFolders()
    let tree = try XCTUnwrap(space.folders)
    let roots = try await tree.matching("scans", in: space.libraries)
    XCTAssertEqual(roots.map(\.id), ["scans"])
    let matches = try await tree.matching("coast", in: space.libraries)
    XCTAssertEqual(Set(matches.map(\.id)), ["shore", "scan-coast"])
    let coast = try XCTUnwrap(matches.first { $0.id == "shore" })
    XCTAssertEqual(tree.path(to: coast), "Camera roll › Trips")
    await space.togglePin(try XCTUnwrap(roots.first))
    await space.togglePin(coast)
    let restored = MediaSpace(section: .photos, service: fixture, access: access)
    await restored.open()
    await restored.loadFolders()
    XCTAssertEqual(restored.pinnedFolders.map(\.id), ["shore", "scans"])
    await restored.togglePin(coast)
    XCTAssertEqual(restored.pinnedFolders.map(\.id), ["scans"])
    XCTAssertTrue(tree.pinned(["gone"], in: restored.libraries).isEmpty)
  }

  func testPhotoSearchResolvesSameNamedFoldersAndKeepsTheResults() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    await space.loadFolders()
    space.searchText = "r"
    let request = try XCTUnwrap(space.request(for: .search))
    await space.search.prepare(request)
    let results = space.search.items
    let scan = try XCTUnwrap(space.search.photos.image("print"))
    let photo = try XCTUnwrap(space.search.photos.image("sea"))
    space.searchAnchor = scan.id
    let folder = try XCTUnwrap(space.folder(containing: scan, from: space.search, on: .search))
    let coast = try XCTUnwrap(space.folder(containing: photo, from: space.search, on: .search))
    XCTAssertEqual(folder.name, coast.name)
    XCTAssertEqual(folder.id, "scan-coast")
    XCTAssertEqual(coast.id, "shore")
    XCTAssertEqual(folder.library.id, "scans")
    XCTAssertNil(space.folders?.folder(id: coast.id, in: folder.library))
    let feed = space.groupBrowser(for: folder.library)
    await feed.prepare(MediaQuery(library: folder.library, folder: folder, sort: .newest))
    XCTAssertEqual(feed.items.map(\.id), [scan.id])
    XCTAssertEqual(space.selected, coast.library)
    XCTAssertEqual(space.search.items, results)
    XCTAssertEqual(space.searchAnchor, scan.id)
    XCTAssertEqual(space.request(for: .search), request)
    space.searchText = "Morning"
    XCTAssertNil(space.folder(containing: scan, from: space.search, on: .search))
    space.select(folder.library)
    XCTAssertTrue(feed.items.isEmpty)
    XCTAssertNil(space.folder(containing: scan, from: space.search, on: .search))
  }

  func testPhotoFolderUsesLoadedHomeLibraryAndFavoriteResultsOnly() async throws {
    let row: [String: Any] = ["Id": "sea", "Type": "Photo", "ParentId": "coast",
      "UserData": ["IsFavorite": true]]
    let page = ["Items": [row]]
    let folders = ["Items": [["Id": "coast", "Name": "Coast", "Type": "Folder", "ParentId": "pics"]]]
    let http = ScriptedHTTP([
      (200, views), (200, page), (200, folders), (200, page), (200, page), (200, page), (200, page),
      (200, views), (503, [:]),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    let request = try XCTUnwrap(space.request(for: .library))
    await space.library.prepare(request)
    let photo = try XCTUnwrap(space.library.photos.image("sea"))
    XCTAssertNil(space.folder(containing: photo, from: space.library, on: .library))
    await space.loadFolders()
    let coast = try XCTUnwrap(space.folder(containing: photo, from: space.library, on: .library))
    XCTAssertEqual(coast.name, "Coast")
    XCTAssertNil(space.folder(containing: photo, from: space.library, on: .home))
    space.editFilters(in: request.library, on: .library) { $0.favorites = true }
    XCTAssertNil(space.folder(containing: photo, from: space.library, on: .library))

    for shelf in [MediaShelf.rediscover, .favorites] {
      let feed = try XCTUnwrap(space.shelves[shelf])
      await feed.prepare(try XCTUnwrap(space.homeQuery(shelf)))
      XCTAssertEqual(space.folder(containing: photo, from: feed, on: .home), coast)
      XCTAssertNil(space.folder(containing: photo, from: feed, on: .search))
    }
    let favorites = MediaQuery(library: request.library, sort: .newest, favorites: true)
    let group = space.groupBrowser(for: request.library)
    await group.prepare(favorites)
    XCTAssertEqual(space.folder(containing: photo, from: group, on: .home, group: favorites), coast)
    XCTAssertNil(space.folder(containing: photo, from: group, on: .home, group: request))
    XCTAssertNil(space.folder(containing: photo, from: group, on: .library, group: favorites))
    let detail = MediaQuery(library: coast.library, folder: coast, sort: .newest)
    let opened = space.groupBrowser(for: coast.library)
    await opened.prepare(detail)
    XCTAssertEqual(opened.photos.image("sea"), photo)
    XCTAssertNil(space.folder(containing: photo, from: opened, on: .home, group: detail))
    await space.open(refresh: true)
    let refresh = await hold("Items", on: http) { await space.loadFolders() }
    XCTAssertEqual(space.folders?.entries.first, coast)
    XCTAssertNil(space.folder(containing: photo, from: group, on: .home, group: favorites))
    await http.release()
    await refresh.value
    XCTAssertTrue(space.folderError)
    XCTAssertNil(space.folder(containing: photo, from: group, on: .home, group: favorites))
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.count, 9)
    let fields = calls.filter { $0["EnableUserData"] == "true" }.compactMap { $0["Fields"] }
    XCTAssertEqual(fields.map { $0.split(separator: ",").contains("ParentId") }, [true, true, true, true, false])
  }

  func testPhotoSearchUsesExistingReadsForParentsAndRejectsUnknownOrRevokedFolders() async throws {
    let rows = [
      ["Id": "sea", "Type": "Photo", "ParentId": "coast"],
      ["Id": "sky", "Type": "Photo", "ParentId": "pics"],
      ["Id": "missing", "Type": "Photo"],
      ["Id": "orphan", "Type": "Photo", "ParentId": "gone"],
      ["Id": "invalid", "Type": "Photo", "ParentId": "/path/coast"],
      ["Id": "video", "Type": "Video", "ParentId": "coast"],
    ]
    let http = ScriptedHTTP([
      (200, views), (200, ["Items": rows]), (503, [:]),
      (200, ["Items": [["Id": "coast", "Type": "PhotoAlbum", "ParentId": "pics", "Name": "Coast"]]]),
      (200, ["Items": [rows[0]]]), (403, [:]),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    space.searchText = "water"
    let request = try XCTUnwrap(space.request(for: .search))
    await space.search.prepare(request)
    let photo = try XCTUnwrap(space.search.photos.image("sea"))
    await space.loadFolders()
    XCTAssertTrue(space.folderError)
    XCTAssertNil(space.folder(containing: photo, from: space.search, on: .search))
    await space.loadFolders()
    let folder = try XCTUnwrap(space.folder(containing: photo, from: space.search, on: .search))
    XCTAssertEqual(folder.id, "coast")
    XCTAssertEqual(space.search.items.compactMap { space.folder(containing: $0, from: space.search, on: .search)?.id },
      ["coast", "pics"])
    XCTAssertNil(space.search.photos.image("invalid")?.photoInfo?.parentID)
    let detail = MediaQuery(library: folder.library, folder: folder, sort: .newest)
    let first = space.groupBrowser(for: folder.library)
    await first.prepare(detail)
    await space.search.prepare(request)
    await space.loadFolders()
    let second = space.groupBrowser(for: folder.library)
    await second.prepare(detail)
    XCTAssertEqual(second.items.map(\.id), [photo.id])
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["ParentId"] }, ["pics", "pics", "pics", "coast"])
    XCTAssertEqual(calls.compactMap { $0["SearchTerm"] }, ["water"])
    XCTAssertTrue(try XCTUnwrap(calls[1]["Fields"]).split(separator: ",").contains("ParentId"))
    XCTAssertFalse(try XCTUnwrap(calls.last?["Fields"]).contains("ParentId"))
    await second.reload(detail)
    XCTAssertNil(space.folder(containing: photo, from: space.search, on: .search))
    XCTAssertFalse(space.libraries.contains(detail.library))
    XCTAssertTrue(space.search.items.isEmpty)
    XCTAssertTrue(first.items.isEmpty)
    XCTAssertNil(space.folders)
  }

  func testPhotoSearchCannotUseALateFolderTreeAfterAccessEnds() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, ["Items": [["Id": "sea", "Type": "Photo", "ParentId": "coast"]]]),
      (200, ["Items": [["Id": "coast", "Type": "Folder", "Name": "Coast", "ParentId": "pics"]]]),
      (403, [:]),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    space.searchText = "sea"
    await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
    let photo = try XCTUnwrap(space.search.photos.image("sea"))
    let pending = await hold("Items", on: http) { await space.loadFolders() }
    await space.open(refresh: true)
    await http.release()
    await pending.value
    XCTAssertNil(space.folders)
    XCTAssertTrue(space.libraries.isEmpty)
    XCTAssertNil(space.folder(containing: photo, from: space.search, on: .search))
  }

  func testPhotoImportKeepsOriginalsAndSkipsIdenticalRetries() async throws {
    let fm = FileManager.default
    let base = temporaryFixtureURL()
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    let folder = PickedFolder(base)
    let target = try await folder.makeFolder(named: "Coast")
    let source = base.appending(component: "photo.jpg")
    try Data([1, 2]).write(to: source)
    let first = try await folder.importFile(source, subfolder: "Coast")
    let again = try await folder.importFile(source, subfolder: "Coast")
    XCTAssertEqual(first, .copied)
    XCTAssertEqual(again, .duplicate)
    try Data([3, 4]).write(to: source)
    let collision = try await folder.importFile(source, subfolder: "Coast")
    XCTAssertEqual(collision, .copied)
    XCTAssertEqual(try Data(contentsOf: target.appending(component: "photo.jpg")), Data([1, 2]))
    XCTAssertEqual(try Data(contentsOf: target.appending(component: "photo (2).jpg")), Data([3, 4]))
    XCTAssertEqual(try Data(contentsOf: source), Data([3, 4]))
    XCTAssertEqual(try fm.contentsOfDirectory(atPath: target.path).count, 2)
  }

  func testPhotoImportRejectsTraversalLinksAndCancellation() async throws {
    for name in ["", ".", "..", "A/B", "A\\B", "a:b", ".hidden", "trip ", "x\nz"] {
      XCTAssertFalse(PickedFolder.validName(name))
    }
    let fm = FileManager.default
    let base = temporaryFixtureURL()
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    let folder = PickedFolder(base)
    let source = base.appending(component: "photo.jpg")
    try Data([1]).write(to: source)
    let target = try await folder.makeFolder(named: "Album")
    try fm.createSymbolicLink(at: base.appending(component: "Link"), withDestinationURL: target)
    for name in ["../Album", "Link"] {
      do {
        _ = try await folder.importFile(source, subfolder: name)
        XCTFail("Refuse indirect destinations")
      } catch is CocoaError {}
    }
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await folder.importFile(source, subfolder: "Album")
    }
    do {
      _ = try await cancelled.value
      XCTFail("Cancelled copy succeeded")
    } catch is CancellationError {}
    XCTAssertTrue(try fm.contentsOfDirectory(atPath: target.path).isEmpty)
  }

  func testScopedYearsFallbackAndPhotoFolderHierarchyUseStockEndpoints() async throws {
    let folders = [
      ["Id": "parent", "Name": "Trips", "ParentId": "pics", "Type": "Folder"],
      ["Id": "child", "Name": "Coast", "ParentId": "parent", "Type": "PhotoAlbum"],
    ]
    let http = ScriptedHTTP([
      (200, views), (200, ["Genres": []]), (200, ["Years": [1971, 2021]]),
      (200, ["Items": folders]),
      (200, ["Items": [["Id": "abc", "Name": "View", "Type": "Photo"]]]),
    ])
    let space = MediaSpace(section: .photos, service: try client(http))
    await space.open()
    await space.loadIndex()
    XCTAssertEqual(space.index?.years, [2021, 1971])
    await space.loadFolders()
    let tree = try XCTUnwrap(space.folders)
    XCTAssertEqual(tree.children(of: "pics").map(\.id), ["parent"])
    let folder = try XCTUnwrap(tree.children(of: "parent").first)
    XCTAssertEqual(tree.path(to: folder), "Photos › Trips")
    var query = try XCTUnwrap(space.libraryOptions)
    query.folder = folder
    await space.library.prepare(query)
    XCTAssertEqual(space.library.items.first?.libraryID, "pics")
    let requests = await http.requests
    XCTAssertEqual(
      requests.compactMap { $0.url?.lastPathComponent },
      ["UserViews", "Filters", "Filters2", "Items", "Items"])
    let url = try XCTUnwrap(requests.last?.url)
    let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    XCTAssertEqual(params?.first { $0.name == "ParentId" }?.value, "child")
  }

  func testPhotoPullSeparatesDetailsFromDismissalAndCancelsSmallOrReversedDrags() {
    XCTAssertEqual(PhotoPull.resolve(distance: 38, velocity: 0, showingDetails: false), .stay)
    XCTAssertEqual(PhotoPull.resolve(distance: 8, velocity: 1_500, showingDetails: false), .stay)
    XCTAssertEqual(PhotoPull.resolve(distance: 110, velocity: -500, showingDetails: false), .stay)
    XCTAssertEqual(PhotoPull.resolve(distance: 38, velocity: 800, showingDetails: false), .dismiss)
    XCTAssertEqual(PhotoPull.resolve(distance: 160, velocity: 0, showingDetails: false), .dismiss)
    XCTAssertEqual(PhotoPull.resolve(distance: 160, velocity: 0, showingDetails: true), .hideDetails)
    XCTAssertEqual(PhotoPull.resolve(distance: -80, velocity: 0, showingDetails: true), .stay)
    XCTAssertEqual(PhotoPull.resolve(distance: -80, velocity: 0, showingDetails: false), .showDetails)
    XCTAssertEqual(PhotoPull.resolve(distance: -32, velocity: -500, showingDetails: false), .showDetails)
  }

  func testMovieClearPreservesServerResumeAndWatchedStateAcrossRefreshAndRestore() async throws {
    let roots = try JSONSerialization.data(withJSONObject: views)
    for watched in [false, true] {
      let user: [String: Any] = [
        "PlaybackPositionTicks": 150_000_000, "Played": watched, "LastPlayedDate": "2019-12-01T00:00:00Z",
      ]
      let row: [String: Any] = [
        "Id": "tide", "Name": "The Turning Tide", "Type": "Movie", "RunTimeTicks": 900_000_000,
        "UserData": user,
      ]
      let result: [String: Any] = ["Items": [row], "TotalRecordCount": 1]
      let page = try JSONSerialization.data(withJSONObject: result)
      let http = ScriptedHTTP { request in
        HTTPReply(data: request.url?.lastPathComponent == "UserViews" ? roots : page, status: 200)
      }
      let root = temporaryFixtureURL()
      let storage = try LibraryStorage(directory: root)
      let owner = await access(storage)
      let space = MediaSpace(section: .movies, service: try client(http), access: owner)

      @MainActor func loadHome(_ space: MediaSpace, refresh: Bool = false) async {
        await space.open(refresh: refresh)
        await space.loadPlaces(space.access)
        for shelf in [MediaShelf.local, .resume, .newest] {
          if let request = space.homeQuery(shelf) { await space.shelves[shelf]?.prepare(request) }
        }
      }
      @MainActor func check(_ space: MediaSpace, position: Double) async throws {
        let access = try XCTUnwrap(space.access)
        let movie = try XCTUnwrap(space.shelves[.resume]?.items.first)
        XCTAssertEqual(movie.kind, .movie)
        XCTAssertEqual(movie.resume, 15)
        XCTAssertEqual(movie.played, watched)
        XCTAssertEqual(space.has(.played, on: movie), watched)
        let saved = try await access.storage.mediaPlaces(in: "films", access: access)
        let resolved = try await access.storage.resumePosition(movie, access: access)
        XCTAssertEqual(saved.map(\.position), [position])
        XCTAssertEqual(resolved, position)
        XCTAssertEqual(space.localPlace(for: movie)?.position, position)
        XCTAssertEqual(space.homeRows(.local).map(\.id), position > 0 ? ["tide"] : [])
        XCTAssertTrue(space.homeRows(.resume).isEmpty)
        XCTAssertEqual(space.homeRows(.newest).map(\.id), position > 0 ? [] : ["tide"])
      }

      try await storage.saveMediaPosition(42, item: "tide", library: "films", access: owner)
      await loadHome(space)
      try await check(space, position: 42)
      let movie = try XCTUnwrap(space.homeRows(.local).first)
      try await storage.saveMediaPosition(0, item: movie.id, library: movie.libraryID, access: owner)
      space.setLocalPosition(0, for: movie)
      try await check(space, position: 0)
      await loadHome(space, refresh: true)
      try await check(space, position: 0)
      let next = await access(try LibraryStorage(directory: root))
      let restored = MediaSpace(section: .movies, service: try client(http), access: next)
      await loadHome(restored)
      try await check(restored, position: 0)
      let requests = await http.requests
      XCTAssertTrue(requests.allSatisfy { $0.httpMethod == "GET" })
      XCTAssertEqual(requests.filter { query($0)["Filters"] == "IsResumable" }.count, 3)
    }
  }

  func testRemovingProgressSuppressesServerResumeWithoutMarkingWatched() async throws {
    let space = MediaSpace(
      section: .books, service: FixtureCatalog(source: URL(fileURLWithPath: "/fixture")))
    await space.open()
    let request = try XCTUnwrap(space.homeQuery(.resume))
    await space.shelves[.resume]?.prepare(request)
    let title = try XCTUnwrap(space.homeRows(.resume).first)
    space.configure(MediaQuery(library: request.library, bookTab: .reading), on: .library)
    XCTAssertEqual(space.request(for: .library)?.selection, [title.id])
    space.setLocalPosition(0, for: title)
    XCTAssertEqual(space.request(for: .library)?.selection, [])
    await space.loadReading()
    XCTAssertEqual(space.request(for: .library)?.selection, [])
    XCTAssertTrue(space.homeRows(.resume).isEmpty)
    XCTAssertNil(space.homeQuery(.local))
    XCTAssertFalse(space.has(.played, on: title))
  }

  func testReadingReconcilesAClearWhileTheSecondRemotePageIsPending() async throws {
    func page(_ id: String) -> [String: Any] {
      ["Items": [["Id": id, "Type": "AudioBook", "Name": id]], "TotalRecordCount": 2]
    }
    let http = ScriptedHTTP([(200, views), (200, page("first")), (200, page("second"))])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    await http.holdNext("Items", at: 1)
    let reading = Task { await space.loadReading() }
    try await waitForCatalogHold(attempts: 500) { await http.waiting }
    let first = LibraryMedia(id: "first", title: "First", kind: .audioBook, libraryID: root.id)
    await space.clearBookProgress(first)
    await http.release()
    await reading.value
    XCTAssertFalse(space.readingFailed)
    XCTAssertEqual(space.request(for: .library)?.selection, ["second"])
    space.setLocalPosition(40, for: first)
    XCTAssertEqual(space.request(for: .library)?.selection, ["first", "second"])
  }

  func testRestoringLocalClearsAfterRemoteReadingKeepsOnlyNewerServerProgress() async throws {
    func entry(_ id: String, _ date: String) -> [String: Any] {
      ["Id": id, "Type": "AudioBook", "Name": id,
        "UserData": ["PlaybackPositionTicks": 95_000_000, "LastPlayedDate": date]]
    }
    let items = [entry("old", "2019-12-01T00:00:00Z"), entry("new", "2099-12-01T00:00:00Z")]
    let http = ScriptedHTTP([(200, views), (200, ["Items": items, "TotalRecordCount": 2])])
    let store = LibraryStorage()
    let owner = await access(store)
    let space = MediaSpace(section: .books, service: try client(http), access: owner)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    for id in ["old", "new"] {
      try await store.saveMediaPosition(0, item: id, library: root.id, audiobook: true, access: owner)
    }
    await space.loadReading()
    XCTAssertEqual(space.request(for: .library)?.selection, ["old", "new"])
    await space.loadPlaces(owner, sync: false)
    XCTAssertEqual(space.request(for: .library)?.selection, ["new"])
    let count = await http.requests.count
    XCTAssertEqual(count, 2)
  }

  func testProfileMenuOnlyDisambiguatesNamesakes() throws {
    let primary = Connection(
      server: try ServerAddress("https://example.invalid/library"), userID: "a", username: "Demo")
    let other = Connection(
      server: try ServerAddress("https://other.invalid/library"), userID: "b", username: "Demo")
    XCTAssertNil(primary.menuDetail(in: [primary]))
    XCTAssertEqual(primary.menuDetail(in: [primary, other]), "example.invalid")
  }
}
extension MediaCatalogTests {
  func testLocalShelfOmitsSupersededAudiobookProgress() async throws {
    let reply: [String: Any] = [
      "Items": [
        ["Id": "coast", "Type": "Book", "Name": "Coast", "Container": "pdf"] as [String: Any],
        [
          "Id": "audio", "Type": "AudioBook", "Name": "Audio", "RunTimeTicks": 2_500_000_000,
          "UserData": [
            "LastPlayedDate": "2099-12-25T12:00:00Z", "PlaybackPositionTicks": 230_000_000,
          ] as [String: Any],
        ] as [String: Any],
      ], "TotalRecordCount": 2, "StartIndex": 0,
    ]
    let api = ScriptedHTTP([(200, views), (200, reply)])
    let space = MediaSpace(section: .books, service: try client(api))
    await space.open()
    space.setLocalPosition(
      10, for: .init(id: "audio", title: "Audio", kind: .audioBook, libraryID: "shelf"))
    space.setLocalPosition(
      41, for: .init(id: "coast", title: "Coast", kind: .book, libraryID: "shelf"), pageCount: 180)
    let feed = try XCTUnwrap(space.shelves[.local])
    await feed.prepare(try XCTUnwrap(space.homeQuery(.local)))
    XCTAssertEqual(feed.items.count, 2)
    XCTAssertEqual(space.homeRows(.local).map(\.id), ["coast"])
    XCTAssertFalse(feed.items.allSatisfy { $0.kind == .book })
    XCTAssertTrue(space.homeRows(.local).allSatisfy { $0.kind == .book })
  }

  func testBooksInProgressTakePriorityOverLastPage() async throws {
    let root = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let ongoing = MediaPlace(id: "coast", position: 41, pageCount: 180)
    let done = (0..<12).map { MediaPlace(id: "end\($0)", position: 179, pageCount: 180) }
    let request = try XCTUnwrap(MediaShelf.local.request(in: root, places: done + [ongoing]))
    let ids = try XCTUnwrap(request.selection)
    XCTAssertEqual(request.limit, 12)
    XCTAssertEqual(ids.count, 13)
    XCTAssertEqual(ids.first, ongoing.id)
    XCTAssertTrue(done.allSatisfy { $0.bookProgress?.fraction == 1 })
  }

  func testOneHundredFilmsDoNotEvictReadingPosition() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "c", count: 64)
    let access = await self.access(storage, account: account)
    let book = LibraryMedia(id: "coast", title: "Coast", kind: .book, libraryID: "shelf")
    try await storage.saveMediaPosition(
      41, item: book.id, library: book.libraryID, pageCount: 180, access: access)
    for n in 1...99 {
      try await storage.saveMediaPosition(60, item: "film\(n)", library: "films", access: access)
    }
    let before = try await storage.restoreBookPage(book, pageCount: 180, access: access)
    XCTAssertEqual(before, 41)
    try await storage.saveMediaPosition(60, item: "film100", library: "films", access: access)
    let after = try await storage.restoreBookPage(book, pageCount: 180, access: access)
    XCTAssertEqual(after, 41)
  }
}

extension MediaCatalogTests {
  func testReadingListPersistsExclusivelyByAccountAndLibraryAndCanBeErased() async throws {
    let storage = LibraryStorage()
    func access(_ letter: String) async -> CatalogSnapshotAccess {
      let account = String(repeating: letter, count: 64)
      return await self.access(storage, account: account)
    }
    let owner = await access("e")
    let catalog = FixtureCatalog(source: URL(fileURLWithPath: "/invented"))
    let space = MediaSpace(section: .books, service: catalog, access: owner)
    await space.open()
    let book = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, libraryID: "demo")
    await space.toggleBook(book, in: .wanted)
    let wanted = try XCTUnwrap(space.homeQuery(.wanted))
    XCTAssertEqual(wanted.ids, ["coast"])
    let second = await access("f")
    let differentAccount = try await storage.bookLists(in: "demo", access: second)
    let differentLibrary = try await storage.bookLists(in: "other", access: owner)
    XCTAssertEqual(differentLibrary, BookLists())
    XCTAssertEqual(differentAccount, BookLists())
    let restored = MediaSpace(section: .books, service: catalog, access: owner)
    await restored.open()
    await restored.loadPlaces(owner)
    XCTAssertEqual(restored.bookLists.wanted, ["coast"])
    restored.setLocalPosition(1, for: book, pageCount: 3)
    await restored.toggleBook(book, in: .finished)
    XCTAssertNil(restored.homeQuery(.wanted))
    XCTAssertNil(restored.homeQuery(.local))
    XCTAssertEqual(restored.homeQuery(.finished)?.ids, ["coast"])
    XCTAssertFalse(restored.has(.favorite, on: book))
    await restored.toggleBook(book, in: .finished)
    XCTAssertEqual(restored.homeQuery(.local)?.ids, ["coast"])
    await restored.toggleBook(book, in: .wanted)
    try await storage.retire(account: owner.account, erase: true)
    do {
      _ = try await storage.toggleBook(book, in: .finished, access: owner)
      XCTFail("A retired session should not change another session’s books")
    } catch is CancellationError {}
    let empty = try await storage.bookLists(in: "demo", access: await access("e"))
    XCTAssertEqual(empty, BookLists())
  }

  func testRemovingBookSearchCreditRestoresTitlesByOtherAuthors() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/invented"), singleLibrary: true)
    let space = MediaSpace(section: .books, service: fixture)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    await space.loadBookDirectory()
    let author = BookCredit(role: .author, name: "A. Rowan")
    space.configure(MediaQuery(library: root, credit: author), on: .search)
    await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
    XCTAssertEqual(Set(space.search.items.map(\.id)), ["coast", "fieldwork"])

    space.editFilters(in: root, on: .search) { $0.credit = nil }
    space.searchText = "Signal"
    let query = try XCTUnwrap(space.request(for: .search))
    XCTAssertNil(query.selection)
    await space.search.prepare(query)
    XCTAssertEqual(space.search.items.map(\.id), ["signal"])
  }

  func testReadingAndCreditFiltersIntersectInTheRegularLibrary() async throws {
    let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/invented"), singleLibrary: true)
    let space = MediaSpace(section: .books, service: fixture)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    XCTAssertNil(space.bookDirectory)
    await space.loadReading()
    await space.loadBookDirectory()
    let directory = try XCTUnwrap(space.bookDirectory)
    let series = BookCredit(role: .series, name: "Coastlines")
    XCTAssertEqual(directory.ids(for: series), ["coast", "crossings"])
    XCTAssertEqual(Set(directory.ids(for: BookCredit(role: .narrator, name: "K. Avery"))), ["sound", "crossings"])
    let author = BookCredit(role: .author, name: "A. Rowan")
    XCTAssertEqual(Set(directory.ids(for: author)), ["coast", "fieldwork"])
    func results(_ tab: BookTab, credit: BookCredit? = nil) async throws -> [String] {
      space.configure(MediaQuery(library: root, bookTab: tab, credit: credit), on: .library)
      let query = try XCTUnwrap(space.request(for: .library))
      await space.library.prepare(query)
      return space.library.items.map(\.id)
    }
    let reading = try await results(.reading)
    XCTAssertEqual(reading, ["sound"])
    let recordings = try await results(.audio, credit: series)
    XCTAssertEqual(recordings, ["crossings"])
    let coast = LibraryMedia(id: "coast", title: "Coast", kind: .book, libraryID: "demo")
    await space.toggleBook(coast, in: .wanted)
    let row = try await results(.wanted, credit: author)
    XCTAssertEqual(row, ["coast"])
    let finished = try await results(.finished)
    XCTAssertEqual(finished, [])
    let sorted = try await results(.all, credit: series)
    XCTAssertEqual(sorted, ["coast", "crossings"])
    await space.open(refresh: true)
    XCTAssertNil(space.bookDirectory)
  }

  func testChapterMetadataIsNormalizedAndDirectoryIsLoadedOnce() async throws {
    let title: [String: Any] = [
      "Type": "AudioBook", "Name": "Wave", "Id": "wave", "RunTimeTicks": 140_000_000,
      "People": [["Name": "Cora", "Type": "Author"], ["Name": "Lin", "Role": "Narrator"]],
      "Tags": ["Series: New tides"], "IndexNumber": 3,
      "Chapters": [
        ["StartPositionTicks": 70_000_000, "Name": "Sea"],
        ["StartPositionTicks": 0, "Name": ""],
        ["StartPositionTicks": 0, "Name": "Repeat"],
        ["StartPositionTicks": 140_000_000, "Name": "End"],
        ["StartPositionTicks": -30, "Name": "Broken"],
      ]
    ]
    let page: [String: Any] = ["Items": [title], "TotalRecordCount": 1]
    let api = ScriptedHTTP([(200, views), (200, page), (200, page)])
    let space = MediaSpace(section: .books, service: try client(api))
    await space.open()
    let library = try XCTUnwrap(space.selected)
    var cursor = SelectedBooks()
    let empty = try await cursor.load([], matching: MediaQuery(library: library), offset: 0, from: space.service)
    XCTAssertTrue(empty.items.isEmpty)
    await space.library.prepare(MediaQuery(library: library))
    let item = try XCTUnwrap(space.library.items.first)
    XCTAssertEqual(item.authors, ["Cora"])
    XCTAssertEqual(item.narrators, ["Lin"])
    XCTAssertEqual(item.series, "New tides")
    XCTAssertEqual(item.volume, 3)
    XCTAssertEqual(item.chapters.map(\.title), ["Chapter 1", "Sea"])
    XCTAssertEqual(item.chapters.ending(after: 6.5, duration: item.duration), 7)
    XCTAssertEqual(item.chapters.ending(after: 7, duration: item.duration), 14)
    await space.loadBookDirectory()
    await space.loadBookDirectory()
    let calls = await api.requests
    XCTAssertEqual(calls.count, 3)
    let fields = calls.last?.url?.absoluteString ?? ""
    XCTAssertTrue(fields.contains("People"))
    XCTAssertTrue(fields.contains("EnableImages=false"))
    XCTAssertFalse(fields.contains("Chapters"))
    XCTAssertFalse(fields.contains("Overview"))
  }
}

extension MediaCatalogTests {
  func testBookDirectoryAcceptsBothContainerLocationsInASingleCreditRequest() async throws {
    let items: [[String: Any]] = [
      ["Id": "paper", "Type": "Book", "Name": "Paper", "Container": "PDF"],
      ["Id": "ink", "Type": "Book", "Name": "Ink", "MediaSources": [["Container": "EPUB"]]],
      ["Id": "voice", "Type": "AudioBook", "Name": "Voice", "Container": "mp3"],
    ]
    let http = ScriptedHTTP([(200, ["Items": items, "TotalRecordCount": 3])])
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let directory = try await BookDirectory.load(library, from: client(http))
    XCTAssertEqual(directory.formats, [.pdf: ["paper"], .epub: ["ink"]])
    let requests = await http.requests
    XCTAssertEqual(requests.count, 1)
    let fields = query(try XCTUnwrap(requests.first))
    XCTAssertEqual(fields["Fields"], "People,Tags")
    XCTAssertEqual(fields["EnableImages"], "false")
  }

  func testBookProgressScansSkipDisplayMetadataButKeepScopeAndUserData() async throws {
    let response: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, views), (200, response), (200, response)])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    await space.loadReading()
    await space.loadFinished()
    let reads = await http.requests.dropFirst()
    XCTAssertEqual(reads.count, 2)
    for read in reads {
      let params = query(read)
      XCTAssertEqual(params["ParentId"], "shelf")
      XCTAssertEqual(params["UserId"], "listener")
      XCTAssertEqual(params["EnableUserData"], "true")
      XCTAssertEqual(params["EnableImages"], "false")
      XCTAssertNil(params["Fields"])
    }
  }

  func testReadingSeparatesMissingProgressFromAnEmptyLibraryAndKeepsLocalPositions() async throws {
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, views), (503, [:]), (200, empty)])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    XCTAssertTrue(space.readingPending)
    await space.loadReading()
    XCTAssertFalse(space.readingPending)
    XCTAssertTrue(space.readingFailed)
    XCTAssertEqual(space.request(for: .library)?.selection, [])
    space.setLocalPosition(13, for: LibraryMedia(id: "local", title: "Book", kind: .book, libraryID: root.id))
    XCTAssertEqual(space.request(for: .library)?.selection, ["local"])
    await space.loadReading()
    XCTAssertFalse(space.readingPending)
    XCTAssertFalse(space.readingFailed)
    XCTAssertEqual(space.request(for: .library)?.selection, ["local"])
    await space.loadReading()
    let calls = await http.requests
    XCTAssertEqual(calls.count, 3)
  }

  func testSwitchingToReadingDuringRefreshRequiresOneNewProgressRead() async throws {
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, views), (200, views), (200, empty), (200, empty)])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    let root = try XCTUnwrap(space.selected)
    let refresh = await hold("UserViews", on: http) { await space.open(refresh: true) }
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    await space.loadReading()
    XCTAssertFalse(space.readingPending)
    let revision = space.library.refreshToken
    await http.release()
    await refresh.value
    XCTAssertTrue(space.readingPending)
    XCTAssertNotEqual(space.library.refreshToken, revision)
    XCTAssertEqual(space.request(for: .library)?.bookTab, .reading)
    await space.loadReading()
    await space.loadReading()
    XCTAssertFalse(space.readingPending)
    XCTAssertFalse(space.readingFailed)
    let requests = await http.requests
    XCTAssertEqual(requests.filter { query($0)["Filters"] == "IsResumable" }.count, 2)
  }

  func testNonAdvancingResumeResultsStopAndRetryFromTheFirstPage() async throws {
    func result(_ id: String, total: Int) -> [String: Any] {
      ["Items": [["Type": "AudioBook", "Name": id, "Id": id]], "TotalRecordCount": total]
    }
    let repeated = result("same", total: 10)
    let http = ScriptedHTTP([(200, views), (200, repeated), (200, repeated), (200, result("fresh", total: 1))])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    await space.loadReading()
    XCTAssertTrue(space.readingFailed)
    let calls = await http.requests.count
    XCTAssertEqual(calls, 3)
    await space.loadReading()
    XCTAssertFalse(space.readingFailed)
    let root = try XCTUnwrap(space.selected)
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    XCTAssertEqual(space.request(for: .library)?.selection, ["fresh"])
  }

  func testPositionsAreScopedAndNewestFirstEvenAfterRepeatedPageChanges() async throws {
    let space = MediaSpace(section: .books, service: try client(ScriptedHTTP([(200, views)])))
    await space.open()
    let library = try XCTUnwrap(space.selected)
    let items = (1...70).map { LibraryMedia(id: "b\($0)", title: "A", kind: .book, libraryID: library.id) }
    for item in items { space.setLocalPosition(5, for: item) }
    let first = items[0]
    space.setLocalPosition(6, for: first)
    space.setLocalPosition(7, for: first)
    XCTAssertEqual(space.places.map(\.id), [first.id] + items.dropFirst().reversed().map(\.id))
    XCTAssertEqual(space.localPlace(for: first)?.position, 7)
    for item in items.dropFirst() { XCTAssertEqual(space.localPlace(for: item)?.position, 5) }
    var elsewhere = first
    elsewhere.libraryID = "other"
    XCTAssertNil(space.localPlace(for: elsewhere))
    space.setLocalPosition(0, for: elsewhere)
    for invalid in [Double.nan, .infinity, -1] { space.setLocalPosition(invalid, for: first) }
    XCTAssertEqual(space.localPlace(for: first)?.position, 7)
  }

  private nonisolated static func requestedIDs(_ request: URLRequest) -> [String] {
    query(request)["Ids"]?.split(separator: ",").map(String.init) ?? []
  }

  private func bookPage(_ ids: [String], start: Int = 0, total: Int? = nil) -> [String: Any] {
    var result: [String: Any] = [
      "Items": ids.map { ["Type": "Book", "Name": $0, "Id": $0] }, "StartIndex": start,
    ]
    if let total { result["TotalRecordCount"] = total }
    return result
  }

  func testSelectedBooksFinishTheFilteredIDBatchBeforeMovingToTheNextBatch() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let http = ScriptedHTTP([
      (200, bookPage(["a"], total: 2)), (200, bookPage(["c"], start: 1, total: 2)),
      (200, bookPage(["d"])),
    ])
    let feed = MediaBrowser(section: .books, service: try client(http))
    feed.connect(library)
    await feed.prepare(MediaQuery(library: library, favorites: true, bookTab: .finished,
      selection: ["c", "b", "a", "d"], limit: 3))
    XCTAssertEqual(feed.items.map(\.id), ["c", "a"])
    XCTAssertEqual(feed.nextOffset, 3)
    await feed.more()
    XCTAssertNil(feed.nextOffset)
    XCTAssertEqual(feed.items.map(\.id), ["c", "a", "d"])
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["Ids"] }, ["c,b,a", "c,b,a", "d"])
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "0"])
    XCTAssertEqual(calls.compactMap { $0["Limit"] }, ["3", "3", "1"])
    XCTAssertTrue(calls.allSatisfy { $0["ParentId"] == library.id && $0["IsFavorite"] == "true" })
  }

  func testReplacingSparseBookPagingStopsTheOldBatchBeforeAnotherRead() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, bookPage(["a"])), (200, bookPage([])),
      (200, bookPage(["replacement"])), (200, bookPage(["obsolete"])),
    ])
    let space = MediaSpace(section: .books, service: try client(http))
    await space.open()
    let library = try XCTUnwrap(space.selected)
    let selected = MediaQuery(
      library: library, bookTab: .finished, selection: ["a", "b", "c", "d", "obsolete"], limit: 2)
    await space.library.prepare(selected)
    XCTAssertEqual(space.library.nextOffset, 2)
    let pending = await hold("Items", on: http) { await space.library.more() }
    await space.library.prepare(MediaQuery(library: library))
    await http.release()
    await pending.value
    XCTAssertEqual(space.library.items.map(\.id), ["replacement"])
    let calls = await http.requests.dropFirst().map(query)
    XCTAssertEqual(calls.count, 3)
    XCTAssertEqual(calls.compactMap { $0["Ids"] }, ["a,b", "c,d"])
  }

  func testSelectedBooksDrainSortKeysAndDisplayPagesWithoutRepeatingTheSort() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let http = ScriptedHTTP([
      (200, bookPage(["a"], total: 3)), (200, bookPage(["b", "c"], start: 1, total: 3)),
      (200, bookPage(["a"], total: 2)), (200, bookPage(["b"], start: 1, total: 2)),
      (200, bookPage(["c"], total: 1)),
    ])
    let feed = MediaBrowser(section: .books, service: try client(http))
    feed.connect(library)
    await feed.prepare(MediaQuery(library: library, bookTab: .wanted, selection: ["c", "b", "a"], limit: 2))
    XCTAssertEqual(feed.items.map(\.id), ["a", "b"])
    XCTAssertEqual(feed.nextOffset, 2)
    await feed.more()
    XCTAssertEqual(feed.items.map(\.id), ["a", "b", "c"])
    XCTAssertNil(feed.nextOffset)
    let calls = await http.requests.map(query)
    XCTAssertEqual(calls.compactMap { $0["Ids"] }, ["c,b,a", "c,b,a", "a,b", "a,b", "c"])
    XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "0", "1", "0"])
    XCTAssertTrue(calls.prefix(2).allSatisfy {
      $0["Fields"] == "SortName,DateCreated" && $0["EnableImages"] == "false" && $0["EnableUserData"] == "false"
    })
    XCTAssertTrue(calls.dropFirst(2).allSatisfy { $0["EnableUserData"] == "true" })
    XCTAssertTrue(calls.dropFirst(2).allSatisfy { $0["Fields"]?.contains("Chapters") == true })
  }

  func testSelectedBooksRejectStalledOrFailedContinuationsAndRetryTheSameBatch() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let ids = ["a", "b", "c"]
    let failures: [(Int, [String: Any])] = [
      (200, bookPage([], start: 1, total: 3)), (200, bookPage(["a"], start: 1, total: 3)), (503, [:]),
    ]
    for failure in failures {
      let http = ScriptedHTTP([(200, bookPage(["a"], total: 3)), failure, (200, bookPage(ids, total: 3))])
      let feed = MediaBrowser(section: .books, service: try client(http))
      feed.connect(library)
      await feed.prepare(MediaQuery(library: library, bookTab: .finished, selection: ids))
      guard case .retryFirst = feed.pageAction else { return XCTFail("Expected a retry for an incomplete batch") }
      XCTAssertTrue(feed.items.isEmpty)
      await feed.retry()
      XCTAssertEqual(feed.items.map(\.id), ids)
      let calls = await http.requests.map(query)
      XCTAssertEqual(calls.compactMap { $0["StartIndex"] }, ["0", "1", "0"])
    }
  }

  func testCancelledSelectedBooksReadDoesNotStartAnotherPage() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let http = ScriptedHTTP([(200, bookPage(["a"], total: 2))])
    let feed = MediaBrowser(section: .books, service: try client(http))
    feed.connect(library)
    let request = MediaQuery(library: library, bookTab: .finished, selection: ["a", "b"])
    let task = await hold("Items", on: http) { await feed.prepare(request) }
    task.cancel()
    await http.release()
    await task.value
    let calls = await http.requests.count
    XCTAssertEqual(calls, 1)
    XCTAssertTrue(feed.items.isEmpty)
  }

  func testSparseFinishedFilterPublishesMatchesWithoutSingleIDRequests() async throws {
    let ids = (1...600).map { String(format: "%032x", $0) }
    let matches = Array(ids.prefix(59)) + Array(ids.suffix(3))
    let visible = Set(matches)
    let http = ScriptedHTTP { request in
      let ids = Self.requestedIDs(request)
      let rows = ids.reversed().filter(visible.contains).map { ["Type": "Book", "Name": $0, "Id": $0] }
      let data = try! JSONSerialization.data(withJSONObject: ["Items": rows, "TotalRecordCount": rows.count])
      return HTTPReply(data: data, status: 200)
    }
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let feed = MediaBrowser(section: .books, service: try client(http))
    feed.connect(library)
    await feed.prepare(MediaQuery(library: library, favorites: true, bookTab: .finished, selection: ids))
    let initial = await http.requests.count
    XCTAssertEqual(initial, 1)
    XCTAssertEqual(feed.items.map(\.id), Array(matches.prefix(59)))
    await feed.more()
    XCTAssertEqual(feed.items.map(\.id), matches)
    XCTAssertNil(feed.nextOffset)
    let calls = await http.requests
    XCTAssertEqual(calls.count, 10)
    XCTAssertEqual(calls.flatMap(Self.requestedIDs), ids)
  }

  func testMediaSortKeysKeepRatingsReleaseDatesAndTiesWithoutRetainingWholeBooks() {
    let older = Date(timeIntervalSince1970: 1)
    let later = Date(timeIntervalSince1970: 2)
    let books = [
      LibraryMedia(id: "c", title: "Volume 10", kind: .book, year: 2025, rating: 4),
      LibraryMedia(id: "b", title: "Part II", kind: .audioBook, year: 2024, rating: 5, sortName: "Volume 2"),
      LibraryMedia(id: "a", title: "Volume 2", kind: .book, year: 2024, rating: 0),
      LibraryMedia(id: "d", title: "Volume 3", kind: .book),
    ]
    func order(_ sort: MediaQuery.Sort) -> [String] {
      books.map { MediaSortKey($0, by: sort) }.sorted().map(\.id)
    }
    XCTAssertEqual(order(.title), ["a", "b", "d", "c"])
    XCTAssertEqual(order(.rating), ["b", "c", "a", "d"])
    XCTAssertEqual(order(.released), ["c", "a", "b", "d"])
    let photos = [
      LibraryMedia(id: "a", title: "A", kind: .photo, year: 2025, sortDate: older),
      LibraryMedia(id: "b", title: "B", kind: .photo, year: 2024, sortDate: later),
    ]
    XCTAssertEqual(photos.map { MediaSortKey($0, by: .released) }.sorted().map(\.id), ["b", "a"])
    XCTAssertLessThan(MemoryLayout<MediaSortKey>.stride, MemoryLayout<LibraryMedia>.stride / 2)
  }

  func testSelectedBooksUsePremiereDateAcrossTheGlobalSortThreshold() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    for count in [MediaPage.size, MediaPage.size + 1] {
      let ids = (0..<count).map { String(format: "b%02d", $0) }
      let http = ScriptedHTTP { request in
        let rows = Self.requestedIDs(request).sorted().map { id -> [String: Any] in
          var row: [String: Any] = ["Type": "Book", "Id": id, "Name": id, "SortName": id]
          row["PremiereDate"] = id == "b00" ? "2025-01-01T00:00:00Z" : "2020-01-01T00:00:00Z"
          if id != "b00" { row["ProductionYear"] = id == "b02" ? 2026 : 2020 }
          return row
        }
        let data = try! JSONSerialization.data(withJSONObject: ["Items": rows, "TotalRecordCount": rows.count])
        return HTTPReply(data: data, status: 200)
      }
      let feed = MediaBrowser(section: .books, service: try client(http))
      feed.connect(library)
      await feed.prepare(MediaQuery(library: library, sort: .released, bookTab: .wanted,
        selection: Array(ids.reversed())))
      await feed.more()
      XCTAssertEqual(feed.items.map(\.id), ids)
      XCTAssertNil(feed.nextOffset)
      let calls = await http.requests.map(query)
      XCTAssertEqual(calls.count, count == MediaPage.size ? 1 : 4)
      for call in calls {
        XCTAssertEqual(call["SortBy"], "PremiereDate,SortName")
        XCTAssertEqual(call["SortOrder"], "Descending,Ascending")
        XCTAssertEqual(call["ParentId"], library.id)
        XCTAssertEqual(call["StartIndex"], "0")
      }
    }
  }

  func testSelectedBooksUseTheSameYearFallbackAndSortNamesOnShortAndLongLists() async throws {
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let ids = ["a", "b", "c", "d"]
    for limit in [4, 3] {
      let http = ScriptedHTTP { request in
        let rows = Self.requestedIDs(request).sorted().map { id -> [String: Any] in
          var row: [String: Any] = ["Type": "Book", "Id": id, "Name": id == "c" ? "Zulu" : "Alpha", "SortName": id]
          if id == "a" { row["PremiereDate"] = "2020-01-01T00:00:00Z" }
          else { row["ProductionYear"] = id == "b" ? 2021 : 2024 }
          return row
        }
        let data = try! JSONSerialization.data(withJSONObject: ["Items": rows, "TotalRecordCount": rows.count])
        return HTTPReply(data: data, status: 200)
      }
      let feed = MediaBrowser(section: .books, service: try client(http))
      feed.connect(library)
      await feed.prepare(MediaQuery(library: library, sort: .released, bookTab: .wanted, selection: ids, limit: limit))
      await feed.more()
      XCTAssertEqual(feed.items.map(\.id), ["a", "c", "d", "b"])
      let calls = await http.requests.map(query)
      XCTAssertEqual(calls.count, limit == 4 ? 1 : 3)
      XCTAssertTrue(calls.allSatisfy { $0["Fields"]?.split(separator: ",").contains("SortName") == true })
    }
  }

  func testLongReadingListsSortGloballyWithBoundedRequestsAndNoRescan() async throws {
    let ids = (1...125).map { "book\($0)" }
    let api = ScriptedHTTP { request in
      let values = Self.requestedIDs(request)
      let rows = values.map { ["Type": "Book", "Name": $0, "Id": $0] }
      let data = try! JSONSerialization.data(withJSONObject: ["Items": rows, "TotalRecordCount": rows.count])
      return HTTPReply(data: data, status: 200)
    }
    let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
    let feed = MediaBrowser(section: .books, service: try client(api))
    feed.connect(library)
    await feed.prepare(MediaQuery(library: library, bookTab: .wanted, selection: Array(ids.reversed())))
    XCTAssertEqual(feed.items.map(\.id), Array(ids.prefix(60)))
    await feed.more()
    await feed.more()
    XCTAssertEqual(feed.items.map(\.id), ids)
    let calls = await api.requests
    XCTAssertEqual(calls.count, 6)
    XCTAssertTrue(calls.allSatisfy { ($0.url?.absoluteString.count ?? .max) < 2048 })
    XCTAssertNil(feed.nextOffset)
  }
}

extension MediaCatalogTests {
  func testBookCheckpointsNeverCrossLibrariesAndLegacyPositionsMigrateOnce() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "e", count: 64)
    let access = await self.access(storage, account: account)
    let book = LibraryMedia(id: "same", title: "Sea", kind: .book, libraryID: "first")
    var other = book
    other.libraryID = "second"
    try await storage.saveMediaPosition(42, item: book.id, access: access)
    let migrated = try await storage.restoreBookPage(book, pageCount: 100, access: access)
    XCTAssertEqual(migrated, 42)
    let elsewhere = try await storage.restoreBookPage(other, pageCount: 100, access: access)
    XCTAssertEqual(elsewhere, 0)
    try await storage.saveMediaPosition(2, item: other.id, library: other.libraryID, pageCount: 3, access: access)
    let first = try await storage.restoreBookPage(book, pageCount: 100, access: access)
    let second = try await storage.restoreBookPage(other, pageCount: 3, access: access)
    XCTAssertEqual(first, 42)
    XCTAssertEqual(second, 2)
    let audio = LibraryMedia(id: "same", title: "Audiobook", kind: .audioBook, resume: 13, libraryID: "third")
    let position = try await storage.resumePosition(audio, access: access)
    XCTAssertEqual(position, 13)
    _ = try await storage.toggleBook(book, in: .finished, access: access)
    let lists = try await storage.toggleBook(book, in: .wanted, removingOnly: true, access: access)
    XCTAssertTrue(lists.finished.contains(book.id))
    XCTAssertTrue(lists.wanted.isEmpty)
  }
}
