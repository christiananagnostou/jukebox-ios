import XCTest

@testable import JukeboxCore

private actor RecentCatalog: MusicCatalogServing {
  let fixture = FixtureCatalog(source: URL(string: "https://invented.invalid/audio")!)
  private var hold = false
  private var waiter: CheckedContinuation<[MusicItem], Never>?
  private var held: [MusicItem] = []
  private(set) var queries: [CatalogQuery] = []
  private(set) var artistIDs: [String] = []
  private var artistError: (any Error)?
  private var artistGate: ControlledSleep?
  func failNextArtist(_ error: any Error) { artistError = error }
  func holdArtists(_ gate: ControlledSleep) { artistGate = gate }
  var waiting: Bool { waiter != nil }
  func holdNextIDs() { hold = true }
  func release() {
    waiter?.resume(returning: held)
    waiter = nil
  }
  func verifyIdentity() async throws {}
  func validate(ids: [String]) async throws -> [MusicItem] { try await fixture.validate(ids: ids) }
  func media(
    library: String, trackID: String, quality: StreamQuality,
    isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> MediaSource {
    try await fixture.media(
      library: library, trackID: trackID, quality: quality, isCurrent: isCurrent)
  }
  func artwork(item: MusicItem) async throws -> Data? { nil }
  func musicLibraries(refresh: Bool) async throws -> [MusicLibrary] {
    try await fixture.musicLibraries(refresh: refresh)
  }
  func albumTracks(library: String, album: String) async throws -> [MusicItem] {
    try await fixture.albumTracks(library: library, album: album)
  }
  func artistDetail(library: String, artist: MusicItem) async throws -> MusicItem {
    artistIDs.append(artist.id)
    if let artistError {
      self.artistError = nil
      throw artistError
    }
    await artistGate?.hold()
    return try await fixture.artistDetail(library: library, artist: artist)
  }
  func catalog(_ query: CatalogQuery) async throws -> [MusicItem] {
    queries.append(query)
    let rows = try await fixture.catalog(query)
    if hold && !query.ids.isEmpty {
      hold = false
      held = rows
      return await withCheckedContinuation { waiter = $0 }
    }
    return rows
  }
}

private actor RecentArtistHTTP: HTTPTransport {
  private(set) var albumArtistCalls = 0
  private(set) var trackArtistCalls = 0
  private(set) var proofs: [String] = []
  private(set) var ownReads: [String] = []
  func send(_ request: URLRequest) throws -> HTTPReply {
    let url = try XCTUnwrap(request.url)
    let query = Dictionary(
      (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
        .map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, last in last })
    XCTAssertNil(query["Ids"], "Recent artists need library membership proof before reading their details")
    let object: [String: Any]
    switch url.lastPathComponent {
    case "UserViews":
      object = musicViews("Invented")
    case "Artists":
      guard query["ParentId"] == "music", query["IncludeItemTypes"] == "Audio" else {
        throw ClientError.invalidResponse
      }
      trackArtistCalls += 1
      object = ["Items": []]
    case "AlbumArtists":
      albumArtistCalls += 1
      object = [
        "Items": (0..<40).map {
          ["Id": "artist-\($0)", "Name": "First forty", "Type": "MusicArtist"]
        }
      ]
    case "Items":
      if let artist = query["ArtistIds"] {
        guard query["ParentId"] == "music", query["IncludeItemTypes"] == "Audio",
          query["Limit"] == "1"
        else { throw ClientError.invalidResponse }
        proofs.append(artist)
        object = [
          "Items": artist == "artist-99"
            ? [
              [
                "Id": "authorized-song", "Type": "Audio",
                "ArtistItems": [["Id": artist, "Name": "Beyond first forty"]],
              ]
            ] : []
        ]
      } else {
        object = ["Items": []]
      }
    case "artist-99":
      guard proofs.contains("artist-99") else { throw ClientError.invalidResponse }
      ownReads.append("artist-99")
      object = [
        "Id": "artist-99", "Name": "Beyond first forty", "Type": "MusicArtist",
        "ImageTags": ["Primary": "own-portrait"],
      ]
    default: throw ClientError.invalidResponse
    }
    return HTTPReply(data: try JSONSerialization.data(withJSONObject: object), status: 200)
  }
}

@MainActor final class SearchRecentTests: XCTestCase, StoreTestSupport {
  private func settle(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !(await condition()) {
      guard ContinuousClock.now < deadline else { throw ClientError.unavailable }
      try await Task.sleep(for: .milliseconds(2))
    }
  }
  func testCatalogCategoryPreservesWireKindsAndLeavesUnknownKindsUnclassified() throws {
    let expected: [MusicCategory: String] = [.albums: "MusicAlbum", .artists: "MusicArtist", .songs: "Audio"]
    XCTAssertEqual(Set(expected.keys), Set(MusicCategory.allCases))
    for kind in Array(expected.values) + ["", "audio", "AudioBook", "MusicVideo", "Playlist", "FutureKind"] {
      let item = MusicItem(
        id: "sample", title: "Song", artist: "Artist", album: "Album",
        duration: 8, number: 1, kind: kind, imageID: nil, imageTag: nil)
      let data = try JSONEncoder().encode(item)
      let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
      XCTAssertNil(fields["catalogCategory"])
      XCTAssertEqual(fields["kind"] as? String, kind)
      let decoded = try JSONDecoder().decode(MusicItem.self, from: data)
      XCTAssertEqual(decoded, item)
      XCTAssertEqual(decoded.catalogCategory, expected.first(where: { $0.value == kind })?.key)
    }
  }

  func testDiskHistoryIsBoundedScopedOrderedPrivateAndLeaseOwned() async throws {
    let directory = temporaryFixtureURL()
    let account = String(repeating: "a", count: 64)
    let other = String(repeating: "b", count: 64)
    let storage = try LibraryStorage(directory: directory)
    let lease = await storage.lease(account: account)
    for index in 0..<24 {
      let value = try XCTUnwrap(
        RecentSearchIdentity(library: "music", category: .albums, id: "a-\(index)"))
      try await storage.changeSearchRecent(
        value, removing: false, account: account, lease: lease,
        revision: UInt64(index + 1))
    }
    let selected = try XCTUnwrap(
      RecentSearchIdentity(library: "music", category: .albums, id: "a-9"))
    try await storage.changeSearchRecent(
      selected, removing: false, account: account, lease: lease, revision: 25)
    let live = try XCTUnwrap(RecentSearchIdentity(library: "live", category: .artists, id: "a-9"))
    try await storage.changeSearchRecent(
      live, removing: false, account: account, lease: lease, revision: 26)
    let path = directory.appendingPathComponent(account + ".search-recents.json")
    let data = try Data(contentsOf: path)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: String]])
    XCTAssertEqual(object.count, 20)
    XCTAssertTrue(object.allSatisfy { Set($0.keys) == ["library", "category", "id"] })
    let reopened = try LibraryStorage(directory: directory)
    let newLease = await reopened.lease(account: account)
    let rows = try await reopened.searchRecents(account: account, lease: newLease, library: "music")
    XCTAssertEqual(rows.first, selected)
    XCTAssertEqual(rows.count, 19)
    let liveRows = try await reopened.searchRecents(
      account: account, lease: newLease, library: "live")
    XCTAssertEqual(liveRows, [live])
    let otherLease = await reopened.lease(account: other)
    let isolated = try await reopened.searchRecents(
      account: other, lease: otherLease, library: "music")
    XCTAssertTrue(isolated.isEmpty)
    try await reopened.changeSearchRecent(
      selected, removing: true, account: account, lease: newLease, revision: 2)
    try await reopened.changeSearchRecent(
      selected, removing: false, account: account, lease: newLease, revision: 1)
    let deleted = try await reopened.searchRecents(
      account: account, lease: newLease, library: "music")
    XCTAssertFalse(deleted.contains(selected), "A stale save cannot undo removal")
    try await reopened.retire(account: account, erase: true)
    try await reopened.changeSearchRecent(
      selected, removing: false, account: account, lease: newLease, revision: 3)
    XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
    XCTAssertNil(
      RecentSearchIdentity(
        library: "music", category: .songs, id: "https://private.invalid?token=secret"))
    XCTAssertNil(RecentSearchIdentity(library: "../private", category: .songs, id: "audio"))
  }
  func testHistoryRejectsMalformedOversizedAndLinkedPayloads() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let account = String(repeating: "c", count: 64)
    let lease = await storage.lease(account: account)
    let path = directory.appendingPathComponent(account + ".search-recents.json")
    var padded = Data(#"[{"library":"music","category":"Albums","id":"album"}]"#.utf8)
    padded.append(Data(repeating: 32, count: 8192 - padded.count))
    try padded.write(to: path)
    let accepted = try await storage.searchRecents(account: account, lease: lease, library: "music")
    XCTAssertEqual(accepted.map(\.id), ["album"])
    padded.append(32)
    for bytes in [
      padded,
      Data(#"[{"library":"music","category":"Books","id":"private"}]"#.utf8),
      Data(#"[{"library":"music","category":"Albums","id":"../private"}]"#.utf8),
    ] {
      try bytes.write(to: path)
      let rows = try await storage.searchRecents(account: account, lease: lease, library: "music")
      XCTAssertTrue(rows.isEmpty)
    }
    try FileManager.default.removeItem(at: path)
    let sentinel = directory.appendingPathComponent("invented-sentinel")
    let bytes = Data(#"[{"library":"music","category":"Albums","id":"sentinel"}]"#.utf8)
    try bytes.write(to: sentinel)
    try FileManager.default.createSymbolicLink(at: path, withDestinationURL: sentinel)
    let linked = try await storage.searchRecents(account: account, lease: lease, library: "music")
    XCTAssertTrue(linked.isEmpty)
    do {
      try await storage.changeSearchRecent(
        XCTUnwrap(accepted.first), removing: false, account: account, lease: lease, revision: 1)
      XCTFail("A failed history read must prevent replacement")
    } catch ClientError.invalidResponse {}
    XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: path.path), sentinel.path)
    XCTAssertEqual(try Data(contentsOf: sentinel), bytes)
  }
  func testDelayedSearchActionsCannotSelectOrRemoveHiddenRows() async throws {
    let parent = MusicBrowser(service: RecentCatalog())
    await parent.start()
    var changes: [Bool] = []
    parent.changeSearchHistory = { _, removing in changes.append(removing) }
    let search = try XCTUnwrap(parent.searchBrowser())
    let scope = search.scope
    let library = search.authorizedLibrary
    let query = "North Window"
    search.updateSearchText(query)
    try await settle { search.searchCategories.allSatisfy { search.searchWindow($0).loaded } }
    let song = try XCTUnwrap(search.searchWindow(.songs).items.first)
    var actions = 0
    func choose(_ term: String) -> Bool {
      search.performSearchAction(scope: scope, library: library, query: term, item: song) {
        actions += 1
      }
    }

    search.selectSearchCategory(.artists)
    XCTAssertTrue(search.searchWindow(.songs).items.contains(song))
    XCTAssertFalse(choose(query))
    search.selectSearchCategory(.songs)
    XCTAssertTrue(choose(query))
    search.updateSearchText("")
    XCTAssertEqual(search.searchRecents, [song])
    search.selectSearchCategory(.artists)
    XCTAssertTrue(search.searchRecents.isEmpty)
    XCTAssertFalse(choose(""))
    search.removeSearchRecent(song, scope: scope, library: library)
    search.selectSearchCategory(nil)
    XCTAssertEqual(search.searchRecents, [song])
    search.updateSearchText("Another search")
    search.removeSearchRecent(song, scope: scope, library: library)
    search.updateSearchText("")
    XCTAssertEqual(search.searchRecents, [song])
    XCTAssertEqual(actions, 1)
    XCTAssertEqual(changes, [false])
    search.removeSearchRecent(song, scope: scope, library: library)
    XCTAssertEqual(changes, [false, true])
    XCTAssertTrue(parent.metadataIsCurrent)
  }

  func testStoreRecordsOnlyAcceptedSearchSelectionsAndRestoresTypedRecentsWithoutPlayback()
    async throws
  {
    let (storage, vault, driver) = try diskStoreContext()
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "invented")
    let api = RecentCatalog()
    await store.enterFixture(service: api)
    let parent = try XCTUnwrap(store.browser)
    await parent.start()
    let search = try XCTUnwrap(parent.searchBrowser())
    search.updateSearchText("North Window")
    try await settle { search.searchCategories.allSatisfy { search.searchWindow($0).loaded } }
    let album = try XCTUnwrap(search.searchWindow(.albums).items.first)
    let artist = try XCTUnwrap(search.searchWindow(.artists).items.first)
    let song = try XCTUnwrap(search.searchWindow(.songs).items.first)
    var actions = 0
    XCTAssertFalse(
      parent.performSearchAction(
        scope: parent.scope, library: parent.authorizedLibrary,
        query: "", item: album
      ) { actions += 1 })
    search.updateSearchText("")
    try await settle { !search.searchRecentsLoading }
    XCTAssertTrue(
      search.searchRecents.isEmpty, "Typing and ordinary browse do not record selections")
    search.updateSearchText("North Window")
    try await settle { search.searchCategories.allSatisfy { search.searchWindow($0).loaded } }
    for item in [artist, album, song, album] {
      XCTAssertTrue(
        search.performSearchAction(
          scope: search.scope, library: search.authorizedLibrary,
          query: search.normalizedSearch, item: item
        ) { actions += 1 })
    }
    XCTAssertEqual(actions, 4)
    search.updateSearchText("")
    try await settle { !search.searchRecentsLoading && search.searchRecents.count == 3 }
    XCTAssertEqual(search.searchRecents.map(\.id), [album.id, song.id, artist.id])
    search.selectSearchCategory(.artists)
    XCTAssertEqual(search.searchRecents.map(\.id), [artist.id])
    search.selectSearchCategory(nil)
    let before = await api.queries.count
    XCTAssertNil(search.loadSearchRecents())
    let after = await api.queries.count
    XCTAssertEqual(before, after, "Warm entry does not hydrate again")
    search.removeSearchRecent(song, scope: search.scope, library: search.authorizedLibrary)
    XCTAssertFalse(search.searchRecents.contains(song), "Removal is immediate")
    try await settle { !search.searchRecentsLoading }
    await store.enterFixture(service: api)
    let nextParent = try XCTUnwrap(store.browser)
    await nextParent.start()
    let restored = try XCTUnwrap(nextParent.searchBrowser())
    restored.loadSearchRecents()
    try await settle { !restored.searchRecentsLoading }
    XCTAssertEqual(restored.searchRecents.map(\.id), [album.id, artist.id])
    XCTAssertFalse(store.playbackRequested)
    XCTAssertTrue(store.queue.entries.isEmpty)
    XCTAssertEqual(driver.starts, 0)
    let queries = await api.queries.filter { !$0.ids.isEmpty }
    XCTAssertTrue(queries.allSatisfy { $0.search.isEmpty && $0.ids.count <= 20 })
    XCTAssertFalse(queries.contains { $0.category == .artists })
    let validatedArtists = await api.artistIDs
    XCTAssertEqual(validatedArtists, [artist.id])
    await store.logout()
  }
  func testArtistBeyondFirstFortyUsesExactRootProofAndOwnIDNotIgnoredListIds() async throws {
    let transport = RecentArtistHTTP()
    let api = try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://invented.invalid/base"), userID: "listener",
        username: "Invented"),
      token: "invented-token", deviceID: "test", transport: transport)
    let firstPage = try await api.catalog(CatalogQuery(library: "music", category: .artists))
    XCTAssertEqual(firstPage.count, 40)
    XCTAssertFalse(firstPage.contains { $0.id == "artist-99" })
    let parent = MusicBrowser(service: api)
    await parent.start()
    parent.readSearchHistory = { _ in
      [
        RecentSearchIdentity(library: "music", category: .artists, id: "artist-99")!,
        RecentSearchIdentity(library: "music", category: .artists, id: "artist-deleted")!,
      ]
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    let task = try XCTUnwrap(search.loadSearchRecents())
    await task.value
    XCTAssertFalse(search.searchRecentsLoading)
    XCTAssertFalse(search.searchRecentsNeedRetry)
    XCTAssertNil(search.loadSearchRecents(), "A deleted artist is not a temporary failure")
    XCTAssertEqual(search.searchRecents.map(\.id), ["artist-99"])
    XCTAssertEqual(search.searchRecents.first?.title, "Beyond first forty")
    XCTAssertEqual(search.searchRecents.first?.imageID, "artist-99")
    XCTAssertEqual(search.searchRecents.first?.imageTag, "own-portrait")
    XCTAssertTrue(
      search.metadataIsCurrent, "A deleted optional recent must not retire a healthy root")
    let listCalls = await transport.albumArtistCalls
    let trackListCalls = await transport.trackArtistCalls
    let proofs = await transport.proofs
    let ownReads = await transport.ownReads
    XCTAssertEqual(listCalls, 1, "Only the initial browse should read the artist directory")
    XCTAssertEqual(trackListCalls, 1)
    XCTAssertEqual(proofs.sorted(), ["artist-99", "artist-deleted"])
    XCTAssertEqual(ownReads, ["artist-99"])
    parent.retire()
  }
  func testRecentArtistTimeoutRetriesOnlyTheFailedLookupAndPreservesOrder() async throws {
    let api = RecentCatalog()
    let parent = MusicBrowser(service: api)
    await parent.start()
    let artist = CatalogFixtures.artist(0)
    let album = CatalogFixtures.album(0)
    var reads = 0
    parent.readSearchHistory = { library in
      reads += 1
      return [
        RecentSearchIdentity(library: library, category: .artists, id: artist.id)!,
        RecentSearchIdentity(library: library, category: .albums, id: album.id)!,
      ]
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.failNextArtist(URLError(.timedOut))
    let first = try XCTUnwrap(search.loadSearchRecents())
    await first.value
    XCTAssertEqual(search.searchRecents.map(\.id), [album.id])
    XCTAssertTrue(search.searchRecentsNeedRetry)
    search.selectSearchCategory(.albums)
    XCTAssertFalse(search.searchRecentsNeedRetry)
    search.selectSearchCategory(.artists)
    XCTAssertTrue(search.searchRecentsNeedRetry)
    let retry = try XCTUnwrap(search.loadSearchRecents())
    XCTAssertNil(search.loadSearchRecents())
    XCTAssertTrue(search.searchRecentsNeedRetry, "The retry row stays in place during the request")
    await retry.value
    search.selectSearchCategory(nil)
    XCTAssertEqual(search.searchRecents.map(\.id), [artist.id, album.id])
    XCTAssertFalse(search.searchRecentsNeedRetry)
    XCTAssertNil(search.loadSearchRecents())
    let artistIDs = await api.artistIDs
    let hydrated = await api.queries.filter { !$0.ids.isEmpty }
    XCTAssertEqual(artistIDs, [artist.id, artist.id])
    XCTAssertEqual(hydrated.map(\.ids), [[album.id]])
    XCTAssertEqual(reads, 1)
  }

  func testChoosingAnotherRecentDuringRetryKeepsTheFailedArtistAvailable() async throws {
    let api = RecentCatalog()
    let parent = MusicBrowser(service: api)
    await parent.start()
    parent.readSearchHistory = { library in
      [
        RecentSearchIdentity(library: library, category: .artists, id: "fixture-artist-0")!,
        RecentSearchIdentity(library: library, category: .albums, id: CatalogFixtures.album(0).id)!,
      ]
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.failNextArtist(ClientError.unavailable)
    let first = try XCTUnwrap(search.loadSearchRecents())
    await first.value
    let album = try XCTUnwrap(search.searchRecents.first)
    let pending = try XCTUnwrap(search.loadSearchRecents())
    XCTAssertTrue(search.performSearchAction(
      scope: search.scope, library: search.authorizedLibrary, query: "", item: album) {})
    await pending.value
    XCTAssertTrue(search.searchRecentsNeedRetry)
    let retry = try XCTUnwrap(search.loadSearchRecents())
    await retry.value
    XCTAssertEqual(search.searchRecents.map(\.id), [album.id, "fixture-artist-0"])
    XCTAssertFalse(search.searchRecentsNeedRetry)
  }

  func testRecentArtistRetryCannotPublishAfterAccountChange() async throws {
    let (storage, _, driver) = memoryStoreContext()
    let api = RecentCatalog()
    let server = try ServerAddress("https://invented.invalid")
    let firstAccount = Connection(server: server, userID: "first", username: "First")
    let secondAccount = Connection(server: server, userID: "second", username: "Second")
    let store = PlayerStore(
      storage: storage, vault: ImmediateVault(), driver: driver, deviceID: "test",
      factory: { _, _ in api })
    await store.activate(firstAccount)
    let parent = try XCTUnwrap(store.browser)
    await parent.start()
    parent.readSearchHistory = { library in
      [RecentSearchIdentity(library: library, category: .artists, id: "fixture-artist-0")!]
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.failNextArtist(ClientError.unavailable)
    let first = try XCTUnwrap(search.loadSearchRecents())
    await first.value
    XCTAssertTrue(search.searchRecentsNeedRetry)
    let gate = ControlledSleep()
    addTeardownBlock { await gate.releaseAll() }
    await api.holdArtists(gate)
    let retry = try XCTUnwrap(search.loadSearchRecents())
    try await settle { await gate.calls == 1 }
    await store.activate(secondAccount)
    await gate.release(1)
    await retry.value
    XCTAssertEqual(store.active?.id, secondAccount.id)
    XCTAssertFalse(search.metadataIsCurrent)
    XCTAssertFalse(search.searchRecentsNeedRetry)
    XCTAssertTrue(search.searchRecents.isEmpty)
    XCTAssertNil(search.loadSearchRecents())
    let current = try XCTUnwrap(store.browser)
    await current.start()
    let fresh = try XCTUnwrap(current.searchBrowser())
    let read = try XCTUnwrap(fresh.loadSearchRecents())
    await read.value
    XCTAssertTrue(fresh.searchRecents.isEmpty)
    await store.logout()
  }

  func testExpiredRecentArtistAuthorizationRetiresTheAccountInsteadOfRetrying() async throws {
    let api = RecentCatalog()
    let parent = MusicBrowser(service: api)
    await parent.start()
    var rejection: ClientError?
    parent.authorizationFailed = { rejection = $0 }
    parent.readSearchHistory = { library in
      [RecentSearchIdentity(library: library, category: .artists, id: "fixture-artist-0")!]
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.failNextArtist(ClientError.unauthorized)
    let task = try XCTUnwrap(search.loadSearchRecents())
    await task.value
    XCTAssertEqual(rejection, .unauthorized)
    XCTAssertNil(parent.authorizedLibrary)
    XCTAssertFalse(search.searchRecentsNeedRetry)
    XCTAssertNil(search.loadSearchRecents())
  }

  func testRecentsPublishInSavedOrderOnlyAfterTheSlowCategoryFinishes() async throws {
    let api = RecentCatalog()
    let parent = MusicBrowser(service: api)
    await parent.start()
    let album = CatalogFixtures.album(0).id
    let artists = ["fixture-artist-3", "fixture-artist-1", "fixture-artist-2", "fixture-artist-0"]
    let order = [artists[0], album] + artists.dropFirst()
    parent.readSearchHistory = { library in
      order.compactMap {
        RecentSearchIdentity(library: library, category: $0 == album ? .albums : .artists, id: $0)
      }
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.holdNextIDs()
    let task = try XCTUnwrap(search.loadSearchRecents())
    do {
      try await settle { await api.waiting }
      try await settle { await api.artistIDs.count == artists.count }
      XCTAssertTrue(search.searchRecentsLoading)
      XCTAssertTrue(search.searchRecents.isEmpty)
    } catch {
      await api.release()
      await task.value
      throw error
    }
    await api.release()
    await task.value
    XCTAssertFalse(search.searchRecentsLoading)
    XCTAssertEqual(search.searchRecents.map(\.id), order)
  }

  func testCancelledHistoryReadCanRestartAndCompletesOnlyOnce() async throws {
    let parent = MusicBrowser(service: RecentCatalog())
    await parent.start()
    var reads = 0
    parent.readSearchHistory = { _ in
      reads += 1
      return []
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    let first = try XCTUnwrap(search.loadSearchRecents())
    first.cancel()
    await first.value
    XCTAssertFalse(search.searchRecentsLoading)
    XCTAssertEqual(reads, 0)
    let retry = try XCTUnwrap(search.loadSearchRecents())
    XCTAssertNil(search.loadSearchRecents())
    await retry.value
    XCTAssertNil(search.loadSearchRecents())
    XCTAssertEqual(reads, 1)
  }

  func testRetiredBeforeScheduledHydrationNeverInvokesHistoryReader() async throws {
    let parent = MusicBrowser(service: RecentCatalog())
    await parent.start()
    var reads = 0
    parent.readSearchHistory = { _ in
      reads += 1
      return []
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    let task = try XCTUnwrap(search.loadSearchRecents())
    parent.retire()
    await task.value
    XCTAssertEqual(reads, 0)
    XCTAssertTrue(search.searchRecents.isEmpty)
  }
  func testHeldHydrationCannotResurrectDeletionOrCrossRootAndRejectsBeforeItemGetter() async throws
  {
    let api = RecentCatalog()
    let parent = MusicBrowser(service: api)
    await parent.start()
    let album = CatalogFixtures.album(0)
    let identity = try XCTUnwrap(
      RecentSearchIdentity(library: "fixture-music", category: .albums, id: album.id))
    var ids = [identity]
    var reads = 0
    parent.readSearchHistory = { library in
      reads += 1
      return ids.filter { $0.library == library }
    }
    parent.changeSearchHistory = { value, removing in
      ids.removeAll { $0 == value }
      if !removing { ids.insert(value, at: 0) }
    }
    let search = try XCTUnwrap(parent.searchBrowser())
    await api.holdNextIDs()
    let task = try XCTUnwrap(search.loadSearchRecents())
    do {
      try await settle { await api.waiting }
      search.removeSearchRecent(album, scope: search.scope, library: search.authorizedLibrary)
      XCTAssertTrue(search.searchRecents.isEmpty)
      try await settle { !search.searchRecentsLoading }
      await api.release()
      await task.value
      XCTAssertTrue(search.searchRecents.isEmpty)
      XCTAssertTrue(ids.isEmpty)
    } catch {
      search.retire()
      await api.release()
      await task.value
      throw error
    }
    let oldScope = search.scope
    search.selectLibrary("fixture-concerts")
    func trap() -> MusicItem {
      XCTFail("Retired action extracted a protected item")
      return album
    }
    XCTAssertFalse(
      search.performSearchAction(
        scope: oldScope, library: "fixture-music",
        query: "", item: trap()
      ) { XCTFail("Retired action ran") })
    search.loadSearchRecents()
    try await settle { !search.searchRecentsLoading }
    XCTAssertTrue(search.searchRecents.isEmpty)
    parent.retire()
    let count = reads
    XCTAssertNil(search.loadSearchRecents())
    XCTAssertEqual(reads, count, "Retired owner cannot read persisted identifiers")
    XCTAssertFalse(
      search.performSearchAction(
        scope: search.scope, library: "fixture-concerts",
        query: "", item: trap()
      ) { XCTFail("Retired account action ran") })
  }
}
