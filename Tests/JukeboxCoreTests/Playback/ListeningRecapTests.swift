import XCTest

@testable import JukeboxCore

@MainActor final class ListeningRecapTests: XCTestCase {
  func testWindowIncludesSilentDaysExcludesFutureAndFindsStreaksAcrossDevices() throws {
    let now = try XCTUnwrap(ListeningDay.parse("2026-12-05"))
    let month = ListeningWindow(.month, now: now)
    let mac = ListeningDevice(deviceId: "a", name: "Mac", kind: .desktop, days: [
      .init(date: "2026-11-01", listenedMs: 300_000), .init(date: "2026-12-02", listenedMs: 150_000),
      .init(date: "2026-12-03", listenedMs: 120_000), .init(date: "2026-12-06", listenedMs: 900_000)])
    let phone = ListeningDevice(deviceId: "b", name: "Phone", kind: .phone, days: [
      .init(date: "2026-12-03", listenedMs: 90_000), .init(date: "2026-12-04", listenedMs: 60_000)])
    let devices = ListeningSeries.devices(phone: phone, peers: [mac, phone], window: month)
    let all = ListeningOverview(devices, selecting: nil, window: month)
    XCTAssertEqual(all.total, 420_000)
    XCTAssertEqual(all.previous, 300_000)
    XCTAssertEqual(all.average, 84_000)
    XCTAssertEqual(all.activeDays, 3)
    XCTAssertEqual(all.longestStreak, 3)
    XCTAssertEqual(all.endingStreak, 3)
    XCTAssertEqual(all.peak, 2)
    XCTAssertEqual(all.topDays.map(\.id), ["2026-12-03", "2026-12-02", "2026-12-04"])
    XCTAssertEqual(all.record?.id, "2026-11-01")
    XCTAssertGreaterThanOrEqual(all.scale, 210_000)
    let desktop = ListeningOverview(devices, selecting: mac.id, window: month)
    XCTAssertEqual(desktop.endingStreak, 0)
    XCTAssertEqual(desktop.total, 270_000)
    XCTAssertEqual(desktop.peak, 1)
    let empty = ListeningOverview([], selecting: nil, window: month)
    XCTAssertNil(empty.peak)
    XCTAssertEqual(empty.average, 0)
    XCTAssertEqual(empty.endingStreak, 0)
    XCTAssertTrue(empty.topDays.isEmpty)
    let year = ListeningWindow(.year, now: now)
    XCTAssertEqual(ListeningOverview([year.series(phone)], selecting: nil, window: year).average, 12_500)
  }

  func testSelectedPeerCanKeepDailyTotalsAfterRevokingSongRankings() throws {
    let mac = ListeningDevice(deviceId: String(repeating: "a", count: 32), name: "Studio", kind: .desktop, days: [
      .init(date: "2026-04-15", listenedMs: 120_000)])
    let phone = RankingExchange.Device(deviceId: String(repeating: "b", count: 32), items: [])
    let before = RankingExchange(enabled: true, devices: [.init(deviceId: mac.id, items: []), phone], partial: nil)
    let after = RankingExchange(enabled: true, devices: [phone], partial: nil)
    try after.validate(for: [mac.id, phone.deviceId])
    let prior = ListeningHighlights.Sources(before)
    let current = ListeningHighlights.Sources(after)
    XCTAssertTrue(prior.permits(mac))
    XCTAssertFalse(current.permits(mac))
    let week = ListeningWindow(.week, now: try XCTUnwrap(ListeningDay.parse("2026-04-16")))
    XCTAssertEqual(week.series(mac).total, 120_000)
    XCTAssertFalse(current.retains(prior))
    XCTAssertTrue(current.permits(nil))
    XCTAssertTrue(prior.retains(current))
  }

