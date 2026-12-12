import XCTest

@testable import JukeboxCore

final class MusicTimelineTests: XCTestCase {
  private func item(_ id: String, artists: [String]? = nil) -> MusicItem {
    MusicItem(
      id: id, title: "Shared title", artist: "A display name", album: "", duration: 0,
      number: 0, kind: artists == nil ? "MusicArtist" : "MusicAlbum", imageID: nil, imageTag: nil,
      albumArtistIDs: artists)
  }
  @MainActor func testPagesResumeFromAcceptedOffsetAndDiscardRemovedCachedItems() async throws {
    let model = MusicTimelineCatalog()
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
    XCTAssertNotNil(model.items["one"])
    fail = false
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .albums,
      current: { true }, page: page, reject: { _ in false })
    XCTAssertEqual(model.phase, .ready)
    XCTAssertNil(model.items["stale"])
    XCTAssertEqual(requests.map(\.offset), [0, 0, 0, 40])
    XCTAssertTrue(
      requests.allSatisfy { $0.library == "music" && $0.category != .songs })
    let before = requests.count
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .artists,
      current: { true }, page: page, reject: { _ in false })
    XCTAssertEqual(requests.count, before)
  }

  @MainActor func testRetiredScopeDropsDelayedResponseAndRepeatedPageStops() async {
    let model = MusicTimelineCatalog()
    var current = true
    await model.load(
      library: "music", favorites: false, snapshot: nil, initial: [], first: .albums,
      current: { current },
      page: { _ in
        current = false
        return CatalogPage(items: [self.item("late", artists: [])], rawCount: 1)
      },
      reject: { _ in false })
    XCTAssertTrue(model.items.isEmpty)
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
    let seed = (0..<MusicTimelineSeed.limit).map {
      item("saved-\($0)", artists: ["credit-\($0 % 40)"])
    }
    try await storage.saveTimelineSeed(seed, access: access, library: "music")
    var samples: [UInt64] = []
    for _ in 0..<20 {
      let model = MusicTimelineCatalog()
      let start = DispatchTime.now().uptimeNanoseconds
      await model.load(
        library: "music", favorites: false, snapshot: access, initial: [], first: .albums,
        current: { true },
        page: { _ in
          await model.prepareTimeline()
          let timeline = try XCTUnwrap(model.timeline)
          XCTAssertEqual(timeline.albums(in: .undated).count, seed.count)
          XCTAssertNotNil(timeline.albumIndex("saved-0", in: .undated))
          samples.append(DispatchTime.now().uptimeNanoseconds - start)
          throw URLError(.notConnectedToInternet)
        }, reject: { _ in false })
      XCTAssertEqual(model.items.count, MusicTimelineSeed.limit)
    }
    XCTAssertEqual(samples.count, 20)
    print(
      "TIMELINE saved_records=\(seed.count) fresh_models=20 cached_release_index_p50_us=\(samples.sorted()[9]/1000) p95_us=\(samples.sorted()[18]/1000)"
    )
  }

  @MainActor func testInvalidTimelineRecordsCannotReplaceAUsableSavedCatalog() async throws {
    let valid = [item("album", artists: []), item("artist")]
    let invalid = [item(""), CatalogFixtures.tracks(CatalogFixtures.album(0))[0]]
    let model = MusicTimelineCatalog()
    model.seed(valid + invalid)
    XCTAssertEqual(Set(model.items.keys), Set(valid.map(\.id)))

    let storage = LibraryStorage()
    let account = String(repeating: "c", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    try await storage.saveTimelineSeed(valid, access: access, library: "music")
    for record in invalid {
      let malformed = valid + [record]
      XCTAssertNil(
        MusicTimelineSeed(version: 1, library: "music", items: malformed).accepted(for: "music"))
      try await storage.saveTimelineSeed(malformed, access: access, library: "music")
      let saved = try await storage.savedTimelineSeed(access, library: "music")
      XCTAssertEqual(saved, valid)
    }
  }

  @MainActor func testSavedSeedRequiresCurrentAccountLeaseAndAuthorizedRoot() async throws {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    try await storage.saveTimelineSeed([item("one", artists: [])], access: access, library: "music")
    let saved = try await storage.savedTimelineSeed(access, library: "music")
    XCTAssertEqual(saved?.map(\.id), ["one"])
    let other = try await storage.savedTimelineSeed(access, library: "other")
    XCTAssertNil(other)
    try await storage.retainCatalogLibraries([], access: access)
    let revoked = try await storage.savedTimelineSeed(access, library: "music")
    XCTAssertNil(revoked)
    _ = await storage.lease(account: account)
    try await storage.saveTimelineSeed([item("obsolete")], access: access, library: "music")
    let expired = try await storage.savedTimelineSeed(access, library: "music")
    XCTAssertNil(expired)
  }
  @MainActor func testUpgradeMovesOnlyTheMatchingCatalogAndPrefersTheCurrentSeed() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let storage = try LibraryStorage(directory: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    let account = String(repeating: "c", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    let cache = folder.appendingPathComponent(account + ".playlists")
    func previous(_ root: String) -> URL { cache.appendingPathComponent(root + ".web") }
    func current(_ root: String) -> URL { cache.appendingPathComponent(root + ".timeline") }
    let manager = FileManager.default
    for root in ["open", "keep", "newer", "revoked"] {
      try await storage.saveTimelineSeed(
        [item(root, artists: ["credit"])], access: access, library: root)
      try manager.moveItem(at: current(root), to: previous(root))
    }
    let other = cache.appendingPathComponent("keep.plist")
    let marker = Data([1, 2, 3])
    try marker.write(to: other)
    let expired = access
    let live = CatalogSnapshotAccess(
      storage: storage, account: account, lease: await storage.lease(account: account))
    let rejected = try await storage.savedTimelineSeed(expired, library: "open")
    XCTAssertNil(rejected)
    XCTAssertTrue(manager.fileExists(atPath: previous("open").path))
    let opened = try await storage.savedTimelineSeed(live, library: "open")
    XCTAssertEqual(opened?.map(\.id), ["open"])
    XCTAssertFalse(manager.fileExists(atPath: previous("open").path))
    try await storage.saveTimelineSeed([item("new")], access: live, library: "newer")
    try await storage.retainCatalogLibraries(["keep", "newer", "open"], access: live)
    try await storage.retainCatalogLibraries(["keep", "newer", "open"], access: live)
    let kept = try await storage.savedTimelineSeed(live, library: "keep")
    let recent = try await storage.savedTimelineSeed(live, library: "newer")
    let revoked = try await storage.savedTimelineSeed(live, library: "revoked")
    XCTAssertEqual(kept?.first?.albumArtistIDs, ["credit"])
    XCTAssertEqual(recent?.map(\.id), ["new"])
    XCTAssertNil(revoked)
    for root in ["open", "keep", "newer", "revoked"] {
      XCTAssertFalse(manager.fileExists(atPath: previous(root).path))
    }
    XCTAssertEqual(try Data(contentsOf: other), marker)
  }

  func testTimelineUsesOwnedReleasesAndKeepsCoincidentAndUndatedAlbums() throws {
    var records: [MusicItem] = []
    for id in ["a", "b"] {
      var artist = item(id)
      artist.details = MusicDetails(year: 1800)
      records.append(artist)
    }
    for (id, year, ids): (String, Int?, [String]) in [
      ("first", 1990, ["a"]), ("shared", 1990, ["a", "b", "a"]), ("later", 2005, ["a"]),
      ("undated", nil, ["b"]), ("unknown", nil, []),
    ] {
      var album = item(id, artists: ids)
      album.details = MusicDetails(year: year)
      records.append(album)
    }
    let timeline = try MusicReleaseTimeline(records)
    XCTAssertEqual(timeline.range, 1990...2005)
    XCTAssertEqual(timeline.artistSpans, ["a": 1990...2005, "b": 1990...1990])
    XCTAssertEqual(timeline.populated, [.year(1990), .year(2005), .undated])
    XCTAssertEqual(timeline.albums(in: .year(1990)).map(\.id), ["first", "shared"])
    XCTAssertEqual(timeline.albums(in: .undated).map(\.id), ["undated", "unknown"])
    XCTAssertEqual(timeline.initial, .year(2005))
    XCTAssertEqual(timeline.overviewCount, 2)
    XCTAssertEqual(timeline.nearestRelease(at: 1), .year(2005))
    XCTAssertEqual(timeline.period(at: 2), .undated)
    XCTAssertEqual(timeline.count, 3)
    XCTAssertEqual(timeline.year(at: 0.6), 2005)
    XCTAssertEqual(timeline.year(at: 2.6), 2005)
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
    XCTAssertNil(timeline.index(of: .year(1991)))
    XCTAssertNil(timeline.period(at: timeline.count))
    XCTAssertNil(timeline.period(at: -1))
    XCTAssertNil(timeline.index(of: .year(1989)))
  }

  func testEntirelyUndatedAndEmptyTimelinesUseNoInventedYears() throws {
    var records: [MusicItem] = []
    let empty = try MusicReleaseTimeline(records)
    XCTAssertNil(empty.initial)
    XCTAssertEqual(empty.count, 0)
    records.append(item("first", artists: []))
    let single = try MusicReleaseTimeline(records)
    XCTAssertNil(single.range)
    XCTAssertEqual(single.initial, .undated)
    XCTAssertEqual(single.albums(in: .undated).first?.id, "first")
    records.append(item("second", artists: []))
    let multiple = try MusicReleaseTimeline(records)
    XCTAssertEqual(multiple.count, 1)
    XCTAssertEqual(multiple.albumIndex("second", in: .undated), 1)
  }

  func testCrowdedYearOccupiesOneStop() throws {
    var records: [MusicItem] = []
    for n in 0..<2000 {
      var album = item("record-\(n)", artists: ["a"])
      album.details = MusicDetails(year: 2001)
      records.append(album)
    }
    let timeline = try MusicReleaseTimeline(records)
    XCTAssertEqual(timeline.count, 1)
    XCTAssertEqual(timeline.period(at: 0), .year(2001))
    let last = try XCTUnwrap(timeline.albums(in: .year(2001)).last)
    XCTAssertEqual(timeline.albumIndex(last.id, in: .year(2001)), 1999)
    XCTAssertNil(timeline.period(at: 1))
  }

  @MainActor func testCollageTracksTheAlbumIdentityWhileMoreReleasesArrive() async throws {
    let model = MusicTimelineCatalog()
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

  func testReleaseOverviewAllocatesSpaceOnlyToPopulatedYears() throws {
    let empty = try MusicReleaseTimeline([MusicItem]())
    XCTAssertNil(empty.nearestRelease(at: 0.5))
    XCTAssertTrue(empty.histogram.isEmpty)
    var records: [MusicItem] = []
    for year in [1900, 1910, 2020, 2020] {
      var album = item(String(records.count), artists: [])
      album.details = MusicDetails(year: year)
      records.append(album)
    }
    let timeline = try MusicReleaseTimeline(records)
    XCTAssertEqual(timeline.histogram.count, 3)
    XCTAssertEqual(timeline.histogram.last, 1)
    XCTAssertEqual(timeline.nearestRelease(at: -1), .year(1900))
    XCTAssertEqual(timeline.nearestRelease(at: 0.25), .year(1910))
    XCTAssertEqual(timeline.nearestRelease(at: 0.9), .year(2020))
    XCTAssertEqual(timeline.nearestRelease(at: 2), .year(2020))
    XCTAssertNil(timeline.nearestRelease(at: .nan))
    let undated = try MusicReleaseTimeline([item("single", artists: [])])
    XCTAssertEqual(undated.nearestRelease(at: 0.5), .undated)
  }
}
