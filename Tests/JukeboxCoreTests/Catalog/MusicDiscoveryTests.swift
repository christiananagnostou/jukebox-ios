import XCTest

@testable import JukeboxCore

@MainActor final class MusicDiscoveryTests: XCTestCase, StoreTestSupport {
  private func client(_ http: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://invented.invalid"), userID: "listener", username: "Test"),
      token: "invented-token", deviceID: "test", transport: http)
  }


  private func track(_ id: String, album: String, plays: Int, date: String) -> [String: Any] {
    ["Id": id, "Type": "Audio", "Name": id, "AlbumId": album,
      "UserData": ["PlayCount": plays, "LastPlayedDate": date] as [String: Any]]
  }

  func testStableDailyOrderRotatesAndSpreadsArtistsWithNoHistory() {
    let pool = (0..<24).flatMap { index in
      CatalogFixtures.tracks(CatalogFixtures.album(index)).map { DiscoverySong(item: $0) }
    }
    let ranked = MusicDiscovery.rankedSongs(pool + pool.reversed(), local: [:])
    let daily = MusicDiscovery.mix(ranked, day: 54321)
    XCTAssertEqual(ranked.count, 96)
    XCTAssertEqual(daily.count, 20)
    XCTAssertEqual(Set(daily.map(\.id)).count, daily.count)
    XCTAssertEqual(Set(daily.prefix(5).map(\.artist)).count, 5)
    XCTAssertEqual(MusicDiscovery.mix(ranked, day: 54321), daily)
    XCTAssertNotEqual(MusicDiscovery.mix(ranked, day: 54322), daily)
    XCTAssertEqual(MusicDiscovery.mix([], day: 1), [])
    XCTAssertEqual(MusicDiscovery.mix([ranked[0]], day: 1), [ranked[0].item])
  }

  func testDailyMixBalancesFamiliarSongsAndNewArtistsAndAvoidsBackToBackAlbums() {
    let songs = (0..<12).map { index in
      let album = CatalogFixtures.album(index)
      return DiscoverySong(item: CatalogFixtures.tracks(album)[0], plays: index % 3 == 0 ? 5 : 0)
    }
    let tracks = MusicDiscovery.mix(songs, day: 1)
    XCTAssertEqual(tracks.count, songs.count)
    XCTAssertEqual(Set(tracks.prefix(6).map(\.artist)).count, 6)
    let familiar = Set(songs.filter { $0.plays > 0 || $0.item.favorite == true }.map(\.item.id))
    XCTAssertTrue(familiar.contains(tracks[0].id))
    XCTAssertTrue(tracks[1...2].allSatisfy { !familiar.contains($0.id) })
    let singleArtist = [0, 6, 12].flatMap { index in
      CatalogFixtures.tracks(CatalogFixtures.album(index)).map { DiscoverySong(item: $0) }
    }
    let albums = MusicDiscovery.mix(singleArtist, day: 0).compactMap(\.albumID)
    XCTAssertTrue(zip(albums, albums.dropFirst()).allSatisfy { $0 != $1 })
  }

  func testSamePlayIsNotCountedTwiceAndLocalListensKeepAlbumsOutOfRediscover() async throws {
    let now = try XCTUnwrap(mediaDate("2026-09-01T00:00:00Z"))
    let old = "2026-01-13T12:30:20.0000000Z"
    let loved = track("repeat", album: "album", plays: 3, date: old)
    let songs = [loved, loved, track("long-ago", album: "past", plays: 1, date: old),
      track("played", album: "again", plays: 2, date: old),
      track("../invalid", album: "missing", plays: 3, date: old)]
    let http = ScriptedHTTP([
      (200, ["Items": songs]),
      (200, ["Items": ["album", "past", "again", "foreign"].map { ["Id": $0, "Type": "MusicAlbum"] }]),
    ], musicRoot: true)
    let history = ListeningHistory(plays: Array(repeating:
      .init(song: "repeat", album: "album", date: now), count: 2))
    let result = try await MusicDiscovery.load(
      from: client(http), library: "music", history: history, recentAlbums: ["again"],
      now: now, isCurrent: { true })
    XCTAssertEqual(result.periods[.month]?.plays, 2)
    XCTAssertEqual(result.daily.count, 3)
    XCTAssertEqual(result.onRepeat.map(\.id), ["repeat", "played"])
    XCTAssertEqual(result.rediscover.map(\.id), ["past"])
    XCTAssertEqual(result.repeatAlbums.map(\.id), ["album", "again"])
    XCTAssertNil(result.recommendations.album(byID: "foreign"))
    let local = try XCTUnwrap(result.periods[.month]?.topSongs.first)
    let ranked = MusicDiscovery.rankedSongs(
      [DiscoverySong(item: result.onRepeat[0], plays: 3)], local: [local.id: local])
    XCTAssertEqual(ranked.first?.plays, 3)
    XCTAssertEqual(ranked.first?.lastPlayed, now)
  }

  func testTenThousandSongsUseThreeBoundedReadsAndNoFullLibraryWalk() async throws {
    let first = track("first", album: "album", plays: 5, date: "2026-01-01T01:02:03.0000000Z")
    let http = ScriptedHTTP([
      (200, ["Items": [first], "TotalRecordCount": 10_000]),
      (200, ["Items": []]), (200, ["Items": []]),
    ], musicRoot: true)
    let songs = try await client(http).discoverySongs(library: "music", day: 412)
    XCTAssertEqual(songs.first?.lastPlayed, mediaDate("2026-01-01T01:02:03Z"))
    let requests = await http.requests
    let queries = requests.dropFirst().map(query)
    XCTAssertEqual(queries.count, 3)
    XCTAssertEqual(queries.first?["SortBy"], "PlayCount,SortName")
    XCTAssertEqual(queries.first?["StartIndex"], "0")
    let slice = try XCTUnwrap(queries.first { $0["SortBy"] == "SortName" })
    XCTAssertEqual(slice["StartIndex"], "6480")
    let history = try XCTUnwrap(queries.first { $0["SortBy"] == "DatePlayed" })
    XCTAssertEqual(history["StartIndex"], "0")
    XCTAssertEqual(history["Filters"], "IsPlayed")
    XCTAssertTrue(queries.allSatisfy {
      $0["Limit"] == "40" && $0["ParentId"] == "music" && $0["UserId"] == "listener"
    })
  }

  func testOneScopedAlbumLookupReservesSpaceForOldRecordsAndSingles() async throws {
    let now = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    func songs(_ category: String, plays: Int, date: String) -> [[String: Any]] {
      (0..<40).map { index in
        track("\(category)-\(index)", album: "\(category)-album-\(index)", plays: plays, date: date)
      }
    }
    let albums: [[String: Any]] = [
      ["Id": "top-album-0", "Type": "MusicAlbum", "ChildCount": 6, "ImageTags": ["Primary": "one"]],
      ["Id": "old-album-0", "Type": "MusicAlbum", "ChildCount": 4, "ImageTags": ["Primary": "two"]],
      ["Id": "slice-album-0", "Type": "MusicAlbum", "ChildCount": 1],
      ["Id": "outside", "Type": "MusicAlbum", "ChildCount": 7],
      ["Id": "slice-album-39", "Type": "MusicAlbum", "ChildCount": 5],
    ]
    func reply(_ body: [String: Any]) throws -> HTTPReply {
      HTTPReply(data: try JSONSerialization.data(withJSONObject: body), status: 200)
    }
    let roots = try reply(musicViews("Music"))
    let top = try reply(["Items": songs("top", plays: 7, date: "2026-12-19T10:00:00Z"), "TotalRecordCount": 10_000])
    let slice = try reply(["Items": songs("slice", plays: 0, date: "")])
    let early = try reply(["Items": songs("old", plays: 2, date: "2026-06-01T10:00:00Z")])
    let details = try reply(["Items": albums])
    let http = ScriptedHTTP { request in
      if request.url?.lastPathComponent == "UserViews" { return roots }
      let fields = query(request)
      if fields["IncludeItemTypes"] == "MusicAlbum" { return details }
      switch fields["SortBy"] {
      case "PlayCount,SortName": return top
      case "SortName": return slice
      case "DatePlayed": return early
      default: return HTTPReply(data: Data(), status: 400)
      }
    }
    let result = try await MusicDiscovery.load(from: client(http), library: "music",
      history: nil, recentAlbums: [], now: now, isCurrent: { true })
    let requests = await http.requests
    let reads = requests.dropFirst().map(query)
    XCTAssertEqual(reads.count, 4)
    let batch = try XCTUnwrap(reads.last)
    XCTAssertEqual(batch["ParentId"], "music")
    XCTAssertEqual(batch["IncludeItemTypes"], "MusicAlbum")
    XCTAssertTrue(batch["Fields"]?.contains("ChildCount") == true)
    let ids = try XCTUnwrap(batch["Ids"]).split(separator: ",")
    XCTAssertEqual(Set(ids).count, 40)
    XCTAssertEqual(ids.count, 40)
    XCTAssertEqual(ids.filter { $0.hasPrefix("slice-") }.count, 20)
    XCTAssertEqual(result.recommendations.standalone.map(\.id), ["slice-0"])
    XCTAssertEqual(result.recommendations.rediscover.map(\.id), ["old-album-0"])
    XCTAssertEqual(result.recommendations.feature(.time)?.albums.count, 2)
    XCTAssertNil(result.recommendations.album(byID: "outside"))
    XCTAssertFalse(ids.contains("slice-album-39"))
    XCTAssertNil(result.recommendations.album(byID: "slice-album-39"))
  }

  func testLibraryChangesAndAuthorizationLossDiscardResults() async throws {
    let browser = MusicBrowser(service: FixtureCatalog(source: URL(fileURLWithPath: "/fixture")))
    defer { browser.retire() }
    await browser.start()
    let owner = browser.scope
    let first = try await browser.discovery(scope: owner, history: ListeningHistory())
    XCTAssertFalse(first.daily.isEmpty)
    browser.selectLibrary("fixture-concerts")
    do {
      _ = try await browser.discovery(scope: owner, history: ListeningHistory())
      XCTFail("An old library returned music")
    } catch is CancellationError {}
    let http = ScriptedHTTP([(401, ["Items": []])], musicRoot: true)
    do {
      _ = try await client(http).discoverySongs(library: "music", day: 1)
      XCTFail("Authorization loss must propagate")
    } catch ClientError.unauthorized {}
  }

  func testSpotlightExpandsSingletonCreditsInOneScopedReadAndKeepsOnlyMatchingAlbums() async throws {
    func album(_ index: Int, _ artist: Int) -> [String: Any] {
      ["Id": "album-\(index)", "Type": "MusicAlbum", "ChildCount": 4,
        "ImageTags": ["Primary": "cover-\(index)"],
        "AlbumArtists": [["Id": "artist-\(artist)", "Name": "Artist \(artist)"]]]
    }
    let first = (0..<12).map { album($0, $0 % 10) }
    let songs = (0..<12).map { track("song-\($0)", album: "album-\($0)", plays: 0, date: "") }
    let more = (2..<10).map { album(10 + $0, $0) } + [first[2], album(20, 42)]
    for status in [200, 503, 401, 403] {
      let http = ScriptedHTTP([
        (200, ["Items": songs]), (200, ["Items": first]), (status, ["Items": more]),
      ], musicRoot: true)
      do {
        let result = try await MusicDiscovery.load(from: client(http), library: "music",
          history: nil, recentAlbums: [], isCurrent: { true })
        XCTAssertFalse([401, 403].contains(status))
        XCTAssertNil(result.recommendations.album(byID: "album-20"))
        let expected = status == 200 ? 10 : 2
        let ids = (0..<expected).compactMap { result.recommendations.feature(.artist, turn: $0)?.artist?.id }
        XCTAssertEqual(Set(ids).count, expected)
        XCTAssertEqual(result.recommendations.feature(.artist, turn: expected)?.artist?.id, ids.first)
      } catch let error as ClientError {
        XCTAssertTrue([401, 403].contains(status))
        XCTAssertEqual(error, status == 401 ? .unauthorized : .forbidden)
      }
      let requests = await http.requests
      XCTAssertEqual(requests.count, 4)
      let fields = query(try XCTUnwrap(requests.last))
      XCTAssertEqual(fields["ParentId"], "music")
      XCTAssertEqual(fields["UserId"], "listener")
      XCTAssertEqual(fields["IncludeItemTypes"], "MusicAlbum")
      XCTAssertEqual(fields["Limit"], "40")
      let ids = try XCTUnwrap(fields["AlbumArtistIds"]).components(separatedBy: ",")
      XCTAssertEqual(Set(ids), Set((2..<10).map { "artist-\($0)" }))
    }
  }

  func testRetiringWhileLoadingPreventsFurtherPagesAndIgnoresLateRejection() async throws {
    for status in [200, 401] {
      let http = ScriptedHTTP([(status, ["Items": [], "TotalRecordCount": 10_000])], musicRoot: true)
      let api = try client(http)
      let browser = MusicBrowser(service: api)
      await http.holdNext("Items")
      addTeardownBlock { await http.release() }
      let response = Task {
        try await api.discoverySongs(library: "music", day: 10, isCurrent: { browser.metadataIsCurrent })
      }
      try await wait { await http.waiting }
      browser.retire()
      await http.release()
      do {
        _ = try await response.value
        XCTFail("Expected the retired request to cancel")
      } catch is CancellationError {}
      let paths = await http.paths
      XCTAssertEqual(paths, ["/UserViews", "/Items"])
    }
  }

  #if DEBUG
    func testRankingsAndOtherMetadataObserversShareOnlyTheMatchingRead() async throws {
      let rows = [["Id": "one", "Name": "One", "Type": "Audio"]]
      let http = ScriptedHTTP([
        (200, ["Items": rows]), (200, ["Items": []]), (200, ["Items": []]),
      ], musicRoot: true)
      let api = try client(http)
      let queries = MusicQueries()
      let request = CatalogQuery(library: "music", category: .songs, ids: ["one"])
      await http.holdNext("Items")
      addTeardownBlock { await http.release() }
      let ranked = Task {
        try await api.catalogWindow(["one"], library: "music", category: .songs, sharing: queries)
      }
      try await wait { await http.waiting }
      let displayed = Task { try await api.catalog(request, sharing: queries) }
      try await wait { queries.pages.pendingReaderCount == 2 }
      let proof = try await api.catalog(request)
      XCTAssertTrue(proof.isEmpty)
      await http.release()
      let first = try await ranked.value
      let second = try await displayed.value
      XCTAssertEqual(first.map(\.id), ["one"])
      XCTAssertEqual(first, second)
      let later = try await api.catalog(request, sharing: queries)
      XCTAssertTrue(later.isEmpty)
      let paths = await http.paths
      XCTAssertEqual(paths, ["/UserViews", "/Items", "/Items", "/Items"])
    }

    func testOverlappingDiscoveryReadsKeepSeparateOwnersAndDoNotCacheRankings() async throws {
      let http = ScriptedHTTP([
        (200, ["Items": [["Id": "a", "Name": "First", "Type": "MusicAlbum"]]]),
        (200, ["Items": []]), (200, ["Items": []]),
      ], musicRoot: true)
      let api = try client(http)
      let browser = MusicBrowser(service: api)
      await http.holdNext("Items")
      addTeardownBlock { await http.release() }
      let retired = Task {
        try await api.discoveryAlbums(library: "music", ids: ["a"], isCurrent: { browser.metadataIsCurrent })
      }
      try await wait { await http.waiting }
      let living = Task {
        try await api.discoveryAlbums(library: "music", ids: ["a"], isCurrent: { true })
      }
      try await wait { await api.pendingMetadataReaders == 2 }
      browser.retire()
      let other = try await api.discoveryAlbums(library: "music", ids: ["b"], isCurrent: { true })
      XCTAssertTrue(other.isEmpty)
      await http.release()
      do {
        _ = try await retired.value
        XCTFail("An obsolete screen must not receive the shared response")
      } catch is CancellationError {}
      let values = try await living.value
      XCTAssertEqual(values.map(\.item.id), ["a"])
      let later = try await api.discoveryAlbums(library: "music", ids: ["a"], isCurrent: { true })
      XCTAssertTrue(later.isEmpty)
      let ids = await http.requests.compactMap { query($0)["Ids"] }
      XCTAssertEqual(ids, ["a", "b", "a"])
    }
  #endif

  func testEveryDayVisitsAFreshSliceEvenWithSeventySixSongs() async throws {
    let http = ScriptedHTTP([
      (200, ["Items": [], "TotalRecordCount": 76]), (200, ["Items": []]),
      (200, ["Items": [], "TotalRecordCount": 76]), (200, ["Items": []])
    ], musicRoot: true)
    let service = try client(http)
    for day in 12...13 { _ = try await service.discoverySongs(library: "music", day: day) }
    let requests = await http.requests
    XCTAssertEqual(requests.dropFirst().map(query).compactMap { $0["StartIndex"] }, ["0", "0", "0", "36"])
  }

  func testOneBoundedCreditLookupPreservesServerOrderAndRejectsOtherLibraries() async throws {
    let ids = ["unheard", "canal", "fixture-artist-0", "juniper", "canal", "../unsafe"]
    let suggestions = ids.map { ["Id": $0, "Name": $0, "Type": "MusicArtist"] }
    let credits = [["Id": "juniper", "Name": "Juniper Brass"], ["Id": "canal", "Name": "Canal"]]
    let song: [String: Any] = ["Id": "echo", "Type": "Audio", "ArtistItems": credits]
    let http = ScriptedHTTP(
      [(200, ["Items": suggestions]), (200, ["Items": [song]])], musicRoot: true)
    let results = try await client(http).similarArtists(
      library: "music", artist: CatalogFixtures.artist(0), isCurrent: { true })
    XCTAssertEqual(results.map(\.id), ["canal", "juniper"])
    let requests = await http.requests
    XCTAssertEqual(requests.compactMap { $0.url?.path }, [
      "/UserViews", "/Artists/fixture-artist-0/Similar", "/Items",
    ])
    let proof = query(try XCTUnwrap(requests.last))
    XCTAssertEqual(proof["ParentId"], "music")
    XCTAssertEqual(proof["IncludeItemTypes"], "Audio")
    XCTAssertEqual(proof["ArtistIds"], "unheard,canal,juniper")
    XCTAssertEqual(proof["Limit"], "80")
  }

  func testEmptySimilarUsesCreditedGenresAndOnlyHydratesMatchedArtists() async throws {
    func album(_ id: String, _ genres: [String]) -> [String: Any] {
      [
        "Id": "release-" + id, "Type": "MusicAlbum", "Genres": genres,
        "AlbumArtists": [["Id": id, "Name": id]],
        "ArtistItems": [["Id": "guest", "Name": "Guest"]],
      ]
    }
    let own = [album("fixture-artist-0", ["Chamber", "Folk"]), album("other", ["Rock"])]
    let related = [
      album("canal", ["folk"]), album("unrelated", ["Rock"]), album("fixture-artist-0", ["Folk"]),
      album("juniper", ["Chamber"]), album("juniper", ["Folk"]),
    ]
    let portrait: [String: Any] = [
      "Id": "juniper", "Type": "MusicArtist", "Name": "Juniper Brass",
      "ImageTags": ["Primary": "portrait"],
    ]
    let http = ScriptedHTTP([
      (200, ["Items": []]), (200, ["Items": own]), (200, ["Items": related]),
      (200, ["Items": [portrait, ["Id": "unrelated", "Type": "MusicArtist"]]]),
    ], musicRoot: true)
    var artist = CatalogFixtures.artist(0)
    artist.details = nil
    let results = try await client(http).similarArtists(
      library: "music", artist: artist, isCurrent: { true })
    XCTAssertEqual(results.map(\.id), ["juniper", "canal"])
    XCTAssertEqual(results.first?.imageTag, "portrait")
    XCTAssertEqual(results.last?.title, "canal")
    let requests = await http.requests
    let queries = requests.dropFirst(2).map(query)
    XCTAssertEqual(queries.compactMap { $0["ParentId"] }, ["music", "music", "music"])
    XCTAssertEqual(queries.compactMap { $0["AlbumArtistIds"] }, [artist.id])
    XCTAssertEqual(queries.compactMap { $0["Genres"] }, ["Chamber|Folk"])
    XCTAssertEqual(queries.compactMap { $0["Ids"] }, ["juniper,canal"])
  }

  func testRankedArtistPortraitsUseOneLibraryScopedLookup() async throws {
    let portrait: [String: Any] = [
      "Id": "studio", "Name": "Studio", "Type": "MusicArtist", "ImageTags": ["Primary": "face"],
    ]
    let http = ScriptedHTTP([(200, ["Items": [portrait]])], musicRoot: true)
    let result = try await client(http).catalog(
      CatalogQuery(library: "music", category: .artists, ids: ["studio", "missing"]))
    XCTAssertEqual(result.map(\.imageID), ["studio"])
    XCTAssertEqual(result.first?.imageTag, "face")
    let requests = await http.requests
    let lookups = requests.filter { query($0)["Ids"] != nil }
    XCTAssertEqual(lookups.count, 1)
    let lookup = try XCTUnwrap(lookups.first)
    XCTAssertEqual(lookup.url?.lastPathComponent, "Items")
    XCTAssertEqual(query(lookup)["ParentId"], "music")
    XCTAssertEqual(query(lookup)["Ids"], "studio,missing")
    XCTAssertEqual(query(lookup)["IncludeItemTypes"], "MusicArtist")
  }

  func testRankingsFetchAcrossWindowsAndRejectRetiredLibrary() async throws {
    let browser = MusicBrowser(service: FixtureCatalog(source: URL(fileURLWithPath: "/fixture")))
    defer { browser.retire() }
    await browser.start()
    let scope = browser.scope
    let artists = try await browser.rankingMetadata(
      ["fixture-artist-0", "fixture-artist-5", "unavailable"], category: .artists, scope: scope)
    XCTAssertEqual(artists["fixture-artist-0"]?.imageTag, "portrait")
    XCTAssertEqual(artists["fixture-artist-0"]?.imageID, "fixture-artist-0")
    XCTAssertNotNil(artists["fixture-artist-5"])
    XCTAssertNil(artists["fixture-artist-5"]?.imageID)
    XCTAssertNil(artists["unavailable"])
    let ids = (0..<60).flatMap { CatalogFixtures.tracks(CatalogFixtures.album($0)).map(\.id) }
    XCTAssertGreaterThan(ids.count, CatalogQuery.windowSize)
    let tracks = try await browser.rankingMetadata(ids + ["unavailable"], category: .songs, scope: scope)
    XCTAssertEqual(Set(tracks.keys), Set(ids))
    browser.selectLibrary("fixture-concerts")
    do {
      _ = try await browser.rankingMetadata(ids, category: .songs, scope: scope)
      XCTFail("A retired library must not publish rankings")
    } catch is CancellationError {}
  }

  func testFixtureRequiresVerifiedArtistAndStaysInsideSelectedLibrary() async throws {
    let browser = MusicBrowser(service: FixtureCatalog(source: URL(fileURLWithPath: "/fixture")))
    defer { browser.retire() }
    await browser.start()
    let artist = CatalogFixtures.artist(0)
    let profile = try XCTUnwrap(browser.artistBrowser(artist))
    let before = await profile.similarArtists()
    XCTAssertTrue(before.isEmpty)
    await profile.loadArtistMetadata(artist)
    let related = await profile.similarArtists()
    XCTAssertEqual(related.first?.title, "Mira Sol")
    browser.selectLibrary("fixture-concerts")
    let retired = await profile.similarArtists()
    XCTAssertTrue(retired.isEmpty)
    let other = try XCTUnwrap(browser.artistBrowser(artist))
    await other.loadArtistMetadata(artist)
    let excluded = await other.similarArtists()
    XCTAssertTrue(excluded.isEmpty)
  }

  func testRetiredOrCancelledLookupStopsBeforeFallback() async throws {
    for cancel in [false, true] {
      let http = ScriptedHTTP([(200, ["Items": []])], musicRoot: true)
      let api = try client(http)
      await http.holdNext("Similar")
      addTeardownBlock { await http.release() }
      let browser = MusicBrowser(service: api)
      let lookup = Task {
        try await api.similarArtists(
          library: "music", artist: CatalogFixtures.artist(0), isCurrent: { browser.metadataIsCurrent })
      }
      try await wait { await http.waiting }
      if cancel { lookup.cancel() } else { browser.retire() }
      await http.release()
      do {
        _ = try await lookup.value
        XCTFail("The retired lookup should stop immediately")
      } catch is CancellationError {}
      let paths = await http.paths
      XCTAssertEqual(paths, ["/UserViews", "/Artists/fixture-artist-0/Similar"])
    }
  }

  func testOptionalShelfFailureKeepsArtistButExpiredSessionRetiresAccount() async throws {
    for status in [404, 503, 401] {
      let http = ScriptedHTTP { request in
        let body: String
        switch request.url?.lastPathComponent {
        case "UserViews":
          body = #"{"Items":[{"Type":"CollectionFolder","CollectionType":"music","Id":"music","Name":"Music"}]}"#
        case "fixture-artist-0":
          body = #"{"Id":"fixture-artist-0","Name":"North Window","Type":"MusicArtist"}"#
        case "Similar": return HTTPReply(data: Data(), status: status)
        case "Items" where request.url?.query?.contains("ArtistIds=fixture-artist-0") == true:
          body = #"{"Items":[{"Id":"song","Type":"Audio","ArtistItems":[{"Id":"fixture-artist-0","Name":"North Window"}]}]}"#
        default: body = #"{"Items":[]}"#
        }
        return HTTPReply(data: Data(body.utf8), status: 200)
      }
      let browser = MusicBrowser(service: try client(http))
      defer { browser.retire() }
      await browser.start()
      let artist = CatalogFixtures.artist(0)
      let profile = try XCTUnwrap(browser.artistBrowser(artist))
      await profile.loadArtistMetadata(artist)
      XCTAssertEqual(profile.artistMetadata?.id, artist.id)
      let matches = await profile.similarArtists()
      XCTAssertTrue(matches.isEmpty)
      XCTAssertEqual(browser.authorizedLibrary, status == 401 ? nil : "music")
      XCTAssertEqual(profile.artistMetadata?.id, status == 401 ? nil : artist.id)
    }
  }
}