  func testMergedRankingsUseQualifiedPlaysWithTimeTiebreakAndThirtyDayReturns() throws {
    let now = try XCTUnwrap(ListeningDay.parse("2026-04-16"))
    let a = CatalogFixtures.tracks(CatalogFixtures.album(0))[0]
    let b = CatalogFixtures.tracks(CatalogFixtures.album(1))[0]
    let c = CatalogFixtures.tracks(CatalogFixtures.album(2))[0]
    let tracks = [a.id: a, b.id: b, c.id: c]
    let items = ListeningItems(items: [
      .init(date: "2026-03-03", itemId: a.id, listenedMs: 200, plays: 1),
      .init(date: "2026-03-04", itemId: c.id, listenedMs: 0, plays: 1),
      .init(date: "2026-04-02", itemId: a.id, listenedMs: 90_000, plays: 1),
      .init(date: "2026-04-02", itemId: a.id, listenedMs: 60_000, plays: 1),
      .init(date: "2026-04-02", itemId: b.id, listenedMs: 70_000, plays: 2),
      .init(date: "2026-04-02", itemId: c.id, listenedMs: 60_000, plays: 1),
      .init(date: "2026-04-10", itemId: c.id, listenedMs: 4_000, plays: 0),
      .init(date: "2026-04-17", itemId: c.id, listenedMs: 90_000, plays: 7),
    ])
    let results = ListeningHighlights(window: .init(.month, now: now), items: items, tracks: tracks)
    XCTAssertEqual(results.songs.map(\.id), [a.id, b.id, c.id])
    XCTAssertEqual(results.plays, 5)
    XCTAssertEqual(results.artists.count, 3)
    XCTAssertEqual(results.discovered.map(\.id), [try XCTUnwrap(b.artistCredits?.first?.id)])
    XCTAssertEqual(results.rediscovered.map(\.id), [try XCTUnwrap(a.albumID)])
    XCTAssertEqual(results.rediscovered.first?.plays, 2)
    var known = tracks
    XCTAssertEqual(results.missingAlbums(in: known), Set([a, b, c].compactMap(\.albumID)))
    known[try XCTUnwrap(a.albumID)] = CatalogFixtures.album(0)
    XCTAssertEqual(results.missingAlbums(in: known), Set([b, c].compactMap(\.albumID)))
    known[try XCTUnwrap(b.albumID)] = CatalogFixtures.album(1)
    known[try XCTUnwrap(c.albumID)] = CatalogFixtures.album(2)
    XCTAssertTrue(results.missingAlbums(in: known).isEmpty)
    XCTAssertFalse(results.partial)
    let resultsWithGaps = ListeningHighlights(window: .init(.month, now: now), items: items, tracks: [b.id: b])
    XCTAssertTrue(resultsWithGaps.partial)
    XCTAssertEqual(resultsWithGaps.plays, 2)
  }

  func testShortListensBreakAlbumAndArtistTiesOnBothColdAndWarmLoads() async throws {
    let window = ListeningWindow(.week, now: try XCTUnwrap(ListeningDay.parse("2026-04-16")))
    let a = CatalogFixtures.tracks(CatalogFixtures.album(0))
    let b = CatalogFixtures.tracks(CatalogFixtures.album(1))
    let items = ListeningItems(items: [
      .init(date: "2026-04-10", itemId: b[1].id, listenedMs: 3_000, plays: 0),
      .init(date: "2026-04-13", itemId: a[0].id, listenedMs: 10_000, plays: 1),
      .init(date: "2026-04-14", itemId: b[0].id, listenedMs: 12_000, plays: 1),
      .init(date: "2026-04-15", itemId: a[1].id, listenedMs: 4_000, plays: 0),
      .init(date: "2026-04-16", itemId: a[1].id, listenedMs: 1_000, plays: 0),
      .init(date: "2026-04-17", itemId: b[2].id, listenedMs: 8_000, plays: 0),
    ])
    let tracks = Dictionary(uniqueKeysWithValues: (a + b).map { ($0.id, $0) })
    let requested = await ListeningHighlights.trackIDs(items, window: window, known: [:])
    XCTAssertEqual(requested, [a[0].id, b[0].id, a[1].id])
    let warmRequest = await ListeningHighlights.trackIDs(items, window: window, known: tracks)
    XCTAssertTrue(warmRequest.isEmpty)
    let cold = ListeningHighlights(
      window: window, items: items, tracks: tracks.filter { requested.contains($0.key) })
    let warm = ListeningHighlights(window: window, items: items, tracks: tracks)
    XCTAssertEqual(cold.albums, warm.albums)
    XCTAssertEqual(cold.artists, warm.artists)
    XCTAssertEqual(cold.albums.map(\.listenedMs), [15_000, 12_000])
    XCTAssertEqual(cold.artists.map(\.listenedMs), [15_000, 12_000])
    XCTAssertEqual(cold.songs.map(\.id), [b[0].id, a[0].id])
    XCTAssertEqual(cold.plays, 2)
    XCTAssertFalse(cold.partial)
    let unavailable = ListeningHighlights(
      window: window, items: items, tracks: tracks.filter { $0.key != a[1].id })
    XCTAssertTrue(unavailable.partial)
    XCTAssertEqual(unavailable.songs, cold.songs)
  }

