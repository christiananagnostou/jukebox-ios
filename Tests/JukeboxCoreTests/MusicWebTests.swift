import XCTest

@testable import JukeboxCore

final class MusicWebTests: XCTestCase {
  private func item(_ id: String, artists: [String]? = nil) -> MusicItem {
    MusicItem(
      id: id, title: "Shared title", artist: "A display name", album: "", duration: 0,
      number: 0, kind: artists == nil ? "MusicArtist" : "MusicAlbum", imageID: nil, imageTag: nil,
      albumArtistIDs: artists)
  }
  func testOrderOfArrivalKeepsSharedAlbumAndIndependentArtistsReachable() throws {
    var graph = MusicWebGraph()
    let shared = item("record", artists: ["b", "a", "b"])
    graph.append(shared)
    let point = try XCTUnwrap(graph.point(for: "record"))
    graph.append(item("guest"))
    graph.append(item("a"))
    graph.append(item("b"))
    graph.append(item("uncredited", artists: []))
    graph.append(shared)
    XCTAssertEqual(graph.point(for: "record"), point)
    XCTAssertEqual(graph.connected(to: try XCTUnwrap(graph.items["record"])), ["b", "a"])
    XCTAssertEqual(graph.connected(to: item("b")), ["record"])
    XCTAssertTrue(graph.connected(to: item("guest")).isEmpty)
    XCTAssertTrue(graph.sharesAlbum("a", "b"))
    let marks = graph.marks(in: graph.bounds, zoom: 1, lens: .artists)
    XCTAssertEqual(marks.filter { $0.key == .item("record") }.count, 1)
    XCTAssertTrue(marks.contains { $0.key == .item("uncredited") })
    XCTAssertTrue(marks.contains { $0.key == .item("guest") })
    let overview = graph.marks(in: graph.bounds, zoom: 0.5, lens: .albums)
    XCTAssertTrue(
      overview.contains { $0.title == "Albums without artist credits" && $0.count == 1 })
    XCTAssertTrue(
      overview.contains { graph.artist(for: $0.key) == "a" && $0.covers.first?.id == "record" })
    XCTAssertEqual(Set(graph.order).count, 5)
  }

  func testCoCreditsConnectEveryPairAndArtistOnlyRegionsStayVisible() {
    var graph = MusicWebGraph()
    graph.append(item("shared", artists: ["one", "two", "three"]))
    XCTAssertTrue(graph.sharesAlbum("two", "three"))
    for n in 0..<80 { graph.append(item("solo-\(n)")) }
    let overview = graph.marks(in: graph.bounds, zoom: 0.12, lens: .albums)
    XCTAssertTrue(overview.contains { $0.title.hasSuffix("artists") && !$0.covers.isEmpty })
    XCTAssertFalse(overview.contains { $0.title == "0 albums" })
  }

  func testTenThousandAlbumsStayBoundedAtViewportAndOverviewScales() throws {
    var graph = MusicWebGraph()
    for n in 0..<1000 { graph.append(item("artist-\(n)")) }
    for n in 0..<10000 { graph.append(item("album-\(n)", artists: ["artist-\(n%1000)"])) }
    XCTAssertEqual(graph.items.count, 11000)
    let overview = graph.marks(in: graph.bounds, zoom: 360 / graph.bounds.width, lens: .albums)
    XCTAssertLessThan(overview.count, 65)
    XCTAssertTrue(overview.allSatisfy { graph.bounds.contains($0.point) })
    XCTAssertEqual(
      overview.filter { $0.title.hasSuffix("albums") || $0.title.hasSuffix("album") }
        .compactMap { Int($0.title.split(separator: " ")[0]) }.reduce(0, +), 10000)
    var elapsed: [UInt64] = []
    for n in 0..<200 {
      let id = "album-\(n*49)"
      let p = try XCTUnwrap(graph.point(for: id))
      let rect = CGRect(x: p.x - 250, y: p.y - 450, width: 500, height: 900)
      let start = DispatchTime.now().uptimeNanoseconds
      let visible = graph.marks(in: rect, zoom: 1, lens: .albums)
      elapsed.append(DispatchTime.now().uptimeNanoseconds - start)
      XCTAssertTrue(visible.contains { $0.key == .item(id) })
      XCTAssertLessThan(visible.count, 90)
    }
    print(
      "MUSIC-WEB items=11000 viewport_queries=200 p50_us=\(elapsed.sorted()[99]/1000) p95_us=\(elapsed.sorted()[189]/1000) overview_marks=\(overview.count)"
    )
  }

