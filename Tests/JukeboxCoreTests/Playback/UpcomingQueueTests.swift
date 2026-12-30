import XCTest

@testable import JukeboxCore

@MainActor final class UpcomingQueueTests: XCTestCase, StoreTestSupport {
  func testAlbumRunsRespectOccurrenceOrderAndLibraryBoundaries() async {
    func tracks(_ album: Int, in library: String = "fixture-music") -> [QueueEntry] {
      CatalogFixtures.tracks(CatalogFixtures.album(album)).map { QueueEntry($0, libraryID: library) }
    }
    var entries = tracks(0) + [tracks(1)[0], tracks(2)[0]] + tracks(0)
    entries += tracks(0, in: "fixture-concerts") + [tracks(1)[1]]
    let contents = QueueContents(QueueState(entries: entries, index: 1))
    XCTAssertEqual(contents.runs.map(\.range), [0..<4, 4..<6, 6..<10, 10..<14, 14..<15])
    XCTAssertEqual(contents.runs.map(\.isAlbum), [true, false, true, true, false])
    XCTAssertEqual(contents.runs.map(\.showArtists), [false, true, false, false, true])
    XCTAssertEqual(Set(contents.runs.map(\.id)).count, 5)
    XCTAssertEqual(contents.runs.flatMap { contents.entries[$0.range] }, entries)
    XCTAssertTrue(QueueContents().runs.isEmpty)
  }