  func testEmptyRankingPeriodDoesNotReportDeliberatelyUnrequestedHistoryAsMissing() async throws {
    let window = ListeningWindow(.week, now: try XCTUnwrap(ListeningDay.parse("2026-04-16")))
    var items = ListeningItems(items: [
      .init(date: "2026-04-12", itemId: "earlier", listenedMs: 35_000, plays: 1),
      .init(date: "2026-04-13", itemId: "preview", listenedMs: 4_000, plays: 0),
    ])
    let requested = await ListeningHighlights.trackIDs(items, window: window, known: [:])
    XCTAssertTrue(requested.isEmpty)
    let result = ListeningHighlights(window: window, items: items, tracks: [:])
    XCTAssertEqual(result.plays, 0)
    XCTAssertFalse(result.partial)
    items.partial = true
    XCTAssertTrue(ListeningHighlights(window: window, items: items, tracks: [:]).partial)
  }

  func testRediscoveryUsesTheSamePeriodCountsRegardlessOfDeviceOrder() throws {
    let window = ListeningWindow(.year, now: try XCTUnwrap(ListeningDay.parse("2026-04-16")))
    let album = CatalogFixtures.tracks(CatalogFixtures.album(0))
    let known = Dictionary(uniqueKeysWithValues: album.map { ($0.id, $0) })
    let earlier = ListeningItem(date: "2026-01-02", itemId: album[0].id, listenedMs: 90_000, plays: 2)
    let skipped = ListeningItem(date: "2026-02-01", itemId: album[1].id, listenedMs: 4_000, plays: 0)
    let returned = ListeningItem(date: "2026-02-01", itemId: album[0].id, listenedMs: 50_000, plays: 1)
    for rows in [[earlier, skipped, returned], [returned, skipped, earlier]] {
      let report = ListeningHighlights(window: window, items: .init(items: rows), tracks: known)
      XCTAssertEqual(report.rediscovered, report.albums)
      XCTAssertEqual(report.rediscovered.first?.plays, 3)
      XCTAssertEqual(report.rediscovered.first?.listenedMs, 144_000)
    }
  }

  func testRediscoveryNeedsMetadataEvenOutsideTheTopSixAlbums() throws {
    let now = try XCTUnwrap(ListeningDay.parse("2026-04-16"))
    let albums = (0...6).map { CatalogFixtures.album($0) }
    let songs = albums.map { CatalogFixtures.tracks($0)[0] }
    let tracks = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
    var items = ListeningItems(items: songs.map {
      .init(date: "2026-04-02", itemId: $0.id, listenedMs: 60_000, plays: $0.id == songs[6].id ? 1 : 2)
    })
    items.items.append(.init(date: "2026-03-03", itemId: songs[6].id, listenedMs: 60_000, plays: 1))
    let results = ListeningHighlights(window: .init(.month, now: now), items: items, tracks: tracks)
    var known = Dictionary(uniqueKeysWithValues: albums.prefix(6).map { ($0.id, $0) })
    XCTAssertEqual(Set(results.albums.map(\.id)), Set(known.keys))
    XCTAssertEqual(results.missingAlbums(in: known), [albums[6].id])
    known[albums[6].id] = albums[6]
    XCTAssertTrue(results.missingAlbums(in: known).isEmpty)
  }

