import XCTest

@testable import JukeboxCore

@MainActor final class AlbumContinuationTests: XCTestCase, StoreTestSupport {
  private var first: MusicItem { CatalogFixtures.album(0) }
  private var second: MusicItem { CatalogFixtures.album(1) }

  private func player(_ api: HeldCatalog = HeldCatalog()) async throws -> (PlayerStore, DriverSpy, PlaybackOrigin) {
    let (store, driver) = memoryPlayer()
    addTeardownBlock {
      await api.releaseAll()
      await api.releaseAllDetails()
    }
    await api.respondWithArtwork(nil)
    await store.enterFixture(service: api)
    let browser = try XCTUnwrap(store.browser)
    await browser.start()
    return (store, driver, try XCTUnwrap(store.playbackOrigin(library: browser.authorizedLibrary)))
  }

  private func playingFirstAlbum(_ api: HeldCatalog = HeldCatalog()) async throws
    -> (PlayerStore, DriverSpy, PlaybackOrigin)
  {
    let (store, driver, origin) = try await player(api)
    store.playItems(CatalogFixtures.tracks(first), origin: origin)
    try await wait { driver.prepared.count == 2 }
    return (store, driver, origin)
  }

  private func timeline(_ store: PlayerStore, recommendations: AlbumRecommendations = .empty) -> AlbumTimeline? {
    let origin = store.playbackOrigin(library: store.current?.libraryID)
    return AlbumTimeline(store, boundary: store.albumBoundary(origin: origin, recommendations: recommendations))
  }

  func testAlbumTimelineUsesOnlyCurrentRecordAndHonorsReportedDuration() async throws {
    let (store, driver, origin) = try await player()
    store.playItems(CatalogFixtures.tracks(first) + CatalogFixtures.tracks(second), startAt: 5, origin: origin)
    try await wait { store.playing }
    let current = try XCTUnwrap(store.current)
    driver.onEvent?(.timeline(current.id, duration: 21, seekableEnd: 21))
    let album = try XCTUnwrap(timeline(store))
    XCTAssertEqual(album.trackNumber, 2)
    XCTAssertEqual(album.offset, 18)
    XCTAssertEqual(Array(album.ticks), [18, 39, 57])
    XCTAssertEqual(album.duration, 75)
    XCTAssertNil(album.target(at: .nan))
    XCTAssertEqual(album.target(at: -1)?.index, 4)
    XCTAssertEqual(album.target(at: 39)?.index, 6)
    XCTAssertEqual(album.target(at: 39)?.position, 0)
    XCTAssertEqual(album.target(at: 90)?.index, 7)
    XCTAssertEqual(try XCTUnwrap(album.target(at: 90)?.position), 17.95, accuracy: 0.001)
    store.seekAlbum(28, in: album)
    XCTAssertEqual(driver.lastSeek, 10)
    XCTAssertEqual(driver.starts, 1)
  }

  func testAlbumScrubberChoosesTheNextSongAtFractionalMarkers() async throws {
    let (store, driver, _) = try await playingFirstAlbum()
    let occurrence = try XCTUnwrap(store.current).id
    for duration in [18.3, 18.7] {
      driver.onEvent?(.timeline(occurrence, duration: duration, seekableEnd: duration))
      let album = try XCTUnwrap(timeline(store))
      XCTAssertEqual(album.ticks.first, duration)
      let cursor = Float(duration)
      func target(_ input: Float) -> (index: Int, position: Double)? {
        album.target(at: AlbumTimeline.sliderTime(input, ticks: album.ticks))
      }
      XCTAssertEqual(target(cursor.nextDown)?.index, 0)
      XCTAssertEqual(target(cursor)?.index, 1)
      XCTAssertEqual(target(cursor)?.position, 0)
      XCTAssertEqual(target(cursor.nextUp)?.index, 1)
      XCTAssertGreaterThan(try XCTUnwrap(target(cursor.nextUp)?.position), 0)
    }
  }

