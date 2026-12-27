import XCTest

@testable import JukeboxCore

@MainActor final class PlaybackReliabilityTests: XCTestCase, StoreTestSupport {
  private let networkLoss = ConnectionStepError(
    step: .playbackAudio, error: URLError(.networkConnectionLost))

  func testStallRecoveryRequiresAStableForwardClockInsideTheExistingDeadline() {
    var progress = PlaybackProgressDeadline()
    let position = 225.820
    progress.reset(at: 0)
    XCTAssertNil(progress.stalledCheckpoint(at: 3, position: 0, lastReported: 0))
    XCTAssertFalse(progress.expired(at: 226, position: position, ready: true))
    XCTAssertNil(progress.stalledCheckpoint(at: 227.99, position: position, lastReported: position))
    XCTAssertEqual(progress.stalledCheckpoint(at: 228, position: position, lastReported: position), position)
    XCTAssertNil(progress.stalledCheckpoint(at: 228, position: position, lastReported: position + 1))
    XCTAssertNil(progress.stalledCheckpoint(at: 228, position: 0, lastReported: position))
    XCTAssertNil(progress.stalledCheckpoint(at: 228, position: .nan, lastReported: position))
    XCTAssertNil(progress.stalledCheckpoint(at: 228, position: position + 1, lastReported: position))
    XCTAssertTrue(progress.expired(at: 241, position: position, ready: true))
    XCTAssertNil(progress.stalledCheckpoint(at: 241, position: position, lastReported: position))
    XCTAssertFalse(progress.expired(at: 242, position: position + 1, ready: true))
    XCTAssertNil(progress.stalledCheckpoint(at: 243, position: position + 1, lastReported: position))
  }

  func testRetryAndReplayDiscardAReplacementSeekThatNeverReportedAPosition() async throws {
    for failure in [true, false] {
      let (store, driver) = memoryPlayer()
      await store.enterFixture(service: HeldCatalog())
      let album = try await acceptedAlbumSelection(store)
      store.quality(.high)
      store.playItems([try XCTUnwrap(album.items.first)], origin: album.origin)
      await store.deferredPlaybackSettlementForCheck()()
      let id = try XCTUnwrap(driver.current)
      driver.onEvent?(.position(id, 6))
      store.seek(17.95)
      await store.deferredPlaybackSettlementForCheck()()
      XCTAssertEqual(driver.startedPositions, [0, 17.95])
      XCTAssertEqual(store.queue.position, 6)
      if failure {
        driver.stop()
        driver.onEvent?(.failureDetails(id, networkLoss))
      } else {
        driver.finishCurrent()
      }
      XCTAssertEqual(store.phase, failure ? .failed : .paused)
      let checkpoint = failure ? 6.0 : 0.0
      XCTAssertEqual(store.playbackPosition, checkpoint)
      store.play()
      await store.deferredPlaybackSettlementForCheck()()
      XCTAssertEqual(driver.startedPositions, [0, 17.95, checkpoint])
      XCTAssertEqual(store.current?.id, id)
      await store.logout()
    }
  }

  func testThreeHourQueueRecoversAtEveryEightSecondCheckpointWithoutExtraStartsOrCredit()
    async throws
  {
    let now = try XCTUnwrap(ListeningDay.parse("2026-12-16")).addingTimeInterval(3600)
    let (store, driver) = memoryPlayer(clock: .init(now: { now }))
    await store.enterFixture(service: ImmediateCatalog())
    let album = try await acceptedAlbumSelection(store)
    let song = try XCTUnwrap(album.items.first)
    let checkpoints = Array(stride(from: 0, to: 304, by: 8))
    store.playItems(Array(repeating: song, count: checkpoints.count / 2), origin: album.origin)
    let occurrences = store.queue.entries.map(\.id)
    var expectedStarts: [Double] = []
    for (pass, failureAt) in checkpoints.enumerated() {
      await store.deferredPlaybackSettlementForCheck()()
      let index = pass / 2
      let id = occurrences[index]
      func advance(from start: Int, to end: Int) {
        for second in stride(from: start + 8, through: end, by: 8) {
          driver.onEvent?(.position(id, Double(second)))
        }
      }
      XCTAssertEqual(driver.current, id)
      store.setRepeatMode(pass.isMultiple(of: 2) ? .one : .off)
      driver.onEvent?(.sourceDuration(id, 304))
      advance(from: 0, to: failureAt)
      driver.stop()
      driver.onEvent?(.failureDetails(id, networkLoss))
      driver.onEvent?(.position(id, 0))
      driver.onEvent?(.finished(id))
      XCTAssertEqual(store.phase, .failed)
      let checkpoint = Double(failureAt)
      XCTAssertEqual(store.queue.position, checkpoint)
      store.play()
      await store.deferredPlaybackSettlementForCheck()()
      expectedStarts += [0, checkpoint]
      driver.onEvent?(.sourceDuration(id, 304))
      if index > 0 {
        let old = occurrences[index - 1]
        driver.onEvent?(.failureDetails(old, networkLoss))
        driver.onEvent?(.finished(old))
        driver.onEvent?(.position(old, 304))
      }
      XCTAssertEqual(store.queue.position, checkpoint)
      driver.onEvent?(.state(id, .waiting))
      store.handleRemote(.pause)
      driver.onEvent?(.state(id, .playing))
      XCTAssertEqual(store.phase, .paused)
      store.handleRemote(.play)
      driver.onEvent?(.state(id, .playing))
      store.seek(240)
      let stale = try XCTUnwrap(driver.seekRequests.last)
      store.seek(checkpoint)
      driver.onEvent?(.seekCompleted(id, 240, request: stale))
      XCTAssertEqual(store.queue.position, checkpoint)
      driver.onEvent?(.seekCompleted(id, checkpoint, request: driver.seekRequests.last))
      XCTAssertEqual(store.playbackPosition, checkpoint)
      advance(from: failureAt, to: 304)
      XCTAssertEqual(store.current?.id, id)
      XCTAssertEqual(store.phase, .playing)
      XCTAssertEqual(store.queue.position, 304)
      driver.finishCurrent()
    }
    XCTAssertEqual(store.phase, .paused)
    XCTAssertEqual(driver.startedPositions, expectedStarts)
    let daily = try await store.listeningTime()
    let songs = try await store.listeningItems(in: album.origin.library)
    let expectedMs = checkpoints.count * 304_000
    XCTAssertEqual(daily.days.reduce(0) { $0 + $1.listenedMs }, expectedMs)
    XCTAssertEqual(songs.items.reduce(0) { $0 + $1.listenedMs }, expectedMs)
    XCTAssertEqual(songs.items.reduce(0) { $0 + $1.plays }, checkpoints.count)
    await store.logout()
  }
}