  func testLegacyPlaysAndDailyTimeMergeAndOnlyCanonicalIDsLeaveThePhone() throws {
    let now = try XCTUnwrap(ListeningDay.parse("2026-12-19"))
    let id = UUID().uuidString
    var history = ListeningHistory(plays: [
      .init(song: id, album: "album", date: now), .init(song: "named-file", album: nil, date: now)])
    history.elapsed = ["2026-12-19": [playlistTrackKey(id): 61.25], "2026-12-18": [id: 0.5],
      "2026-12-20": [id: 9], "2021-12-19": [id: 1]]
    let report = ListeningItems.combining([history], forSharing: true, now: now)
    XCTAssertEqual(report.items, [
      .init(date: "2026-12-19", itemId: playlistTrackKey(id), listenedMs: 61_250, plays: 1),
      .init(date: "2026-12-18", itemId: playlistTrackKey(id), listenedMs: 500, plays: 0)])
    XCTAssertEqual(ListeningItems.combining([history], forSharing: false, now: now).items.count, 3)
  }

  func testBoundedExportPreservesTheNewestTenThousandDistinctSongs() async throws {
    let now = try XCTUnwrap(ListeningDay.parse("2026-12-19"))
    let tracks = (1...10_001).map { value in
      ListeningHistory.Play(song: String(format: "%032x", value), album: nil,
        date: value == 1 ? now.addingTimeInterval(-86_400) : now)
    }
    let rows = ListeningItems.combining([ListeningHistory(plays: tracks)], forSharing: true, now: now)
    XCTAssertTrue(rows.partial)
    XCTAssertEqual(rows.items.count, 10_000)
    XCTAssertEqual(rows.items.first?.itemId, tracks[1].song)
    XCTAssertEqual(rows.items.last?.itemId, tracks.last?.song)
    let fullSize = try JSONEncoder().encode(rows.items).count
    XCTAssertLessThan(fullSize, DesktopClient.rankingLimit)
    let first = await rows.changes(since: nil)
    XCTAssertEqual(first, rows)
    let idle = await rows.changes(since: rows)
    XCTAssertTrue(idle.items.isEmpty)
    XCTAssertTrue(idle.partial)
    var next = rows
    next.items[100].listenedMs += 12_345
    let changed = await next.changes(since: rows)
    XCTAssertEqual(changed.items, [next.items[100]])
    XCTAssertTrue(changed.partial)
    let changedSize = try JSONEncoder().encode(changed.items).count
    XCTAssertLessThan(changedSize * 9_000, fullSize)
  }

  func testRejectsUnannouncedDeviceDuplicateAndInvalidDailyRows() throws {
    let id = String(repeating: "a", count: 32)
    let valid = ListeningItem(date: "2026-12-20", itemId: id, listenedMs: 0, plays: 1)
    let device = RankingExchange.Device(deviceId: id, items: [valid])
    let report = RankingExchange(enabled: true, devices: [device], partial: nil)
    try report.validate(for: [id])
    XCTAssertThrowsError(try report.validate(for: ["different"]))
    for invalid in [[valid, valid], [.init(date: "2026-02-29", itemId: id, listenedMs: 1, plays: 0)],
                    [.init(date: valid.date, itemId: id, listenedMs: -1, plays: 0)],
                    [.init(date: valid.date, itemId: id, listenedMs: 0, plays: 0)],
                    [.init(date: valid.date, itemId: "secret", listenedMs: 10, plays: 1)]] {
      let rows = RankingExchange.Device(deviceId: id, items: invalid)
      XCTAssertThrowsError(try RankingExchange(enabled: true, devices: [rows], partial: nil).validate(for: [id]))
    }
  }
}
