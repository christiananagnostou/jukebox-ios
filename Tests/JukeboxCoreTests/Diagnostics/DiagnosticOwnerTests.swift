import Foundation
import XCTest

@testable import JukeboxCore

@MainActor final class DiagnosticOwnerTests: XCTestCase, StoreTestSupport {
  func testReportKeepsOnlyRecentEventsAndFencesRetiredRequests() throws {
    let log = DiagnosticSession()
    let old = try XCTUnwrap(log.begin(.selection))
    for status in 400...440 {
      old.event(.playback, .init(.bridge, .failed, http: status))
    }
    let rows = log.playbackTrace()
    XCTAssertEqual(rows.count, 24)
    XCTAssertTrue(rows.first?.hasPrefix("+0ms ") == true)
    XCTAssertTrue(rows.first?.contains("http=417") == true)
    XCTAssertTrue(rows.last?.contains("http=440") == true)
    log.clearPlaybackTrace()
    old.event(.playback, .init(.native, .failed))
    XCTAssertTrue(log.playbackTrace().isEmpty)
    let retry = try XCTUnwrap(log.begin(.retry))
    XCTAssertEqual(log.playbackTrace().count, 1)
    XCTAssertFalse(log.playbackTrace()[0].contains("launch="))
    var source = DiagnosticFacts(.source, .started, source: .httpBridge)
    source.playback = PlaybackEvidence(sourceOrdinal: 3, target: 240, origin: 239)
    retry.event(.playback, source)
    let row = try XCTUnwrap(log.playbackTrace().last)
    XCTAssertTrue(row.contains("source_ordinal=3"))
    XCTAssertTrue(row.contains("target_s=240.000"))
    XCTAssertTrue(row.contains("origin_s=239.000"))
    XCTAssertFalse(row.contains("unavailable"))
    retry.retire(.userPause)
  }

