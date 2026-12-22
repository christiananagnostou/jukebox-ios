import XCTest

@testable import JukeboxCore

@MainActor final class ListeningHistoryTests: XCTestCase, StoreTestSupport {
  func testRollingCalendarWindowsRankByPlayCountThenRecencyThenID() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10)))
    let now = today.addingTimeInterval(7_200)
    let week = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: today))
    let month = try XCTUnwrap(calendar.date(byAdding: .day, value: -29, to: today))
    let year = try XCTUnwrap(calendar.date(byAdding: .day, value: -364, to: today))
    let history = ListeningHistory(plays: [
      .init(song: "b", album: "record", date: now),
      .init(song: "a", album: "record", date: week),
      .init(song: "c", album: nil, date: now),
      .init(song: "a", album: "record", date: today),
      .init(song: "d", album: nil, date: week),
      .init(song: "f", album: nil, date: week.addingTimeInterval(-1)),
      .init(song: "e", album: "other", date: month),
      .init(song: "e", album: "other", date: month.addingTimeInterval(-1)),
      .init(song: "g", album: nil, date: year),
      .init(song: "g", album: nil, date: year.addingTimeInterval(-1)),
      .init(song: "g", album: nil, date: now.addingTimeInterval(1)),
    ])
    let summary = history.summary(for: .week, now: now, calendar: calendar)
    XCTAssertEqual(summary.activeDays, 2)
    XCTAssertEqual(summary.plays, 5)
    XCTAssertEqual(summary.topSongs.map(\.id), ["a", "b", "c", "d"])
    XCTAssertEqual(summary.topSongs.map(\.plays), [2, 1, 1, 1])
    XCTAssertEqual(summary.topAlbums, [.init(id: "record", plays: 3, lastPlayed: now)])
    XCTAssertEqual(history.lastPlayedByAlbum, ["record": now, "other": month])
    XCTAssertEqual(history.summary(for: .month, now: now, calendar: calendar).plays, 7)
    XCTAssertEqual(history.summary(for: .year, now: now, calendar: calendar).plays, 9)
    XCTAssertEqual(ListeningHistory().summary(for: .year).plays, 0)
  }

  func testTopListsPreserveFullTotalsAndUseStableTiebreaks() {
    let now = Date.now
    let events = (10...99).map { index in
      ListeningHistory.Play(song: "s-\(index)", album: "a-\(index)", date: now)
    }
    let summary = ListeningHistory(plays: events.reversed()).summary(for: .week, now: now)
    XCTAssertEqual(summary.plays, 90)
    XCTAssertEqual(summary.songCount, 90)
    XCTAssertEqual(summary.albumCount, 90)
    XCTAssertEqual(summary.topSongs.map(\.id), (10...17).map { "s-\($0)" })
    XCTAssertEqual(summary.topAlbums.map(\.id), (10...15).map { "a-\($0)" })
  }

  func testListeningProgressRequiresThirtySecondsOrHalfAnActualShortTrack() {
    var meter = ListeningProgress.counting(seconds: 0, start: .new)
    for delta in [-1, .nan, .infinity, 0, 29.5] {
      XCTAssertNil(meter.advance(by: delta, duration: 200))
    }
    XCTAssertEqual(meter.advance(by: 0.5, duration: 200), .new)
    XCTAssertNil(meter.advance(by: 40, duration: 200))
    meter = .counting(seconds: 0, start: .restored)
    XCTAssertNil(meter.advance(by: 8, duration: nil))
    XCTAssertEqual(meter.advance(by: 1, duration: 18), .restored)
  }

  func testRetainsOnlyTheSelectedYearAndMarksCapacityLimitsHonestly() {
    let now = Date.now
    let yesterday = now.addingTimeInterval(-86_400)
    let oldest = now.addingTimeInterval(-40 * 86_400)
    var history = ListeningHistory(plays: [
      .init(song: "expired", album: "expired", date: now.addingTimeInterval(-366 * 86_400)),
      .init(song: "old", album: "old", date: oldest),
      .init(song: "corrupt/id", album: "invalid", date: now),
      .init(song: "future", album: "future", date: now.addingTimeInterval(60)),
    ])
    history.retainYear(at: now)
    XCTAssertEqual(history.lastPlayedByAlbum, ["old": oldest])
    let repeated = ListeningHistory.Play(song: "one", album: "one", date: oldest)
    history = ListeningHistory(plays: Array(repeating: repeated, count: ListeningHistory.monthLimit))
    XCTAssertTrue(history.record(
      .init(song: "two", album: "two", date: yesterday), occurrence: UUID(), start: .new))
    let year = history.summary(for: .year, now: now)
    XCTAssertTrue(year.isPartial)
    XCTAssertEqual(year.plays, ListeningHistory.monthLimit)
    let week = history.summary(for: .week, now: now)
    XCTAssertFalse(week.isPartial)
    XCTAssertEqual(week.plays, 1)
  }

  func testMonthlyWritesLeaveEarlierMonthsUntouchedAndDeduplicateARestoredRepeat() async throws {
    let (storage, _, _) = try diskStoreContext()
    let key = String(repeating: "a", count: 64)
    let access = CatalogSnapshotAccess(
      storage: storage, account: key, lease: await storage.lease(account: key))
    let calendar = Calendar(identifier: .gregorian)
    let current = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 15)))
    let previous = try XCTUnwrap(calendar.date(byAdding: .month, value: -1, to: current))
    let id = UUID()
    func record(_ date: Date, _ start: ListeningProgress.Start) async throws {
      try await storage.recordListening(
        .init(song: "song", album: "album", date: date), occurrence: id, start: start,
        in: "music", access: access)
    }
    try await record(previous, .new)
    let directory = await storage.directory.appendingPathComponent(key + ".playlists")
    let earlier = try XCTUnwrap(
      FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
    let first = try Data(contentsOf: earlier)
    try await record(current, .restored)
    try await record(current, .new)
    XCTAssertEqual(try Data(contentsOf: earlier), first)
    let history = try await storage.listeningHistory(in: "music", access: access, now: current)
    XCTAssertEqual(history.summary(for: .year, now: current).plays, 2)
    XCTAssertEqual(history.summary(for: .week, now: current).plays, 1)
    let later = try XCTUnwrap(calendar.date(byAdding: .month, value: 13, to: current))
    try await record(later, .new)
    let rolled = try await storage.listeningHistory(in: "music", access: access, now: later)
    XCTAssertEqual(rolled.summary(for: .year, now: later).plays, 1)
  }

  func testOnlyPlayingProgressCountsAcrossSeeksWaitsRepeatedSongsAndLibraryChanges() async throws {
    let (store, driver) = memoryPlayer()
    await store.enterFixture(
      service: FixtureCatalog(source: URL(string: "https://invented.invalid/audio")!))
    let browser = try XCTUnwrap(store.browser)
    await browser.start()
    let album = CatalogFixtures.album(0)
    let track = CatalogFixtures.tracks(album)[0]
    let library = "fixture-music"
    store.playItems([track, track], library: library)
    try await wait { store.playing }
    let first = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.position(first, 4))
    store.seek(13)
    driver.onEvent?(.seekCompleted(first, 13, request: try XCTUnwrap(driver.seekRequests.last)))
    driver.onEvent?(.state(first, .waiting))
    driver.onEvent?(.position(first, 14))
    driver.onEvent?(.state(first, .playing))
    driver.onEvent?(.position(UUID(), 17))
    driver.onEvent?(.position(first, 17))
    let initialTime = try await store.listeningTime()
    XCTAssertEqual(initialTime.days.reduce(0) { $0 + $1.listenedMs }, 7_000)
    let skipped = try await store.listeningHistory(in: library)
    XCTAssertEqual(skipped.summary(for: .week).plays, 0)
    XCTAssertEqual(store.listeningRevision, 0)
    store.seek(0)
    driver.onEvent?(.seekCompleted(first, 0, request: try XCTUnwrap(driver.seekRequests.last)))
    browser.selectLibrary("fixture-concerts")
    driver.onEvent?(.position(first, 2))
    driver.onEvent?(.state(first, .playing))
    driver.onEvent?(.position(first, 15))
    let heard = try await store.listeningHistory(in: library)
    XCTAssertEqual(heard.summary(for: .week).plays, 1)
    XCTAssertEqual(store.listeningRevision, 1)
    store.next()
    try await wait { store.playing && store.current?.id != first }
    let second = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.position(second, 9))
    store.setRepeatMode(.one)
    driver.finishCurrent()
    try await wait { store.playing && driver.current == second }
    driver.onEvent?(.position(second, 9))
    let time = try await store.listeningTime()
    XCTAssertEqual(time.days.reduce(0) { $0 + $1.listenedMs }, 27_000)
    let heardItems = try await store.listeningItems(in: library)
    XCTAssertEqual(heardItems.items.reduce(0) { $0 + $1.listenedMs }, 27_000)
    XCTAssertEqual(heardItems.items.reduce(0) { $0 + $1.plays }, 3)
    let unrelatedItems = try await store.listeningItems(in: "fixture-concerts")
    XCTAssertTrue(unrelatedItems.items.isEmpty)
    let repeats = try await store.listeningHistory(in: library)
    XCTAssertEqual(repeats.summary(for: .week).topSongs.map(\.plays), [3])
    XCTAssertEqual(repeats.summary(for: .week).topAlbums.map(\.id), [album.id])
    let unrelated = try await store.listeningHistory(in: "fixture-concerts")
    XCTAssertEqual(unrelated.summary(for: .week).plays, 0)
    await store.logout()
  }

  func testTimeAndRankingsCreditOnlyContinuousProgressWithinTheSource() async throws {
    for native in [false, true] {
      let (store, driver) = memoryPlayer()
      await store.enterFixture(service: ControlledCatalog())
      let selection = try await acceptedAlbumSelection(store)
      store.playSelection(selection)
      try await wait { store.playing }
      let id = try XCTUnwrap(store.current?.id)
      driver.onEvent?(.sourceDuration(id, native ? 320 : 304))
      if native { driver.onEvent?(.timeline(id, duration: 304, seekableEnd: 304)) }
      for position in [274, 284, 294, 303.75] { driver.onEvent?(.position(id, position)) }
      let before = try await store.listeningItems(in: selection.origin.library)
      XCTAssertEqual(before.items.reduce(0) { $0 + $1.listenedMs }, 29_750)
      XCTAssertEqual(before.items.reduce(0) { $0 + $1.plays }, 0)
      driver.onEvent?(.position(id, 307))
      driver.onEvent?(.position(id, 309))
      let time = try await store.listeningTime()
      let after = try await store.listeningItems(in: selection.origin.library)
      XCTAssertEqual(time.days.reduce(0) { $0 + $1.listenedMs }, 30_000)
      XCTAssertEqual(after.items.reduce(0) { $0 + $1.listenedMs }, 30_000)
      XCTAssertEqual(after.items.reduce(0) { $0 + $1.plays }, 1)
      XCTAssertEqual(store.queue.position, 309)
      XCTAssertEqual(store.current?.id, id)
      await store.logout()
    }
  }

  func testLibraryEstimateDoesNotLimitMeasuredListeningTime() async throws {
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: ControlledCatalog())
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { store.playing }
    let entry = try XCTUnwrap(store.current)
    XCTAssertEqual(entry.track.duration, 18)
    driver.onEvent?(.position(entry.id, 10))
    driver.onEvent?(.position(entry.id, 20))
    let time = try await store.listeningTime()
    XCTAssertEqual(time.days.reduce(0) { $0 + $1.listenedMs }, 20_000)
    await store.logout()
  }

  func testRelaunchCannotCountAPreviouslyEarnedOccurrenceTwice() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = PlayerStore(storage: storage, vault: vault, driver: driver, deviceID: "test")
    let fixture = FixtureCatalog(source: URL(string: "https://invented.invalid/audio")!)
    await store.enterFixture(service: fixture)
    await store.browser?.start()
    let library = "fixture-music"
    store.playItems([CatalogFixtures.tracks(CatalogFixtures.album(0))[0]], library: library)
    try await wait { store.playing }
    let occurrence = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.position(occurrence, 9))
    store.pause()
    try await store.saveNow()
    let history = try await store.listeningHistory(in: library)
    XCTAssertEqual(history.summary(for: .week).plays, 1)
    let reopened = try await LibraryStorage(directory: storage.directory)
    let resumedDriver = DriverSpy()
    let next = PlayerStore(storage: reopened, vault: vault, driver: resumedDriver, deviceID: "test")
    await next.enterFixture(service: fixture)
    await next.browser?.start()
    XCTAssertEqual(next.current?.id, occurrence)
    next.play()
    try await wait { next.playing }
    resumedDriver.onEvent?(.position(occurrence, 18))
    let time = try await next.listeningTime()
    XCTAssertEqual(time.days.reduce(0) { $0 + $1.listenedMs }, 18_000)
    let resumed = try await next.listeningHistory(in: library)
    XCTAssertEqual(resumed.summary(for: .week).plays, 1)
    await next.logout()
  }

  func testRevokingAccessErasesLibraryAndBlocksLateWrites() async throws {
    let storage = LibraryStorage()
    let now = Date.now
    let key = String(repeating: "a", count: 64)
    func access(_ account: String) async -> CatalogSnapshotAccess {
      .init(storage: storage, account: account, lease: await storage.lease(account: account))
    }
    let first = await access(key)
    let other = await access(String(repeating: "b", count: 64))
    func play(_ access: CatalogSnapshotAccess) async throws {
      try await storage.recordListening(
        .init(song: "song", album: nil, date: now), occurrence: UUID(), start: .new,
        in: "music", access: access)
    }
    func count(_ access: CatalogSnapshotAccess) async throws -> Int {
      let history = try await storage.listeningHistory(in: "music", access: access, now: now)
      return history.summary(for: .week, now: now).plays
    }
    try await play(first)
    var plays = try await count(other)
    XCTAssertEqual(plays, 0)
    let renewed = await access(key)
    try await play(first)
    plays = try await count(renewed)
    XCTAssertEqual(plays, 1)
    try await storage.retainCatalogLibraries(["another"], access: renewed)
    plays = try await count(renewed)
    XCTAssertEqual(plays, 0)
    try await play(renewed)
    try await storage.retire(account: key, erase: true)
    try await play(renewed)
    plays = try await count(await access(key))
    XCTAssertEqual(plays, 0)
  }
}
