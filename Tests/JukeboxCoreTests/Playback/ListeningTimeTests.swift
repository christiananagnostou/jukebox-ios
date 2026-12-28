import XCTest

@testable import JukeboxCore

@MainActor final class ListeningTimeTests: XCTestCase, StoreTestSupport {
  func testMondayBoundariesAndLeapDayUseLocalDaysAndIgnoreTomorrowsCounters() throws {
    var calendar = ListeningDay.calendar
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 3, hour: 8)))
    let week = ListeningWindow(.week, now: now, calendar: calendar)
    XCTAssertEqual(week.buckets.count, 7)
    XCTAssertEqual(ListeningDay.key(week.interval.start, in: calendar), "2024-02-26")
    let days: [ListeningDay] = [
      .init(date: "2024-02-25", listenedMs: 73_000),
      .init(date: "2024-02-29", listenedMs: 125_000),
      .init(date: "2024-03-03", listenedMs: 85_000),
      .init(date: "2024-03-04", listenedMs: 50_000),
    ]
    let mac = ListeningDevice(deviceId: "a", name: "Mac", kind: .desktop, days: days)
    let phone = ListeningDevice(deviceId: "b", name: "This iPhone", kind: .phone, days: [days[2]])
    let series = ListeningSeries.devices(phone: phone, peers: [mac, phone], window: week)
    XCTAssertEqual(series.map(\.total), [210_000, 85_000])
    XCTAssertEqual(series[0].previous, 73_000)
    XCTAssertEqual(series[0].bins, [0, 0, 0, 125_000, 0, 0, 85_000])
    let march = ListeningWindow(.month, now: now, calendar: calendar)
    XCTAssertEqual(march.series(mac).total, 85_000)
    let february = ListeningWindow(.month, offset: -1, now: now, calendar: calendar)
    XCTAssertEqual(february.buckets.count, 29)
    XCTAssertEqual(february.series(mac).total, 198_000)
    let year = ListeningWindow(.year, now: now, calendar: calendar)
    XCTAssertEqual(year.buckets.count, 12)
    XCTAssertEqual(year.series(mac).bins.prefix(3), [0, 198_000, 85_000])
    let past = ListeningWindow(.year, offset: -1, now: now, calendar: calendar)
    XCTAssertTrue(past.canGoForward)
    XCTAssertFalse(past.canGoBack)
    XCTAssertFalse(year.canGoForward)
    let boundary = ListeningDay.key(past.firstAvailable, in: calendar)
    let expired = ListeningDay.key(past.firstAvailable.addingTimeInterval(-1), in: calendar)
    let peer = ListeningDevice(deviceId: "a", name: "Mac", kind: .desktop, days: [
      .init(date: expired, listenedMs: 12_000), .init(date: boundary, listenedMs: 15_000),
    ])
    XCTAssertEqual(past.series(peer).total, 15_000)
  }

  func testSameSliceComparisonAndDailyBinsAcrossSpringForward() throws {
    var calendar = ListeningDay.calendar
    calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
    let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15)))
    let week = ListeningWindow(.week, now: now, calendar: calendar)
    XCTAssertEqual(week.buckets.count, 7)
    XCTAssertEqual(week.interval.duration, 167 * 3600)
    let march = ListeningWindow(.month, now: now, calendar: calendar)
    let series = march.series(.init(deviceId: "a", name: "Mac", kind: .desktop, days: [
      .init(date: "2026-02-08", listenedMs: 125_000), .init(date: "2026-02-09", listenedMs: 30_000),
      .init(date: "2026-03-08", listenedMs: 85_000),
    ]))
    XCTAssertEqual(series.previous, 125_000)
    XCTAssertEqual(series.total, 85_000)
  }

  func testLocalClockSurvivesReopenAndIsScopedToAccountAndLease() async throws {
    let (storage, _, _) = try diskStoreContext()
    let a = String(repeating: "a", count: 64)
    let b = String(repeating: "b", count: 64)
    let first = CatalogSnapshotAccess(storage: storage, account: a, lease: await storage.lease(account: a))
    let now = Date.now
    let meter = ListeningMeter()
    for seconds in [0, -5, Double.infinity, .nan, 10.01, 0.125, 10, 10, 10, 0.125] {
      _ = meter.advance(from: 0, to: seconds, at: now, access: first)
    }
    let revision = meter.revision
    XCTAssertFalse(meter.snapshotIsCurrent(revision))
    let phone = try await meter.snapshot(at: now, access: first)
    XCTAssertTrue(meter.snapshotIsCurrent(revision))
    XCTAssertFalse(meter.snapshotIsCurrent(0))
    XCTAssertEqual(phone.days.reduce(0) { $0 + $1.listenedMs }, 30_250)
    let second = CatalogSnapshotAccess(storage: storage, account: b, lease: await storage.lease(account: b))
    let other = try await storage.listeningTime(second, now: now)
    XCTAssertTrue(other.days.isEmpty)
    XCTAssertNotEqual(other.id, phone.id)
    _ = await storage.lease(account: a)
    do {
      _ = try await storage.listeningTime(first, adding: [ListeningDay.key(now): 50], now: now)
      XCTFail("A retired account lease changed listening time")
    } catch is CancellationError {}
    let reopened = try await LibraryStorage(directory: storage.directory)
    let access = CatalogSnapshotAccess(storage: reopened, account: a, lease: await reopened.lease(account: a))
    let restored = try await reopened.listeningTime(access, now: now)
    XCTAssertEqual(restored, phone)
    try await reopened.retire(account: a, erase: true)
    let fresh = CatalogSnapshotAccess(storage: reopened, account: a, lease: await reopened.lease(account: a))
    let reset = try await reopened.listeningTime(fresh, now: now)
    XCTAssertTrue(reset.days.isEmpty)
    XCTAssertNotEqual(reset.id, phone.id)
  }
}