  @MainActor func testPagesResumeFromAcceptedOffsetAndDiscardRemovedCachedItems() async throws {
    let model = MusicWebCatalog()
    let album = item("one", artists: ["artist"])
    let stale = item("stale", artists: [])
    var requests: [CatalogQuery] = []
    var fail = true
    let page: (CatalogQuery) async throws -> CatalogPage = { q in
      requests.append(q)
      if q.category == .artists {
        if fail { throw ClientError.invalidResponse }
        return CatalogPage(items: [self.item("artist")], rawCount: 1)
      }
      return q.offset == 0
        ? CatalogPage(items: [album], rawCount: 40) : CatalogPage(items: [], rawCount: 0)
    }
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [stale], first: .albums,
      current: { true }, page: page, reject: { _ in false })
    guard case .failed = model.phase else { return XCTFail("Expected retryable error") }
    XCTAssertNotNil(model.graph.items["one"])
    fail = false
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .albums,
      current: { true }, page: page, reject: { _ in false })
    XCTAssertEqual(model.phase, .ready)
    XCTAssertNil(model.graph.items["stale"])
    XCTAssertEqual(requests.map(\.offset), [0, 0, 0, 40])
    XCTAssertTrue(requests.allSatisfy { $0.library == "music" && $0.category != .songs })
    let before = requests.count
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .artists,
      current: { true }, page: page, reject: { _ in false })
    XCTAssertEqual(requests.count, before)
  }

  @MainActor func testRetiredScopeDropsDelayedResponseAndRepeatedPageStops() async {
    let model = MusicWebCatalog()
    var current = true
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .albums,
      current: { current },
      page: { _ in
        current = false
        return CatalogPage(items: [self.item("late", artists: [])], rawCount: 1)
      },
      reject: { _ in false })
    XCTAssertTrue(model.graph.isEmpty)
    var reads = 0
    await model.load(
      library: "music", favorites: true, snapshot: nil, initial: [], first: .albums,
      current: { true },
      page: { q in
        reads += 1
        XCTAssertTrue(q.options.favoritesOnly)
        return q.category == .artists
          ? CatalogPage(items: [], rawCount: 0)
          : CatalogPage(items: [self.item("loop", artists: [])], rawCount: 40)
      }, reject: { _ in false })
    XCTAssertEqual(reads, 3)
    guard case .failed = model.phase else { return XCTFail("Repeated page should offer retry") }
  }

  @MainActor func testTwentyDiskBackedOpensShowTheSeedBeforeTheFirstNetworkResult() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = try LibraryStorage(directory: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    let account = String(repeating: "b", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    let seed = (0..<MusicWebSeed.limit).map { item("saved-\($0)", artists: ["credit-\($0 % 40)"]) }
    try await storage.saveMusicWeb(seed, access: access, library: "music")
    var samples: [UInt64] = []
    for _ in 0..<20 {
      let model = MusicWebCatalog()
      let start = DispatchTime.now().uptimeNanoseconds
      await model.load(
        library: "music", favorites: false, snapshot: access, initial: [], first: .albums,
        current: { true },
        page: { _ in
          let p = try XCTUnwrap(model.graph.point(for: "saved-0"))
          let rect = CGRect(x: p.x - 180, y: p.y - 350, width: 360, height: 700)
          XCTAssertTrue(
            model.graph.marks(in: rect, zoom: 1, lens: .albums).contains {
              $0.key == .item("saved-0")
            })
          samples.append(DispatchTime.now().uptimeNanoseconds - start)
          throw URLError(.notConnectedToInternet)
        }, reject: { _ in false })
      XCTAssertEqual(model.graph.items.count, MusicWebSeed.limit)
    }
    XCTAssertEqual(samples.count, 20)
    print(
      "MUSIC-WEB saved_records=\(seed.count) fresh_models=20 cached_first_viewport_p50_us=\(samples.sorted()[9]/1000) p95_us=\(samples.sorted()[18]/1000)"
    )
  }

  @MainActor func testSavedWebRequiresCurrentAccountLeaseAndAuthorizedRoot() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    try await storage.saveMusicWeb([item("one", artists: [])], access: access, library: "music")
    let saved = try await storage.savedMusicWeb(access, library: "music")
    XCTAssertEqual(saved?.map(\.id), ["one"])
    let other = try await storage.savedMusicWeb(access, library: "other")
    XCTAssertNil(other)
    try await storage.retainCatalogLibraries([], access: access)
    let revoked = try await storage.savedMusicWeb(access, library: "music")
    XCTAssertNil(revoked)
    _ = await storage.lease(account: account)
    try await storage.saveMusicWeb([item("obsolete")], access: access, library: "music")
    let expired = try await storage.savedMusicWeb(access, library: "music")
    XCTAssertNil(expired)
  }
}
