import XCTest

@testable import JukeboxCore

@MainActor final class UpcomingQueueTests: XCTestCase, StoreTestSupport {
  private func playing() async throws -> (PlayerStore, DriverSpy) {
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: LookaheadCatalog())
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { driver.prepared.count == 2 }
    return (store, driver)
  }

  func testRemovalAndPlayNextUndoKeepExactOccurrencesAndLiveClock() async throws {
    let (store, driver) = try await playing()
    let repeated = try XCTUnwrap(store.current)
    store.enqueue(repeated.track, next: false)
    let original = store.queueContents
    let last = original.entries.count - 1
    let revision = store.outputRevision
    let moved = try XCTUnwrap(store.editUpcoming(
      .move(before: 1), at: last, membership: original.id, revision: revision))
    XCTAssertEqual(store.queue.successor, original.entries[last])
    XCTAssertNotEqual(store.queue.successor?.id, repeated.id)
    driver.onEvent?(.position(repeated.id, 6))
    store.undoUpcoming(moved)
    XCTAssertEqual(store.queue.entries, original.entries)
    XCTAssertEqual(store.queue.position, 6)
    XCTAssertFalse(store.canUndoUpcoming(moved))
    let removed = try XCTUnwrap(store.editUpcoming(
      .remove, at: 1, membership: store.queueContents.id, revision: revision))
    XCTAssertEqual(store.queue.successor, original.entries[2])
    driver.onEvent?(.position(repeated.id, 9))
    store.undoUpcoming(removed)
    XCTAssertEqual(store.queue.entries, original.entries)
    XCTAssertEqual(store.queue.position, 9)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(driver.current, repeated.id)
    XCTAssertTrue(store.playbackRequested)
    await store.logout()
  }

  func testUndoPreservesPausedShuffleOrderAndCannotReplaceLaterEdits() async throws {
    let (store, _) = try await playing()
    store.pause()
    let original = store.queue.entries
    store.toggleShuffle()
    let shuffled = store.queueContents
    let revision = store.outputRevision
    let moved = try XCTUnwrap(store.editUpcoming(
      .move(before: 1), at: 2, membership: shuffled.id, revision: revision))
    XCTAssertFalse(store.shuffleEnabled)
    store.undoUpcoming(moved)
    XCTAssertTrue(store.shuffleEnabled)
    XCTAssertEqual(store.queue.entries, shuffled.entries)
    store.toggleShuffle()
    XCTAssertEqual(store.queue.entries, original)
    XCTAssertFalse(store.playbackRequested)
    let snapshot = store.queueContents.id
    XCTAssertNil(store.editUpcoming(.remove, at: 0, membership: snapshot, revision: revision))
    XCTAssertNil(store.editUpcoming(.move(before: 0), at: 1, membership: snapshot, revision: revision))
    let removed = try XCTUnwrap(store.editUpcoming(.remove, at: 2, membership: snapshot, revision: revision))
    XCTAssertNil(store.editUpcoming(.remove, at: 1, membership: snapshot, revision: revision))
    store.move(from: 2, to: 1)
    let changed = store.queue.entries
    store.undoUpcoming(removed)
    XCTAssertEqual(store.queue.entries, changed)
    await store.logout()
  }

  func testAnAdvanceDuringObservationProtectsTheNewCurrentSong() async throws {
    let (store, driver) = try await playing()
    let original = store.queueContents
    let revision = store.outputRevision
    driver.allowsPreparedAdvance = true
    driver.beforeObserve = { [weak driver] in
      driver?.beforeObserve = nil
      _ = driver?.advancePrepared(to: original.entries[1].id)
    }
    XCTAssertNil(store.editUpcoming(.remove, at: 1, membership: original.id, revision: revision))
    XCTAssertEqual(store.current, original.entries[1])
    XCTAssertEqual(store.queueContents.id, original.id)
    XCTAssertNil(store.editUpcoming(.remove, at: 2, membership: original.id, revision: revision))
    await store.logout()
  }

  func testUndoCannotRestoreTheLastSongFromARevokedAndRegrantedLibrary() async throws {
    let (store, _) = memoryPlayer()
    let api = HeldCatalog()
    await api.respondWithArtwork(nil)
    await store.enterFixture(service: api)
    let album = try await acceptedAlbumSelection(store)
    store.playSelection(album)
    try await wait { store.playing }
    let browser = try XCTUnwrap(store.browser)
    let foreign = try XCTUnwrap(store.playbackOrigin(library: "fixture-concerts"))
    let original = store.queue.entries
    let revision = store.outputRevision
    store.enqueue(try XCTUnwrap(album.items.first), next: false, origin: foreign)
    XCTAssertEqual(store.queue.entries.last?.libraryID, foreign.library)
    let undo = try XCTUnwrap(store.editUpcoming(
      .remove, at: original.count, membership: store.queueContents.id, revision: revision))
    XCTAssertTrue(store.canUndoUpcoming(undo))
    let membership = store.queueContents.id
    await api.setLibraries(["fixture-music"])
    await browser.loadLibraries()
    XCTAssertFalse(store.canUndoUpcoming(undo))
    store.undoUpcoming(undo)
    XCTAssertEqual(store.queue.entries, original)
    await api.setLibraries(["fixture-music", "fixture-concerts"])
    await browser.loadLibraries()
    let fresh = try XCTUnwrap(store.playbackOrigin(library: foreign.library))
    XCTAssertNotEqual(foreign, fresh)
    XCTAssertEqual(store.outputRevision, revision)
    XCTAssertEqual(store.queueContents.id, membership)
    XCTAssertFalse(store.canUndoUpcoming(undo))
    store.undoUpcoming(undo)
    XCTAssertEqual(store.queue.entries, original)
    await store.logout()
  }
}