  func testAlbumSeekPreservesPauseAndStartsAtExactOffsetAcrossOccurrences() async throws {
    let (store, driver, _) = try await playingFirstAlbum()
    let album = try XCTUnwrap(timeline(store))
    let entries = store.queue.entries
    store.pause()
    store.seekAlbum(43, in: album)
    XCTAssertEqual(store.current, entries[2])
    XCTAssertEqual(store.playbackPosition, 7)
    XCTAssertEqual(store.phase, .paused)
    XCTAssertNil(driver.current)
    XCTAssertEqual(driver.startedPositions, [0])
    store.play()
    try await wait { driver.prepared.count == 2 }
    XCTAssertEqual(driver.startedPositions, [0, 7])
    driver.allowsPreparedAdvance = true
    store.seekAlbum(59, in: try XCTUnwrap(timeline(store)))
    try await wait { store.playing && driver.current == entries[3].id }
    XCTAssertEqual(driver.startedPositions, [0, 7, 5])
    XCTAssertEqual(store.queue.entries, entries)
    store.seekAlbum(2, in: try XCTUnwrap(timeline(store)))
    try await wait { store.playing && driver.current == entries[0].id }
    XCTAssertEqual(driver.startedPositions.last, 2)
  }

  func testAlbumSeekRejectsAnEditedQueueOrANativeAdvanceDuringDrag() async throws {
    let (store, driver, origin) = try await playingFirstAlbum()
    let original = try XCTUnwrap(timeline(store))
    store.enqueueSelection(PlaybackSelection(items: CatalogFixtures.tracks(second), origin: origin), next: false)
    let edited = try XCTUnwrap(timeline(store))
    XCTAssertNotEqual(original.boundary.membership, edited.boundary.membership)
    store.seekAlbum(39, in: original)
    XCTAssertEqual(store.queueIndex, 0)
    driver.current = store.queue.successor?.id
    store.seekAlbum(39, in: edited)
    XCTAssertEqual(store.queueIndex, 1)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertNil(driver.lastSeek)
    store.toggleShuffle()
    XCTAssertNil(timeline(store))
  }

  func testSongSleepRetiresNativeLookaheadAndOverridesRepeatOnce() async throws {
    let (store, driver, _) = try await playingFirstAlbum()
    let entries = store.queue.entries
    store.setSleepTimer(endOfSong: entries[0].id)
    XCTAssertEqual(driver.prepared, [entries[0].id])
    store.setSleepTimer(minutes: nil)
    try await wait { driver.prepared.count == 2 }
    store.setSleepTimer(minutes: 15)
    store.setSleepTimer(endOfSong: entries[0].id)
    XCTAssertNil(store.sleepTimerDeadline)
    XCTAssertEqual(store.sleepTimerEnd, .song)
    store.setRepeatMode(.one)
    driver.finishCurrent()
    XCTAssertNil(store.sleepTimerEnd)
    XCTAssertEqual(store.phase, .paused)
    XCTAssertEqual(store.repeatMode, .one)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(store.queue.entries, entries)
  }

  func testAlbumSleepAllowsInternalAdvancesAndPreservesTheNextRecord() async throws {
    let (store, driver, origin) = try await playingFirstAlbum()
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    store.setSleepTimer(endOfAlbum: boundary, occurrence: try XCTUnwrap(store.current?.id))
    try await store.setNextAlbum(second, at: boundary)
    let entries = store.queue.entries
    for _ in 0..<3 {
      try await wait { driver.prepared.count == 2 }
      driver.advance()
    }
    await store.deferredPlaybackSettlementForCheck()()
    XCTAssertEqual(store.sleepTimerEnd, .album)
    XCTAssertEqual(driver.prepared, [boundary.id])
    driver.finishCurrent()
    XCTAssertEqual(store.phase, .paused)
    XCTAssertNil(store.sleepTimerEnd)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(store.queue.entries, entries)
    XCTAssertEqual(store.queue.successor?.track.albumID, second.id)
  }