  func testManualPlaybackReportDoesNotNeedAFailureOrExposeAccountAndMusic() async throws {
    let (storage, vault, driver) = memoryStoreContext()
    let store = PlayerStore(storage: storage, vault: vault, driver: driver,
      deviceID: "private-installation", diagnostics: DiagnosticSession())
    await store.enterFixture(service: ControlledCatalog())
    let account = try XCTUnwrap(store.active)
    let selection = try await acceptedAlbumSelection(store)
    store.playSelection(selection)
    try await wait { store.playing }
    let id = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.position(id, 240))
    driver.onEvent?(.sourceDuration(id, 304))
    let report = try XCTUnwrap(store.playbackReport(for: account.id, build: 143))
    XCTAssertTrue(report.contains("accepted_s=240.000"))
    XCTAssertTrue(report.contains("duration_s=304.000"))
    for secret in ["private-installation", "https://", id.uuidString, account.username,
      account.userID, selection.items[0].id, "launch=", "utc="] {
      XCTAssertFalse(report.contains(secret))
    }
    XCTAssertNil(store.playbackReport(for: "different-account", build: 143))
    await store.logout()
    XCTAssertNil(store.playbackReport(for: account.id, build: 143))
  }

  func testFailureCopyKeepsNativeEvidenceAfterContextRetirementAndAddsAcceptedClock() async throws {
    let recorder = DiagnosticRecorder()
    let context = try XCTUnwrap(
      DiagnosticSession(sink: recorder.append).begin(.play, quality: .high))
    let (storage, vault, driver) = memoryStoreContext()
    let store = PlayerStore(storage: storage, vault: vault, driver: driver, deviceID: "invented")
    await store.enterFixture(service: ControlledCatalog())
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { store.playing }
    let occurrence = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.position(occurrence, 12))
    var detail = ConnectionStepError(step: .playbackAudio, error: PlaybackProblem.stalled)
    var evidence = PlaybackEvidence()
    evidence.nativeClock = 12
    evidence.noProgressSeconds = 15
    detail.playbackEvidence = evidence
    detail.nativeDiagnostic = context.event(.playback, .failure(detail, stage: .native))
    context.retire(.sourceRetired)
    driver.onEvent?(.failureDetails(occurrence, detail))
    let failure = try XCTUnwrap(store.lastPlaybackFailure)
    XCTAssertEqual(failure.detail.playbackEvidence?.acceptedClock, 12)
    XCTAssertEqual(failure.diagnostic?.sequence, detail.nativeDiagnostic?.sequence)
    let report = try XCTUnwrap(store.playbackFailureReport(id: failure.id, appVersion: "0.1(40)"))
    XCTAssertTrue(report.contains("JBX v=1"))
    XCTAssertTrue(report.contains("accepted_s=12.000"))
    XCTAssertTrue(report.contains("no_progress_s=15.000"))
    let account = try XCTUnwrap(store.active?.id)
    let combined = try XCTUnwrap(store.playbackReport(for: account, build: 150))
    XCTAssertTrue(combined.contains("Latest failure\nStage: Loading audio\nKind: stalled"))
    XCTAssertTrue(combined.contains("accepted_s=12.000"))
    XCTAssertTrue(combined.contains("no_progress_s=15.000"))
    XCTAssertFalse(combined.contains("launch="))
    XCTAssertFalse(combined.contains("utc="))
    XCTAssertNil(store.playbackReport(for: "different-account", build: 150))
    await store.logout()
    XCTAssertNil(store.playbackReport(for: account, build: 150))
    XCTAssertNil(store.playbackFailureReport(id: failure.id, appVersion: "0.1(40)"))
  }
  func testActualStoreRetrySuccessCopyAndClockPublicationsShareOnlyAnonymousFacts() async throws {
    let recorder = DiagnosticRecorder()
    let (storage, vault, driver) = memoryStoreContext()
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "invented-private-installation",
      diagnostics: DiagnosticSession(sink: recorder.append))
    await store.enterFixture(service: ControlledCatalog())
    let selection = try await acceptedAlbumSelection(store)
    driver.startError = URLError(
      .networkConnectionLost,
      userInfo: [
        NSURLErrorFailingURLStringErrorKey: "https://private.invalid/?token=secret",
        NSLocalizedDescriptionKey: "private-title-account-root",
      ])
    store.playSelection(selection)
    try await wait { store.phase == .failed }
    let failure = try XCTUnwrap(store.lastPlaybackFailure)
    let report = try XCTUnwrap(store.playbackFailureReport(id: failure.id, appVersion: "0.1(10)"))
    XCTAssertTrue(report.contains("JBX v=1"))
    XCTAssertTrue(report.contains("domain=url code=-1005"))
    let failedAction = try XCTUnwrap(recorder.records.first?.action)
    driver.startError = nil
    store.play()
    try await wait { store.playing }
    let retry = try XCTUnwrap(
      recorder.records.last { $0.actionKind == .retry && $0.facts.outcome == .accepted })
    XCTAssertNotEqual(retry.action, failedAction)
    XCTAssertEqual(retry.actionKind, .retry)
    let occurrence = try XCTUnwrap(store.current?.id)
    let count = recorder.records.count
    for index in 0..<100 {
      driver.onEvent?(.position(occurrence, Double(index) / 10))
      driver.onEvent?(.timeline(occurrence, duration: 100, seekableEnd: 100))
      driver.onEvent?(.state(occurrence, .playing))
    }
    XCTAssertEqual(recorder.records.count, count)
    let output = recorder.records.map(\.line).joined(separator: "\n") + report
    for privateValue in [
      "private.invalid", "secret", "private-title", selection.origin.library,
      selection.items[0].id, "invented-private-installation",
    ] {
      XCTAssertFalse(output.contains(privateValue))
    }
    store.pause()
    XCTAssertTrue(recorder.records.contains { $0.facts.reason == .userPause })
    await store.logout()
    XCTAssertNil(store.playbackFailureReport(id: failure.id, appVersion: "0.1(10)"))
  }
  func testBoundSeekAcknowledgementHasOwnActionAndSupersessionCancelsOnlyPriorSeek() async throws {
    let recorder = DiagnosticRecorder()
    let (storage, vault, driver) = memoryStoreContext()
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "invented",
      diagnostics: DiagnosticSession(sink: recorder.append))
    await store.enterFixture(service: ControlledCatalog())
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { store.playing }
    store.seek(4)
    store.seek(2)
    let latest = try XCTUnwrap(recorder.records.last?.action)
    let occurrence = try XCTUnwrap(store.current?.id)
    driver.onEvent?(.seekCompleted(occurrence, 2, request: driver.seekRequests.last))
    XCTAssertEqual(recorder.records.last?.action, latest)
    XCTAssertEqual(recorder.records.last?.facts.stage, .seek)
    XCTAssertEqual(recorder.records.last?.facts.outcome, .succeeded)
    XCTAssertTrue(
      recorder.records.contains {
        $0.actionKind == .seek && $0.action != latest && $0.facts.reason == .superseded
      })
    XCTAssertEqual(store.queue.position, 2)
    store.pause()
  }
  func testChunkedCatalogBodyEnforcesTheLimitAsBytesArrive() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [DiagnosticHTTPProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let url = URLRequest(url: URL(string: "https://fixture.invalid/Items")!)
    let fitting = try await LiveHTTP(captureTestSession: session, maximumBytes: 3).send(url)
    XCTAssertEqual(fitting.data.count, 3)
    do {
      _ = try await LiveHTTP(captureTestSession: session, maximumBytes: 2).send(url)
      XCTFail("An oversized catalog body was accepted")
    } catch { XCTAssertEqual((error as? URLError)?.code, .dataLengthExceedsMaximum) }
  }
  func testLiveHTTPPreservesResponseAndBodyFailureWithoutRawErrorFields() async throws {
    for failing in [false, true] {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.protocolClasses = [DiagnosticHTTPProtocol.self]
      let session = URLSession(configuration: configuration)
      defer { session.invalidateAndCancel() }
      let transport = LiveHTTP(captureTestSession: session)
      let request = URLRequest(
        url: URL(string: "https://private.invalid/Items?token=secret&failure=\(failing ? 1 : 0)")!)
      do {
        let reply = try await transport.send(request)
        XCTAssertFalse(failing)
        XCTAssertEqual(reply.status, 200)
        XCTAssertEqual(reply.data, Data([1, 2, 3]))
      } catch {
        XCTAssertTrue(failing)
        let detail = ConnectionStepError(step: .playbackSource, error: error)
        XCTAssertEqual(detail.code, -1005)
        let report = PlaybackFailure(detail: detail, time: Date(timeIntervalSince1970: 0)).report(
          appVersion: "test")
        XCTAssertFalse(report.contains("private.invalid"))
        XCTAssertFalse(report.contains("token"))
      }
    }
  }

}
private final class DiagnosticHTTPProtocol: URLProtocol, @unchecked Sendable {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(
        url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
        headerFields: [
          "Content-Type": "application/json",
          "Content-Length": request.url?.query?.contains("failure=1") == true ? "12" : "3",
        ])!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data([1, 2, 3]))
    if request.url?.query?.contains("failure=1") == true {
      DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(100)) {
        self.client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
      }
    } else {
      client?.urlProtocolDidFinishLoading(self)
    }
  }
}