  private func playing() async throws -> (PlayerStore, DriverSpy) {
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: LookaheadCatalog())
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { driver.prepared.count == 2 }
    return (store, driver)
  }

  func testUndoEarlierRemovalAndReorderKeepThePlayingOccurrenceAndPosition() async throws {
    let (store, driver) = try await playing()
    driver.advance()
    let current = try XCTUnwrap(store.current)
    let entries = store.queueContents.entries
    let revision = store.outputRevision
    XCTAssertNil(store.editUpcoming(.remove, at: 0, membership: store.queueContents.id, revision: revision))
    XCTAssertNil(store.editUpcoming(.remove, at: 1, membership: store.queueContents.id, revision: revision))
    let removal = try XCTUnwrap(store.editQueueSong(
      .remove, at: 0, membership: store.queueContents.id, revision: revision))
    XCTAssertEqual(store.queueIndex, 0)
    XCTAssertEqual(store.current, current)
    driver.onEvent?(.position(current.id, 6))
    store.undoUpcoming(removal)
    XCTAssertEqual(store.queueIndex, 1)
    XCTAssertEqual(store.current, current)
    XCTAssertEqual(store.queue.entries, entries)
    let move = try XCTUnwrap(store.editQueueSong(
      .move(before: 0), at: 2, membership: store.queueContents.id, revision: revision))
    XCTAssertEqual(store.queueIndex, 2)
    store.undoUpcoming(move)
    XCTAssertEqual(store.queueIndex, 1)
    XCTAssertEqual(store.current, current)
    XCTAssertEqual(store.queue.position, 6)
    XCTAssertEqual(store.queue.entries, entries)
    XCTAssertEqual(driver.starts, 1)
    await store.logout()
  }

  func testRestoredQueueRemovalWaitsForMusicLibraryAccess() async throws {
    let (storage, vault, driver) = memoryStoreContext()
    let server = try ServerAddress("https://fixture.invalid")
    let first = Connection(server: server, userID: "one", username: "One")
    let next = Connection(server: server, userID: "two", username: "Two")
    try await storage.saveConnections([first, next])
    for account in [first, next] { await vault.write("fixture-token", account: account.id) }
    let entry = QueueEntry(MusicItem.fixtureTracks[0], libraryID: "fixture-music")
    let saved = QueueState(entries: [entry], position: 2.5)
    try await storage.save(saved, account: next.id)
    let lease = await storage.lease(account: next.id)
    try await storage.saveCatalogPreferencesIfCurrent(
      CatalogBrowsePreferences(lastSection: MediaSection.books.rawValue),
      account: next.id, lease: lease, revision: 1)
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "test",
      factory: { _, _ in ControlledCatalog() })
    await store.bootstrap()
    await store.activate(next)
    let browser = try XCTUnwrap(store.browser)
    await browser.start()
    XCTAssertEqual(browser.mediaMode, .collection(.books))
    XCTAssertTrue(browser.libraries.isEmpty)
    XCTAssertEqual(store.queue, saved)
    let membership = store.queueContents.id
    let revision = store.outputRevision
    XCTAssertFalse(store.canRemoveQueueSong(entry))
    XCTAssertNil(store.editQueueSong(.remove, at: 0, membership: membership, revision: revision))
    XCTAssertEqual(store.queueContents.id, membership)
    XCTAssertEqual(store.outputRevision, revision)
    XCTAssertEqual(store.queue, saved)
    try await store.saveNow()
    let checkpoint = try await storage.restore(account: next.id)
    XCTAssertEqual(checkpoint, saved)

    browser.mediaMode = .music
    await browser.start()
    XCTAssertTrue(store.canRemoveQueueSong(entry))
    let undo = try XCTUnwrap(store.editQueueSong(
      .remove, at: 0, membership: membership, revision: revision))
    XCTAssertNil(store.current)
    store.undoUpcoming(undo)
    XCTAssertEqual(store.current, entry)
    XCTAssertFalse(store.playbackRequested)
    XCTAssertEqual(driver.starts, 0)
  }

  func testUndoCurrentRemovalRestoresExactCopyWithoutTouchingPlayingSuccessor() async throws {
    let (store, driver) = try await playing()
    driver.advance()
    let repeated = try XCTUnwrap(store.current)
    store.enqueue(repeated.track, next: true)
    let before = store.queueContents
    let successor = before.entries[2]
    XCTAssertEqual(repeated.track, successor.track)
    XCTAssertNotEqual(repeated.id, successor.id)
    let revision = store.outputRevision
    let undo = try XCTUnwrap(store.editQueueSong(
      .remove, at: 1, membership: before.id, revision: revision))
    XCTAssertNotEqual(store.outputRevision, revision)
    XCTAssertTrue(store.canUndoUpcoming(undo))
    XCTAssertEqual(store.queue.entries, before.entries.filter { $0.id != repeated.id })
    XCTAssertEqual(store.current, successor)
    try await wait { driver.current == successor.id && driver.prepared.count == 2 }
    let prepared = driver.prepared
    let starts = driver.starts
    let stops = driver.stops
    let playingRevision = store.outputRevision
    driver.onEvent?(.position(successor.id, 5.25))
    store.undoUpcoming(undo)
    XCTAssertEqual(store.queue.entries, before.entries)
    XCTAssertEqual(store.current, successor)
    XCTAssertEqual(store.queueIndex, 2)
    XCTAssertEqual(store.outputRevision, playingRevision)
    XCTAssertEqual(store.playbackPosition, 5.25)
    XCTAssertTrue(store.playing)
    XCTAssertEqual(driver.current, successor.id)
    XCTAssertEqual(driver.prepared, prepared)
    XCTAssertEqual(driver.starts, starts)
    XCTAssertEqual(driver.stops, stops)
    XCTAssertFalse(store.canUndoUpcoming(undo))
    await store.logout()
  }

  func testUndoCurrentRemovalNeverStartsPausedPlaybackOrReplaysHistoryAtEnd() async throws {
    for (count, index, paused) in [(2, 0, true), (2, 1, false), (1, 0, false), (1, 0, true)] {
      let (store, driver) = memoryPlayer()
      await store.enterFixture(service: LookaheadCatalog())
      let album = try await acceptedAlbumSelection(store)
      store.playItems(Array(album.items.prefix(count)), startAt: index, origin: album.origin)
      try await wait { store.playing }
      if paused { store.pause() }
      let before = store.queueContents
      let remaining = before.entries.filter { $0.id != before.entries[index].id }
      let undo = try XCTUnwrap(store.editQueueSong(
        .remove, at: index, membership: before.id, revision: store.outputRevision))
      XCTAssertTrue(store.canUndoUpcoming(undo))
      XCTAssertEqual(store.queue.entries, remaining)
      XCTAssertEqual(store.current, remaining.first)
      XCTAssertFalse(store.playbackRequested)
      store.undoUpcoming(undo)
      XCTAssertEqual(store.queue.entries, before.entries)
      XCTAssertEqual(store.current, remaining.first ?? before.entries[0])
      XCTAssertFalse(store.playbackRequested)
      XCTAssertEqual(driver.starts, 1)
      XCTAssertNil(driver.current)
      await store.logout()
    }
  }

  func testCurrentRemovalUndoCannotReplaceAnotherSongOrEdit() async throws {
    let (store, driver) = try await playing()
    let before = store.queueContents
    let undo = try XCTUnwrap(store.editQueueSong(
      .remove, at: 0, membership: before.id, revision: store.outputRevision))
    try await wait { driver.current == before.entries[1].id && driver.prepared.count == 2 }
    let remaining = store.queueContents
    driver.beforeObserve = { [weak driver] in
      driver?.beforeObserve = nil
      driver?.advance()
    }
    store.undoUpcoming(undo)
    XCTAssertEqual(store.current, before.entries[2])
    XCTAssertEqual(store.queueContents.id, remaining.id)
    XCTAssertFalse(store.canUndoUpcoming(undo))
    store.pause()
    let recent = try XCTUnwrap(store.editQueueSong(
      .remove, at: store.queueIndex, membership: remaining.id, revision: store.outputRevision))
    store.enqueue(before.entries[0].track, next: false)
    let edited = store.queue.entries
    XCTAssertFalse(store.canUndoUpcoming(recent))
    store.undoUpcoming(recent)
    XCTAssertEqual(store.queue.entries, edited)
    await store.logout()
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