  func testSleepSelectionRejectsStaleCommandsAndExpiresOnSkipEditOrHandoff() async throws {
    let (store, driver, origin) = try await playingFirstAlbum()
    let entries = store.queue.entries
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    driver.current = entries[1].id
    store.setSleepTimer(endOfSong: entries[0].id)
    XCTAssertEqual(store.current?.id, entries[1].id)
    XCTAssertNil(store.sleepTimerEnd)
    store.setSleepTimer(endOfAlbum: boundary, occurrence: entries[1].id)
    XCTAssertEqual(store.sleepTimerEnd, .album)
    store.remove([boundary.id])
    store.setSleepTimer(endOfAlbum: boundary, occurrence: entries[1].id)
    XCTAssertNil(store.sleepTimerEnd)
    store.setSleepTimer(endOfSong: entries[1].id)
    store.next()
    try await wait { store.playing && store.current?.id == entries[2].id }
    XCTAssertNil(store.sleepTimerEnd)
    store.setSleepTimer(endOfSong: entries[2].id)
    XCTAssertEqual(store.sleepTimerEnd, .song)
    store.yieldToMedia()
    XCTAssertNil(store.sleepTimerEnd)
  }

  func testLateLookaheadCannotRestartAfterSongSleepIsArmed() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await player(api)
    driver.beforeStart = { await api.hold() }
    store.playItems(CatalogFixtures.tracks(first), origin: origin)
    try await wait { await api.pendingRequests == [1] }
    let settle = store.deferredPlaybackSettlementForCheck()
    let occurrence = try XCTUnwrap(store.current?.id)
    store.setSleepTimer(endOfSong: occurrence)
    await api.releaseAll()
    await settle()
    XCTAssertEqual(driver.prepared, [occurrence])
    driver.finishCurrent()
    XCTAssertEqual(store.phase, .paused)
    XCTAssertEqual(driver.starts, 1)
  }

  func testAlbumPairSelectionLeavesPlaybackAloneAndPreservesOrderForNextAndLater() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await playingFirstAlbum(api)
    let initial = store.queue.entries
    let pair = [second, first]
    let expected = pair.flatMap { CatalogFixtures.tracks($0) }.map(\.id)
    let edit = store.queueEditIsCurrent()
    let selection = try await store.albumPairSelection(pair, origin: origin)
    XCTAssertTrue(edit())
    XCTAssertEqual(selection.origin, origin)
    XCTAssertEqual(selection.items.map(\.id), expected)
    XCTAssertNil(selection.playlist)
    XCTAssertEqual(store.queue.entries, initial)
    XCTAssertTrue(store.playing)
    XCTAssertNil(store.lastAddition)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
    let requests = await api.detailCalls
    XCTAssertEqual(requests, 2)
    for album in pair {
      let detail = try XCTUnwrap(store.browser?.detail(album))
      XCTAssertEqual(detail.tracks.map(\.id), CatalogFixtures.tracks(album).map(\.id))
    }

    store.enqueueSelection(selection, next: true)
    XCTAssertFalse(edit())
    let inserted = [initial[0].track.id] + expected + initial.dropFirst().map(\.track.id)
    XCTAssertEqual(store.queue.entries.map(\.track.id), inserted)
    store.enqueueSelection(selection, next: false)
    XCTAssertEqual(store.queue.entries.map(\.track.id), inserted + expected)
    XCTAssertEqual(store.current, initial.first)
    XCTAssertEqual(driver.starts, 1)
  }

  func testAlbumPairSelectionRejectsInvalidPairsAndStaleOriginsBeforeLoading() async throws {
    let api = HeldCatalog()
    let (store, _, origin) = try await player(api)
    let invalid = [[first], [first, first], [first, CatalogFixtures.album(4)], [first, CatalogFixtures.tracks(second)[0]]]
    for pair in invalid {
      do {
        _ = try await store.albumPairSelection(pair, origin: origin)
        XCTFail("Expected two different albums with cover art")
      } catch AlbumContinuationError.unavailable {}
    }
    let other = try XCTUnwrap(store.playbackOrigin(library: "fixture-concerts"))
    let retired = PlaybackOrigin(account: origin.account, library: origin.library, root: UUID())
    for stale in [other, retired] {
      do {
        _ = try await store.albumPairSelection([first, second], origin: stale)
        XCTFail("Only the current library and root may load a pair")
      } catch is CancellationError {}
    }
    let requests = await api.detailCalls
    XCTAssertEqual(requests, 0)
  }

  func testAlbumPairSelectionRejectsFailedOrInvalidSecondAlbumEvenWhenCached() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await playingFirstAlbum(api)
    let initial = store.queue.entries
    let pair = [first, second]
    _ = try await store.albumPairSelection(pair, origin: origin)
    await api.holdDetails()
    let missingArt = MusicItem(
      id: second.id, title: second.title, artist: second.artist, album: second.album,
      duration: second.duration, number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    let songs = CatalogFixtures.tracks(second)
    let replacements: [MusicAlbumPage?] = [
      nil,
      MusicAlbumPage(album: second, tracks: Array(songs.dropLast())),
      MusicAlbumPage(album: second, tracks: MusicItem.fixtureTracks),
      MusicAlbumPage(album: missingArt, tracks: songs),
    ]
    for replacement in replacements {
      let start = await api.detailCalls
      let load = Task { try await store.albumPairSelection(pair, origin: origin) }
      try await wait { await api.detailCalls == start + 1 }
      await api.releaseDetail(start + 1)
      try await wait { await api.detailCalls == start + 2 }
      XCTAssertEqual(store.queue.entries, initial)
      await api.releaseDetail(start + 2, error: replacement == nil ? .unavailable : nil, page: replacement)
      do {
        _ = try await load.value
        XCTFail("Neither the first record alone nor a cached second record can be added")
      } catch AlbumContinuationError.unavailable {}
      XCTAssertEqual(store.queue.entries, initial)
      XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
      XCTAssertTrue(store.playing)
      XCTAssertEqual(driver.starts, 1)
    }
  }

  func testAlbumPairSelectionDiscardsCancellationAndLibraryRoundTrip() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await player(api)
    let browser = try XCTUnwrap(store.browser)
    let pair = [first, second]
    await api.holdDetails()
    let cancelled = Task { try await store.albumPairSelection(pair, origin: origin) }
    try await wait { await api.detailCalls == 1 }
    cancelled.cancel()
    await api.releaseDetail(1)
    do {
      _ = try await cancelled.value
      XCTFail("Cancellation must prevent loading the second record")
    } catch is CancellationError {}

    let stale = Task { try await store.albumPairSelection(pair, origin: origin) }
    try await wait { await api.detailCalls == 2 }
    await api.releaseDetail(2)
    try await wait { await api.detailCalls == 3 }
    browser.selectLibrary("fixture-concerts")
    browser.selectLibrary(origin.library)
    XCTAssertEqual(browser.authorizedLibrary, origin.library)
    await api.releaseAllDetails()
    do {
      _ = try await stale.value
      XCTFail("Returning to the same library must not restore a retired selection")
    } catch is CancellationError {}
    XCTAssertTrue(store.queue.entries.isEmpty)
    XCTAssertEqual(driver.starts, 0)
  }

  func testPairIsOrderedAtomicAndTogglesWithoutReloadOrNewOccurrences() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await player(api)
    store.toggleShuffle()
    store.setRepeatMode(.one)
    let pair = [first, second]
    await api.holdDetails()
    store.toggleAlbumPair(pair, origin: origin)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .loading)
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { await api.detailCalls == 1 }
    await api.releaseDetail(1)
    try await wait { await api.detailCalls == 2 }
    XCTAssertTrue(store.queue.entries.isEmpty)
    await api.releaseAllDetails()
    try await wait { driver.prepared.count == 2 }
    let entries = store.queue.entries
    XCTAssertEqual(entries.map(\.track.id), pair.flatMap { CatalogFixtures.tracks($0) }.map(\.id))
    XCTAssertFalse(store.shuffleEnabled)
    XCTAssertEqual(store.repeatMode, .off)
    XCTAssertNil(store.lastAddition)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .playing)
    XCTAssertEqual(store.albumPairState([second, first], origin: origin), .ready)
    store.toggleAlbumPair(pair, origin: origin)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .paused)
    store.toggleAlbumPair(pair, origin: origin)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .playing)
    XCTAssertEqual(store.queue.entries, entries)
    let calls = await api.detailCalls
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(driver.starts, 1)
    store.select(try XCTUnwrap(entries.last?.id))
    try await wait { driver.current == entries.last?.id }
    driver.finishCurrent()
    XCTAssertFalse(store.playbackRequested)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
  }

  func testPlayBothAcceptsEveryAvailableSongInOrderWithoutPromotingFragmentsToFullAlbums() async throws {
    let api = HeldCatalog()
    let (store, driver, origin) = try await player(api)
    let numbers = [1, 4, 8]
    var partial = second
    partial.trackCount = numbers.count
    let tracks = zip(CatalogFixtures.tracks(partial), numbers).map { item, number in
      MusicItem(id: item.id, title: item.title, artist: item.artist, album: item.album, duration: item.duration,
        number: number, kind: "Audio", imageID: nil, imageTag: nil, albumID: partial.id)
    }
    let pair = [first, partial]
    var detail = partial
    detail.trackCount = nil
    await api.holdDetails()
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { await api.detailCalls == 1 }
    await api.releaseDetail(1)
    try await wait { await api.detailCalls == 2 }
    await api.releaseDetail(2, page: MusicAlbumPage(album: detail, tracks: Array(tracks.prefix(2))))
    try await wait { store.albumPairState(pair, origin: origin) == .failed(album: partial.title) }
    XCTAssertTrue(store.queue.entries.isEmpty)
    XCTAssertEqual(driver.starts, 0)
    XCTAssertNil(store.error)

    store.toggleAlbumPair(pair, origin: origin)
    try await wait { await api.detailCalls == 3 }
    await api.releaseDetail(3)
    try await wait { await api.detailCalls == 4 }
    await api.releaseDetail(4, page: MusicAlbumPage(album: detail, tracks: tracks))
    try await wait { store.playing }
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .playing)
    XCTAssertEqual(store.queue.entries.map(\.track.id), (CatalogFixtures.tracks(first) + tracks).map(\.id))
    XCTAssertEqual(store.queue.entries.suffix(3).map(\.track.number), numbers)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertNil(store.albumBoundary(origin: origin))
    store.select(try XCTUnwrap(store.queue.entries.last?.id))
    XCTAssertNil(store.albumBoundary(origin: origin))
    let picks = AlbumRecommendations(
      entries: pair.map { DiscoveryAlbum(item: $0) }, songs: tracks.map { DiscoverySong(item: $0) },
      recent: [], lastPlayed: [:])
    XCTAssertNil(picks.feature(.time))
    XCTAssertEqual(Set(picks.standalone.map(\.id)), Set(tracks.map(\.id)))
  }

  func testFailedSecondRecordOrLateResponseCannotOverwriteTheExistingSelection() async throws {
    let api = HeldCatalog()
    let (store, _, origin) = try await playingFirstAlbum(api)
    let initial = store.queue.entries
    await api.holdDetails()
    let pair = [first, second]
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { await api.detailCalls == 1 }
    await api.releaseDetail(1)
    try await wait { await api.detailCalls == 2 }
    await api.releaseDetail(2, error: .unavailable)
    try await wait { store.albumPairState(pair, origin: origin) == .failed(album: second.title) }
    XCTAssertEqual(store.queue.entries, initial)
    XCTAssertTrue(store.playing)
    XCTAssertNil(store.error)
    XCTAssertEqual(store.albumPairState([second, first], origin: origin), .ready)
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { await api.detailCalls == 3 }
    let retired = store.deferredPlaybackSettlementForCheck()
    store.pause()
    await api.releaseAllDetails()
    await retired()
    XCTAssertFalse(store.playbackRequested)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
    XCTAssertEqual(store.queue.entries, initial)
  }

  func testChooseChangeAndStopOnlyReplaceTheTailOwnedByThisDecision() async throws {
    let (store, driver, origin) = try await player()
    store.playItems(CatalogFixtures.tracks(first), startAt: 3, origin: origin)
    try await wait { store.playing }
    let initial = store.queue.entries
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    try await store.setNextAlbum(second, at: boundary)
    try await wait { driver.prepared.count == 2 }
    XCTAssertEqual(driver.prepared.last, store.queue.successor?.id)
    let queued = try XCTUnwrap(store.albumBoundary(origin: origin))
    XCTAssertEqual(queued.queued?.id, second.id)
    XCTAssertFalse(queued.fixed)
    let other = CatalogFixtures.album(2)
    try await store.setNextAlbum(other, at: queued)
    try await wait { driver.prepared.count == 2 }
    XCTAssertEqual(driver.prepared.last, store.queue.successor?.id)
    XCTAssertEqual(store.queue.successor?.track.albumID, other.id)
    XCTAssertEqual(store.queue.entries.count, 8)
    try await store.setNextAlbum(nil, at: XCTUnwrap(store.albumBoundary(origin: origin)))
    XCTAssertEqual(store.queue.entries, initial)
    XCTAssertEqual(driver.prepared, [boundary.id])
    XCTAssertEqual(driver.starts, 1)
    driver.finishCurrent()
    XCTAssertFalse(store.playbackRequested)
    XCTAssertNil(driver.current)
  }

  func testManualQueueEditWinsOverAnAlbumRequestInFlight() async throws {
    let api = HeldCatalog()
    let (store, _, origin) = try await playingFirstAlbum(api)
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    await api.holdDetails()
    let update = Task { try await store.setNextAlbum(second, at: boundary) }
    try await wait { await api.detailCalls == 1 }
    store.enqueue(CatalogFixtures.tracks(second)[0], next: false, origin: origin)
    let afterEdit = store.queue.entries
    await api.releaseAllDetails()
    do {
      try await update.value
      XCTFail("A stale choice must lose to the manual queue edit")
    } catch AlbumContinuationError.queueChanged {}
    XCTAssertEqual(store.queue.entries, afterEdit)
    XCTAssertEqual(afterEdit.count, 5)
    XCTAssertNil(store.albumBoundary(origin: origin))
  }

  func testExistingPairKeepsItsPreparedSuccessorAndEndsAfterTheSecondAlbum() async throws {
    let (store, driver, origin) = try await player()
    store.toggleAlbumPair([first, second], origin: origin)
    try await wait { driver.prepared.count == 2 }
    let fixed = try XCTUnwrap(store.albumBoundary(origin: origin))
    XCTAssertTrue(fixed.fixed)
    XCTAssertEqual(fixed.queued?.id, second.id)
    do {
      try await store.setNextAlbum(nil, at: fixed)
      XCTFail("A pre-existing second album must be preserved")
    } catch AlbumContinuationError.queueChanged {}
    let occurrences = store.queue.entries
    for _ in 0..<3 {
      try await wait { driver.prepared.count == 2 }
      driver.advance()
    }
    try await wait { driver.prepared.count == 2 }
    XCTAssertEqual(store.current?.id, fixed.id)
    let pair = CatalogFixtures.tracks(first) + CatalogFixtures.tracks(second)
    XCTAssertEqual(occurrences.map(\.track.id), pair.map(\.id))
    XCTAssertEqual(driver.prepared, [fixed.id, occurrences[4].id])
    for entry in occurrences.dropFirst(4) {
      try await wait { driver.prepared.count == 2 }
      driver.advance()
      XCTAssertEqual(store.current?.id, entry.id)
    }
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(store.queue.entries, occurrences)
    XCTAssertNil(store.albumBoundary(origin: origin)?.queued)
    driver.finishCurrent()
    XCTAssertEqual(store.phase, .paused)
    XCTAssertFalse(store.playbackRequested)
    XCTAssertEqual(driver.starts, 1)
  }

  func testAThirdAlbumRemainsInTheQueueAfterThePair() async throws {
    let (store, driver, origin) = try await player()
    let third = CatalogFixtures.tracks(CatalogFixtures.album(2))
    let pair = CatalogFixtures.tracks(first) + CatalogFixtures.tracks(second)
    store.toggleAlbumPair([first, second], origin: origin)
    try await wait { driver.prepared.count == 2 }
    store.enqueueSelection(PlaybackSelection(items: third, origin: origin), next: false)
    XCTAssertEqual(store.albumPairState([first, second], origin: origin), .playing)
    store.toggleAlbumPair([first, second], origin: origin)
    XCTAssertEqual(store.albumPairState([first, second], origin: origin), .paused)
    store.toggleAlbumPair([first, second], origin: origin)
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    XCTAssertTrue(boundary.fixed)
    XCTAssertEqual(boundary.queued?.id, second.id)
    XCTAssertEqual(store.queue.entries.map(\.track.id), (pair + third).map(\.id))
    for _ in pair {
      try await wait { driver.prepared.count == 2 }
      driver.advance()
    }
    XCTAssertEqual(store.current?.track.id, third.first?.id)
    XCTAssertEqual(store.albumPairState([first, second], origin: origin), .ready)
    XCTAssertEqual(driver.starts, 1)
  }

  func testManualSkipToChosenAlbumPreservesItsOrderAndClearsTheDecision() async throws {
    let (store, driver, origin) = try await player()
    store.playItems(CatalogFixtures.tracks(first), startAt: 3, origin: origin)
    try await wait { store.playing }
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    try await store.setNextAlbum(second, at: boundary)
    try await wait { driver.prepared.count == 2 }
    let items = store.queue.entries
    store.next()
    try await wait { store.playing && store.current?.track.albumID == self.second.id }
    XCTAssertEqual(store.current?.id, items[4].id)
    XCTAssertEqual(store.queue.entries, items)
    XCTAssertNil(store.albumBoundary(origin: origin)?.decision)
  }

  func testMacPairCommandUsesBothCompleteAlbumsAndRefusesFalseConfirmation() async throws {
    let pair = [first, second]
    let tracks = pair.flatMap { CatalogFixtures.tracks($0) }
    let permission: [String: Any] = [
      "sessionId": "test", "revision": 1, "generation": 1,
      "serverId": "invented-server", "userId": "invented-listener",
    ]
    let idle: [String: Any] = ["status": "stopped", "transfer": permission, "output": "desktop", "controls": true]
    let rows: [[String: Any]] = tracks.prefix(4).map { track in
      ["entryId": track.id, "title": track.title, "source": [
        "kind": "jellyfin", "serverId": "invented-server", "userId": "invented-listener", "itemId": track.id,
      ]]
    }
    let active: [String: Any] = idle.merging([
      "sessionId": "test", "revision": 1, "status": "playing", "positionMs": 0,
      "current": rows[0], "upNext": Array(rows.dropFirst()), "hasMore": true,
    ]) { _, new in new }
    let truncated = active.merging(["hasMore": false]) { _, new in new }
    let onSecond = truncated.merging(["current": rows[1], "upNext": Array(rows.dropFirst(2))]) { _, new in new }
    let paused = onSecond.merging(["status": "paused"]) { _, new in new }
    let alone = onSecond.merging(["upNext": []]) { _, new in new }
    let http = ScriptedHTTP([
      (200, ["deviceName": "Studio", "token": String(repeating: "b", count: 64)]),
      (200, idle), (200, active), (200, truncated), (200, truncated),
      (200, onSecond), (200, paused), (200, onSecond), (200, alone),
    ])
    let desktop = LinkedDesktop(account: "invented", vault: MemoryVault(), transport: http)
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: FixtureCatalog(source: temporaryFixtureURL()), desktop: desktop)
    await store.browser?.start()
    let origin = try XCTUnwrap(store.playbackOrigin(library: store.browser?.authorizedLibrary))
    await desktop.restore()
    let link = "jukebox://pair?v=1&origin=https%3A%2F%2Fexample.test#" + String(repeating: "a", count: 64)
    await desktop.pair(try XCTUnwrap(DesktopInvitation(link)), catalog: store.transferCatalog)
    let pairing = try XCTUnwrap(desktop.pairing)
    await desktop.read(pairing, player: store)
    XCTAssertTrue(store.macSelected)
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { store.albumPairState(pair, origin: origin) == .playing }
    XCTAssertTrue(store.macAlbumIsCurrent(first, origin: origin))
    XCTAssertFalse(store.macAlbumIsCurrent(second, origin: origin))
    let requests = await http.requests.filter { $0.url?.lastPathComponent == "command" }
    XCTAssertEqual(requests.count, 1)
    let body = try JSONSerialization.jsonObject(with: XCTUnwrap(requests.first?.httpBody)) as? [String: Any]
    XCTAssertEqual(body?["action"] as? String, "playItems")
    XCTAssertEqual(body?["itemIds"] as? [String], tracks.map(\.id))
    XCTAssertNil(store.albumBoundary(origin: origin))
    await desktop.read(pairing, player: store)
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
    store.toggleAlbumPair(pair, origin: origin)
    try await wait { store.error != nil }
    XCTAssertEqual(store.albumPairState(pair, origin: origin), .ready)
    XCTAssertFalse(store.macAlbumIsCurrent(first, origin: origin))
    let mix = PlaybackSelection(items: Array(tracks.prefix(4)), origin: origin)
    store.playSelection(mix, startAt: 1)
    try await wait { !store.outputBusy && store.selectionIsCurrent(mix) }
    XCTAssertFalse(store.macAlbumIsCurrent(first, origin: origin))
    let song = try XCTUnwrap(store.outputEntry?.id)
    store.toggleSelection(mix)
    try await wait { !store.outputBusy && !store.outputRequested }
    store.toggleSelection(mix)
    try await wait { !store.outputBusy && store.outputRequested }
    XCTAssertEqual(store.outputEntry?.id, song)
    let actions = try await http.requests.filter { $0.url?.lastPathComponent == "command" }.map {
      try (JSONSerialization.jsonObject(with: XCTUnwrap($0.httpBody)) as? [String: Any])?["action"] as? String
    }
    XCTAssertEqual(Array(actions.suffix(3)), ["playItems", "pause", "play"])
    let edit = store.queueEditIsCurrent()
    let access = try XCTUnwrap(desktop.access)
    XCTAssertTrue(edit())
    await desktop.read(pairing, player: store)
    XCTAssertEqual(desktop.access, access)
    XCTAssertEqual(desktop.remote.queue?.upNext.count, 0)
    XCTAssertEqual(store.outputEntry?.id, song)
    XCTAssertFalse(edit())
    XCTAssertFalse(store.selectionIsCurrent(mix))
    XCTAssertFalse(store.macAlbumIsCurrent(first, origin: origin))
    XCTAssertTrue(store.queue.entries.isEmpty)
    XCTAssertEqual(driver.starts, 0)
  }

  func testOutputChangeDuringDetailsDiscardsPendingAlbumAndContinuation() async throws {
    let desktop = LinkedDesktop(account: "invented", vault: MemoryVault(), transport: ScriptedHTTP(replies: []))
    let api = HeldCatalog()
    addTeardownBlock { await api.releaseAllDetails() }
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api, desktop: desktop)
    await store.browser?.start()
    let origin = try XCTUnwrap(store.playbackOrigin(library: store.browser?.authorizedLibrary))
    await api.holdDetails()
    store.toggleAlbumPair([first, second], origin: origin)
    try await wait { await api.detailCalls == 1 }
    let settle = store.deferredPlaybackSettlementForCheck()
    desktop.remote.output = .desktop
    await api.releaseDetail(1)
    await settle()
    XCTAssertTrue(store.queue.entries.isEmpty)
    XCTAssertEqual(driver.starts, 0)
    desktop.remote.output = .phone
    store.playItems(CatalogFixtures.tracks(first), origin: origin)
    try await wait { store.playing }
    let entries = store.queue.entries
    let boundary = try XCTUnwrap(store.albumBoundary(origin: origin))
    let update = Task { try await store.setNextAlbum(second, at: boundary) }
    try await wait { await api.detailCalls == 2 }
    desktop.remote.output = .desktop
    await api.releaseAllDetails()
    do {
      try await update.value
      XCTFail("A pending choice must expire when the output changes")
    } catch AlbumContinuationError.queueChanged {}
    XCTAssertEqual(store.queue.entries, entries)
  }

  func testShortOrPartialAlbumsAndOtherPlaybackModesOfferNoContinuation() async throws {
    let (store, _, origin) = try await player()
    let songs = CatalogFixtures.tracks(first)
    store.playItems(Array(songs.dropFirst()), origin: origin)
    XCTAssertNil(store.albumBoundary(origin: origin))
    store.playItems(Array(songs.prefix(2)), origin: origin)
    XCTAssertNil(store.albumBoundary(origin: origin))
    let records = AlbumRecommendations(
      entries: [DiscoveryAlbum(item: first)], songs: [], recent: [], lastPlayed: [:])
    store.playItems(Array(songs.dropLast()), origin: origin)
    XCTAssertNil(timeline(store, recommendations: records))
    store.playItems(songs, origin: origin)
    XCTAssertNotNil(store.albumBoundary(origin: origin))
    XCTAssertNotNil(timeline(store, recommendations: records))
    store.setRepeatMode(.all)
    XCTAssertNil(store.albumBoundary(origin: origin))
    store.setRepeatMode(.off)
    store.toggleShuffle()
    XCTAssertNil(store.albumBoundary(origin: origin))
  }
}
