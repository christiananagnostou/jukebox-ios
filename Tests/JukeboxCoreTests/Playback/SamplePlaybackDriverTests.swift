import XCTest

@testable import JukeboxCore

@MainActor final class SamplePlaybackDriverTests: XCTestCase, StoreTestSupport {
  private let source = URL(fileURLWithPath: "/imaginary/sample.wav")

  private func item(_ url: URL) -> PreparedEntry {
    PreparedEntry(
      entry: QueueEntry(MusicItem.fixtureTracks[0]), source: MediaSource(url: url, quality: .original))
  }

  func testQueueProgressPauseSeekCompletionAndExitWithoutAnAudioFile() async throws {
    let gate = controlledSleep()
    let driver = SamplePlaybackDriver(clock: .init(sleep: { await gate.wait(for: $0) }))
    let store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(), driver: driver, deviceID: "sample")
    await store.enterFixture(service: FixtureCatalog(source: source, singleLibrary: true, longAlbum: true))
    let browser = try XCTUnwrap(store.browser)
    await browser.start()
    let origin = try XCTUnwrap(store.playbackOrigin(library: browser.authorizedLibrary))
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    store.playItems(tracks, origin: origin)
    try await wait { await gate.calls == 1 }
    let first = try XCTUnwrap(store.current)
    XCTAssertEqual(first.track.id, tracks[0].id)
    XCTAssertTrue(store.playing)
    XCTAssertEqual(store.playbackDuration, 18)
    XCTAssertNil(driver.currentSource(first.id))
    await gate.release(1)
    try await wait { await gate.calls == 2 }
    XCTAssertEqual(store.playbackPosition, 1)

    store.pause()
    store.seek(17.5)
    XCTAssertEqual(store.playbackPosition, 17.5)
    XCTAssertFalse(store.playing)
    XCTAssertFalse(driver.resume(id: UUID()))
    store.play()
    try await wait { await gate.calls == 3 }
    await gate.release(2)
    await gate.release(3)
    try await wait { await gate.calls == 4 }
    let next = try XCTUnwrap(store.current)
    XCTAssertEqual(next.track.id, tracks[1].id)
    XCTAssertEqual(store.playbackPosition, 0)
    XCTAssertTrue(store.playing)
    XCTAssertFalse(driver.hasPrepared(first.id))
    store.addConnection()
    await gate.release(4)
    XCTAssertFalse(driver.resume(id: next.id))
    XCTAssertNil(store.current)
    XCTAssertFalse(store.playing)
  }

  func testReplacementDiscardsPausedTicksEvenForTheSameOccurrence() async throws {
    let gate = controlledSleep()
    let driver = SamplePlaybackDriver(clock: .init(sleep: { await gate.wait(for: $0) }))
    var positions: [Double] = []
    driver.onEvent = { if case .position(_, let seconds) = $0 { positions.append(seconds) } }
    let entry = item(source)
    try await driver.start([entry], position: 3)
    try await wait { await gate.calls == 1 }
    driver.pause()
    try await driver.start([entry], position: 8)
    try await wait { await gate.calls == 2 }
    await gate.release(1)
    await gate.release(2)
    try await wait { await gate.calls >= 3 }
    driver.stop()
    XCTAssertEqual(positions, [3, 8, 9])
    XCTAssertFalse(driver.hasPrepared(entry.entry.id))
  }

  func testSampleExitRetiresTheCatalogAndCannotCarryPreferencesToAnotherVisit() async throws {
    let sample = PlayerStore.sample()
    let service = FixtureCatalog(source: source, singleLibrary: true)
    await sample.enterFixture(service: service)
    XCTAssertTrue(sample.isSample)
    XCTAssertTrue(sample.isFixture)
    XCTAssertNil(sample.downloads)
    XCTAssertNil(sample.bookDownloads)
    XCTAssertNil(sample.desktop)
    XCTAssertTrue(sample.connections.isEmpty)
    let browser = try XCTUnwrap(sample.browser)
    var layout = HomeLayout()
    layout.setVisible(false, section: .discover)
    browser.setHomeLayout(layout, scope: browser.scope)
    XCTAssertEqual(browser.homeLayout, layout)
    do {
      _ = try await sample.signInCodeAvailability(on: ServerAddress("https://fixture.invalid"))
      XCTFail("Sample accounts cannot contact the sign-in service")
    } catch let failure as ConnectionStepError {
      XCTAssertEqual(failure.step, .serverInfo)
      XCTAssertEqual(failure.category, .client)
      XCTAssertEqual(failure.reason, ClientError.forbidden.errorDescription)
    }
    sample.addConnection()
    XCTAssertNil(sample.active)
    XCTAssertNil(sample.browser)
    XCTAssertFalse(browser.metadataIsCurrent)
    let fresh = PlayerStore.sample()
    await fresh.enterFixture(service: FixtureCatalog(source: source, singleLibrary: true))
    XCTAssertEqual(fresh.browser?.homeLayout, HomeLayout())
    fresh.addConnection()
  }

  func testRemoteSourcesAndTransfersAreUnavailable() async throws {
    let driver = SamplePlaybackDriver()
    let remote = item(try XCTUnwrap(URL(string: "https://fixture.invalid/stream")))
    var emitted = false
    driver.onEvent = { _ in emitted = true }
    do {
      try await driver.start([remote], position: 0)
      XCTFail("Sample playback accepted a remote source")
    } catch {
      XCTAssertEqual(error as? ClientError, .forbidden)
    }
    do {
      _ = try await driver.prebuffer(item(source), position: 0)
      XCTFail("Sample playback prepared a transfer")
    } catch {
      XCTAssertEqual(error as? ClientError, .forbidden)
    }
    XCTAssertFalse(emitted)
    XCTAssertFalse(driver.resume(id: remote.entry.id))
  }
}
