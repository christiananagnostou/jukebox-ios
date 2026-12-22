import XCTest
@testable import JukeboxCore

@MainActor final class JellyfinPlaybackTests: XCTestCase {
  private func makeReporter(_ transport: ScriptedHTTP) throws -> JellyfinPlayback {
    let server = try ServerAddress("https://example.invalid/jellyfin")
    let account = Connection(server: server, userID: "user", username: "Listener")
    return try JellyfinPlayback(JellyfinClient(
      connection: account, token: "fixture", deviceID: "phone", transport: transport))
  }

  private func json(_ request: URLRequest) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
  }

  func testTenSecondsOfNativeTicksDoNotFloodTheServerOrStartTwice() async throws {
    let transport = ScriptedHTTP { _ in HTTPReply(data: Data(), status: 204) }
    let reports = try makeReporter(transport)
    let id = UUID()
    let source = MediaSource(
      url: try XCTUnwrap(URL(string:
        "https://example.invalid/audio?PlaySessionId=real&MediaSourceId=chosen&StartTimeTicks=120000000")),
      quality: .high, serverTimeSeek: true, timeOrigin: 12)
    let start = ContinuousClock.now
    reports.observe(id, at: 4)
    reports.playing("song", occurrence: id, at: 12, source: source, now: start)
    reports.playing("song", occurrence: id, at: 12, source: source, now: start)
    await reports.flush()
    for n in 1...600 {
      reports.observe(id, at: 12 + Double(n) / 60, now: start + .milliseconds(n * 10_000 / 600))
    }
    await reports.flush()
    reports.observe(id, at: 22.1, paused: true)
    await reports.flush()
    reports.observe(id, at: 1, seek: true)
    await reports.flush()
    reports.playing("song", occurrence: id, at: 1, source: source)
    await reports.flush()
    reports.stop(id, at: 9)
    reports.stop(id)
    await reports.flush()
    let requests = await transport.requests
    XCTAssertEqual(requests.map { $0.url?.lastPathComponent },
      ["Playing", "Progress", "Progress", "Progress", "Progress", "Stopped"])
    for request in requests {
      XCTAssertEqual(request.httpMethod, "POST")
      XCTAssertTrue(try XCTUnwrap(request.url).path.hasPrefix("/jellyfin/Sessions/Playing"))
      let body = try json(request)
      XCTAssertEqual(body["ItemId"] as? String, "song")
      XCTAssertEqual(body["PlaySessionId"] as? String, "real")
      XCTAssertEqual(body["MediaSourceId"] as? String, "chosen")
      XCTAssertNil(body["NowPlayingQueue"])
    }
    let payloads = try requests.map { try json($0) }
    XCTAssertEqual(payloads.compactMap { $0["PositionTicks"] as? Int },
      [120_000_000, 220_000_000, 221_000_000, 10_000_000, 10_000_000, 90_000_000])
    XCTAssertEqual(payloads.compactMap { $0["IsPaused"] as? Bool }, [false, false, true, true, false])
    XCTAssertEqual(payloads.first?["PlayMethod"] as? String, "Transcode")
  }

  func testSameSongTwoOccurrencesAndAccountRetirementRejectLateCallbacks() async throws {
    let transport = ScriptedHTTP(replies: [503, 204, 204, 204].map { HTTPReply(data: Data(), status: $0) })
    let reports = try makeReporter(transport)
    let a = UUID(), b = UUID()
    reports.playing("same", occurrence: a, at: 0, source: nil)
    reports.observe(a, at: 25)
    reports.playing("same", occurrence: b, at: 1, source: nil)
    reports.stop(a, at: 60)
    reports.observe(a, at: 77, seek: true)
    reports.observe(b, at: 3)
    reports.retire()
    reports.playing("old", occurrence: a, at: 55, source: nil)
    await reports.flush()
    let requests = await transport.requests
    XCTAssertEqual(reports.failures, 1)
    XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["Playing", "Stopped", "Playing", "Stopped"])
    let bodies = try requests.map { try json($0) }
    XCTAssertEqual(bodies.compactMap { $0["PlaylistItemId"] as? String },
      [a, a, b, b].map(\.uuidString))
    XCTAssertEqual(bodies.compactMap { $0["PositionTicks"] as? Int }, [0, 250_000_000, 10_000_000, 30_000_000])
  }

  func testResumeUsesTheNewerPlayAndProtectsLegacyAndClearedPositions() {
    let date = Date(timeIntervalSince1970: 1_730_000_000)
    let place = MediaPlace(id: "movie", position: 0, savedAt: date)
    var remote = LibraryMedia(id: "movie", title: "Shores", kind: .movie, resume: 73)
    XCTAssertFalse(place.prefersServer(remote))
    remote.lastPlayed = date.addingTimeInterval(-1)
    XCTAssertFalse(place.prefersServer(remote))
    remote.lastPlayed = date.addingTimeInterval(1)
    XCTAssertTrue(place.prefersServer(remote))
    XCTAssertFalse(MediaPlace(id: "movie", position: 12).prefersServer(remote))
    remote.resume = 0
    XCTAssertFalse(place.prefersServer(remote))
    remote.played = true
    XCTAssertTrue(place.prefersServer(remote))
  }

  func testReplacingAStreamAfterASeekReportsAbsoluteProgressWithoutASecondPlay() async throws {
    let transport = ScriptedHTTP { _ in HTTPReply(data: Data(), status: 204) }
    let reports = try makeReporter(transport)
    let id = UUID()
    reports.playing("song", occurrence: id, at: 3, source: nil)
    await reports.flush()
    let source = MediaSource(
      url: try XCTUnwrap(URL(string: "https://example.invalid/audio?PlaySessionId=replacement")),
      quality: .high, serverTimeSeek: true, timeOrigin: 80)
    reports.playing("song", occurrence: id, at: 80.25, source: source)
    await reports.flush()
    reports.retire()
    reports.playing("other", occurrence: UUID(), at: 0, source: nil)
    await reports.flush()
    let requests = await transport.requests
    XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["Playing", "Progress", "Stopped"])
    let final = try json(XCTUnwrap(requests.last))
    XCTAssertEqual(final["PlaySessionId"] as? String, "replacement")
    XCTAssertEqual(final["PositionTicks"] as? Int, 802_500_000)
  }

  func testTranscodeReportCannotOutrunTheSourceAfterASeek() throws {
    let url = try XCTUnwrap(URL(string: "https://example.invalid/audio"))
    let source = MediaSource(url: url, quality: .high, serverTimeSeek: true, timeOrigin: 240, serverDuration: 304.33)
    var report = PlaybackReport(item: "song", occurrence: UUID(), position: 241, source: source)
    XCTAssertEqual(report.ticks, 2_410_000_000)
    report.position = 405.5
    XCTAssertEqual(report.ticks, 3_043_300_000)
    report.bind(MediaSource(url: url, quality: .original))
    XCTAssertEqual(report.ticks, 4_055_000_000)
  }
}
