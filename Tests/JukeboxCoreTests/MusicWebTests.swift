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
    var graph = MusicWebNeighborhood()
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
    var graph = MusicWebNeighborhood()
    graph.append(item("shared", artists: ["one", "two", "three"]))
    XCTAssertTrue(graph.sharesAlbum("two", "three"))
    for n in 0..<80 { graph.append(item("solo-\(n)")) }
    let overview = graph.marks(in: graph.bounds, zoom: 0.12, lens: .albums)
    XCTAssertTrue(overview.contains { $0.title.hasSuffix("artists") && !$0.covers.isEmpty })
    XCTAssertFalse(overview.contains { $0.title == "0 albums" })
  }

  func testTenThousandAlbumsStayBoundedAtViewportAndOverviewScales() throws {
    var graph = MusicWebNeighborhood()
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
    XCTAssertTrue(
      requests.allSatisfy { $0.library == "music" && $0.includeGenres && $0.category != .songs })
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
          let neighborhood = try model.graph.neighborhood(.unclassified)
          let p = try XCTUnwrap(neighborhood.point(for: "saved-0"))
          let rect = CGRect(x: p.x - 180, y: p.y - 350, width: 360, height: 700)
          XCTAssertTrue(
            neighborhood.marks(in: rect, zoom: 1, lens: .albums).contains {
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

extension MusicWebTests {
  func testGenresKeepSingleAlbumPerNeighborhoodAndOnlyLinkRealRelationships() throws {
    var graph = MusicWebGraph()
    func album(_ id: String, _ tags: [String], _ ids: [String]) -> MusicItem {
      var album = item(id, artists: ids)
      album.details = MusicDetails(genres: tags)
      return album
    }
    graph.append(item("artist"))
    graph.append(album("shared", ["Jazz", "Soul", "JAZZ"], ["artist", "guest"]))
    graph.append(album("folk", ["Folk"], ["artist"]))
    graph.append(album("alone", ["Metal"], []))
    graph.append(album("no tags", [], []))
    graph.append(item("guest"))
    graph.append(item("artistOnly"))
    let jazz = MusicWebGenre.named("jazz")
    XCTAssertEqual(graph.genres[jazz]?.albums, ["shared"])
    XCTAssertEqual(Set(graph.genres(for: "shared")), [jazz, .named("soul")])
    XCTAssertTrue(graph.linkedGenres(for: jazz).contains(.named("folk")))
    XCTAssertTrue(graph.linkedGenres(for: jazz).contains(.named("soul")))
    XCTAssertTrue(graph.linkedGenres(for: .named("metal")).isEmpty)
    XCTAssertEqual(graph.genres[.unclassified]?.artists, ["artistOnly"])
    XCTAssertEqual(Set(try graph.neighborhood(jazz).order), ["shared", "artist", "guest"])
    XCTAssertEqual(graph.genreMarks(in: graph.genreBounds).count, 5)
  }

  func testDenseSiblingsOverlapSlightlyAndLeaveTheirCreditLinesVisible() throws {
    var local = MusicWebNeighborhood()
    local.append(item("artist"))
    for n in 0..<6 { local.append(item("album-\(n)", artists: ["artist"])) }
    let artist = try XCTUnwrap(local.point(for: "artist"))
    let points = try (0..<6).map { try XCTUnwrap(local.point(for: "album-\($0)")) }
    let art = points.map { CGRect(x: $0.x - 32, y: $0.y - 32, width: 64, height: 64) }
    var largest = 0.0
    for (i, frame) in art.enumerated() {
      for other in art.dropFirst(i + 1) {
        let overlap = frame.intersection(other)
        if !overlap.isNull { largest = max(largest, overlap.width * overlap.height / (64 * 64)) }
      }
      let dx = abs(points[i].x - artist.x)
      let dy = abs(points[i].y - artist.y)
      let distance = hypot(dx, dy)
      let visible = distance - 24 - 32 * distance / max(dx, dy)
      XCTAssertGreaterThan(visible, 3)
    }
    XCTAssertGreaterThan(largest, 0.03)
    XCTAssertLessThan(largest, 0.20)
    for zoom in [0.66, 0.8, 1.0, 1.5, 2.8] {
      let side = MusicWebNeighborhood.artworkSize(major: true, zoom: zoom, cluster: false)
      let frames = points.map {
        CGRect(x: $0.x * zoom - side / 2, y: $0.y * zoom - side / 2, width: side, height: side)
      }
      for (i, frame) in frames.enumerated() {
        for adjacent in frames.dropFirst(i + 1) {
          let overlap = frame.intersection(adjacent)
          if !overlap.isNull {
            XCTAssertLessThan(overlap.width * overlap.height / (side * side), 0.20)
          }
        }
      }
    }
  }

  func testThousandsOfGenresFitWithoutThousandsOfArtworkViews() {
    var graph = MusicWebGraph()
    for n in 0..<2000 {
      var album = item("record-\(n)", artists: [])
      album.details = MusicDetails(genres: ["Genre \(n)"])
      graph.append(album)
    }
    let bounds = graph.genreBounds
    let marks = graph.genreMarks(in: bounds, zoom: 360 / bounds.width)
    XCTAssertLessThan(marks.count, 65)
    let total = marks.reduce(0) { sum, mark in
      if case .genre = mark.key { return sum + 1 }
      return sum + (Int(mark.title.split(separator: " ")[0]) ?? 0)
    }
    XCTAssertEqual(total, 2000)
    XCTAssertEqual(
      graph.genreMarks(in: CGRect(x: -40, y: -40, width: 80, height: 80)).first?.key,
      .genre(.named("genre 0")))
  }

  func testTimelineUsesOwnedReleasesAndKeepsCoincidentAndUndatedAlbums() throws {
    var graph = MusicWebGraph()
    for id in ["a", "b"] {
      var artist = item(id)
      artist.details = MusicDetails(year: 1800)
      graph.append(artist)
    }
    for (id, year, ids): (String, Int?, [String]) in [
      ("first", 1990, ["a"]), ("shared", 1990, ["a", "b", "a"]), ("later", 2005, ["a"]),
      ("undated", nil, ["b"]), ("unknown", nil, []),
    ] {
      var album = item(id, artists: ids)
      album.details = MusicDetails(year: year)
      graph.append(album)
    }
    let timeline = try MusicReleaseTimeline(graph)
    XCTAssertEqual(timeline.range, 1990...2005)
    XCTAssertEqual(timeline.artistSpans, ["a": 1990...2005, "b": 1990...1990])
    XCTAssertEqual(timeline.populated, [.year(1990), .year(2005), .undated])
    XCTAssertEqual(timeline.albums(in: .year(1990)).map(\.id), ["first", "shared"])
    XCTAssertEqual(timeline.albums(in: .undated).map(\.id), ["undated", "unknown"])
    XCTAssertEqual(timeline.initial, .year(2005))
    XCTAssertEqual(timeline.count, 17)
    XCTAssertEqual(timeline.year(at: 0.6), 1990.6)
    XCTAssertEqual(timeline.year(at: 2.6), 1992.6)
    XCTAssertEqual(timeline.year(at: 18), 2005)
    XCTAssertEqual(timeline.albumIndex("shared", in: .year(1990)), 1)
    XCTAssertNil(timeline.albumIndex("shared", in: .year(1991)))
    XCTAssertNil(timeline.albumIndex("missing", in: .undated))
    XCTAssertEqual(timeline.albumIndex("unknown", in: .undated), 1)
    XCTAssertEqual(timeline.adjacentRelease(to: .year(1991), forward: false), .year(1990))
    XCTAssertEqual(timeline.adjacentRelease(to: .year(1990), forward: true), .year(2005))
    XCTAssertEqual(timeline.adjacentRelease(to: .year(2005), forward: true), .undated)
    XCTAssertEqual(timeline.adjacentRelease(to: .undated, forward: false), .year(2005))
    XCTAssertNil(timeline.adjacentRelease(to: .undated, forward: true))
    XCTAssertNil(timeline.adjacentRelease(to: .year(1990), forward: false))
    for ordinal in 0..<timeline.count {
      let period = try XCTUnwrap(timeline.period(at: ordinal))
      XCTAssertEqual(timeline.index(of: period), ordinal)
    }
    XCTAssertEqual(timeline.index(of: .year(1991)), 1)
    XCTAssertNil(timeline.period(at: timeline.count))
    XCTAssertNil(timeline.period(at: -1))
    XCTAssertNil(timeline.index(of: .year(1989)))
  }

  func testEntirelyUndatedAndEmptyTimelinesUseNoInventedYears() throws {
    var graph = MusicWebGraph()
    let empty = try MusicReleaseTimeline(graph)
    XCTAssertNil(empty.initial)
    XCTAssertEqual(empty.count, 0)
    graph.append(item("first", artists: []))
    let single = try MusicReleaseTimeline(graph)
    XCTAssertNil(single.range)
    XCTAssertEqual(single.initial, .undated)
    XCTAssertEqual(single.albums(in: .undated).first?.id, "first")
    graph.append(item("second", artists: []))
    let multiple = try MusicReleaseTimeline(graph)
    XCTAssertEqual(multiple.count, 1)
    XCTAssertEqual(multiple.albumIndex("second", in: .undated), 1)
  }

  func testCrowdedYearOccupiesOneStopAndPinchKeepsTheYearUnderTheFinger() throws {
    var graph = MusicWebGraph()
    for n in 0..<2000 {
      var album = item("record-\(n)", artists: ["a"])
      album.details = MusicDetails(year: 2001)
      graph.append(album)
    }
    let timeline = try MusicReleaseTimeline(graph)
    XCTAssertEqual(timeline.count, 1)
    XCTAssertEqual(timeline.period(at: 0), .year(2001))
    let last = try XCTUnwrap(timeline.albums(in: .year(2001)).last)
    XCTAssertEqual(timeline.albumIndex(last.id, in: .year(2001)), 1999)
    XCTAssertNil(timeline.period(at: 1))
    let original = MusicTimelinePosition.offset(anchoring: 1200.25, at: 90, width: 375, spacing: 84)
    let anchor = (original + 90 - 375.0 / 2) / 84
    let zoom = MusicTimelinePosition.spacing(84 * 1.5)
    let offset = MusicTimelinePosition.offset(anchoring: anchor, at: 110, width: 375, spacing: zoom)
    XCTAssertEqual(anchor * zoom + 375.0 / 2 - offset, 110, accuracy: 0.001)
    XCTAssertEqual(MusicTimelinePosition.spacing(0), 12)
    XCTAssertEqual(MusicTimelinePosition.spacing(2000), 180)
  }

  @MainActor func testCollageTracksTheAlbumIdentityWhileMoreReleasesArrive() async throws {
    let model = MusicWebCatalog()
    let period = MusicReleaseTimeline.Period.year(2000)
    func release(_ id: String) -> MusicItem {
      var album = item(id, artists: [])
      album.details = MusicDetails(year: 2000)
      return album
    }
    model.seed([release("b"), release("c")])
    await model.prepareTimeline()
    model.timelinePosition = MusicTimelinePosition(period: period, fraction: -0.25, spacing: 73)
    model.timelineCollage = MusicTimelineCollage(period: period, albumID: "c")
    model.seed([release("a")])
    await model.prepareTimeline()
    XCTAssertEqual(model.timeline?.albumIndex("c", in: period), 2)
    XCTAssertEqual(model.timelineCollage?.albumID, "c")
    XCTAssertEqual(model.timelinePosition.period, period)
    XCTAssertEqual(model.timelinePosition.fraction, -0.25)
    XCTAssertEqual(model.timelinePosition.spacing, 73)
    await model.load(
      library: "fixture", favorites: false, snapshot: nil, initial: [], first: .albums,
      current: { true },
      page: { q in
        q.category == .albums
          ? CatalogPage(items: [release("a"), release("b")], rawCount: 2)
          : CatalogPage(items: [], rawCount: 0)
      }, reject: { _ in false })
    await model.prepareTimeline()
    XCTAssertEqual(model.timelineCollage, MusicTimelineCollage(period: period, albumID: "a"))
  }

  func testCollageFitsOnePageOnBothSidesOfAnUnobstructedRuler() {
    for count in [2, 3, 5, 6] {
      let layout = MusicTimelinePageLayout(
        size: CGSize(width: 375, height: 300), count: count, largeText: false)
      XCTAssertEqual(layout.pages, 1)
      let frames = (0..<count).map(layout.frame(for:))
      let screen = CGRect(origin: .zero, size: layout.size)
      XCTAssertTrue(frames.contains { $0.maxY <= layout.ruler.lowerBound })
      XCTAssertTrue(frames.contains { $0.minY >= layout.ruler.upperBound })
      XCTAssertGreaterThanOrEqual(layout.ruler.upperBound - layout.ruler.lowerBound, 44)
      for (i, frame) in frames.enumerated() {
        XCTAssertTrue(screen.contains(frame))
        XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        XCTAssertTrue(
          frame.maxY <= layout.ruler.lowerBound || frame.minY >= layout.ruler.upperBound)
        XCTAssertTrue(frames.dropFirst(i + 1).allSatisfy { !$0.intersects(frame) })
      }
    }
  }

  func testAlbumPagesRemainHorizontalAndOnlyVisiblePagesRequestLayout() {
    for (size, largeType) in [
      (CGSize(width: 375, height: 300), false), (CGSize(width: 393, height: 320), true),
      (CGSize(width: 667, height: 140), false), (CGSize(width: 834, height: 550), false),
    ] {
      let layout = MusicTimelinePageLayout(size: size, count: 7790, largeText: largeType)
      let last = layout.pages - 1
      XCTAssertEqual(layout.albums(on: last).last, 7789)
      XCTAssertEqual(layout.albums(on: last + 1).count, 0)
      for page in [0, 1, last] {
        let viewport = CGRect(
          x: CGFloat(page) * size.width, y: 0, width: size.width, height: size.height)
        XCTAssertEqual(layout.visibleAlbums(in: viewport), layout.albums(on: page))
        for i in layout.albums(on: page) {
          let frame = layout.frame(for: i)
          XCTAssertTrue(viewport.contains(frame))
          XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
      }
      let swipe = CGRect(x: size.width * 1.5, y: 0, width: size.width, height: size.height)
      XCTAssertEqual(layout.visibleAlbums(in: swipe).count, 2 * layout.capacity)
    }
  }

  func testHapticLandsExactlyAtTheRulerMarkFromEitherSide() {
    var haptics = MusicTimelineHaptics()
    haptics.begin(at: 1989.1)
    XCTAssertNil(haptics.cross(1989.55, at: 1))
    XCTAssertNil(haptics.cross(1989.99, at: 2))
    XCTAssertEqual(haptics.cross(1990, at: 3), .decade)
    XCTAssertNil(haptics.cross(1990.04, at: 4))
    XCTAssertEqual(haptics.cross(1989.98, at: 5), .decade)
    XCTAssertNil(haptics.cross(1989.05, at: 6))
    XCTAssertEqual(haptics.cross(1988.99, at: 7), .year)
  }

  func testTimelineHapticsPrioritizeDecadesInBothDirectionsAndCoalesceFastSwipes() {
    var haptics = MusicTimelineHaptics()
    haptics.begin(at: 1987)
    XCTAssertNil(haptics.cross(1987, at: 1))
    XCTAssertEqual(haptics.cross(1988, at: 1.01), .year)
    XCTAssertNil(haptics.cross(1989, at: 1.02))
    XCTAssertEqual(haptics.cross(1990, at: 1.03), .decade)
    XCTAssertNil(haptics.cross(1991, at: 1.04))
    XCTAssertEqual(haptics.cross(2003, at: 1.20), .decade)
    XCTAssertEqual(haptics.cross(2000, at: 1.40), .decade)
    XCTAssertEqual(haptics.cross(1999, at: 1.60), .year)
    XCTAssertEqual(haptics.cross(1997, at: 1.80), .year)
    XCTAssertEqual(haptics.cross(1989, at: 2), .decade)
    XCTAssertNil(haptics.cross(1970, at: 2.01))
    XCTAssertNil(haptics.cross(nil, at: 2.20))
    XCTAssertNil(haptics.cross(1987, at: 2.40))
    haptics.begin(at: 2020)
    XCTAssertNil(haptics.cross(2020, at: 2.6))
  }
}
