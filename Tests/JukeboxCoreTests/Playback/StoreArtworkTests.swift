import Observation
import Synchronization
import XCTest

@testable import JukeboxCore

extension StoreTests {
  func testArtworkBudgetProtectsNowPlayingAndEvictsBytesWithTheirTone() {
    let cache = ArtworkCache(countLimit: 2, byteLimit: 6)
    let album = ArtworkCache.Key(library: "a", image: "cover", tag: "original")
    let edit = ArtworkCache.Key(library: "a", image: "cover", tag: "edit")
    let otherRoot = ArtworkCache.Key(library: "b", image: "cover", tag: "edit")
    let tone = ArtworkTone(red: 0.4, green: 0.2, blue: 0.6)
    let first = ArtworkCache.Artwork(data: Data([1, 2]), tone: tone)
    let second = ArtworkCache.Artwork(data: Data([3, 4, 5]), tone: nil)
    cache.insert(first, for: album, keeping: album)
    cache.insert(second, for: edit, keeping: album)
    let evictions = Mutex(0)
    withObservationTracking {
      XCTAssertEqual(cache[edit], second)
    } onChange: {
      evictions.withLock { $0 += 1 }
    }
    cache.insert(first, for: otherRoot, keeping: album)
    XCTAssertEqual(evictions.withLock { $0 }, 1)
    XCTAssertNil(cache[edit])
    XCTAssertEqual(cache[album]?.tone, tone)
    XCTAssertEqual(cache.byteCount, 4)
    cache.insert(second, for: otherRoot, keeping: album)
    XCTAssertEqual(cache.byteCount, 5)
    cache.insert(.init(data: Data(repeating: 2, count: 5), tone: nil), for: edit, keeping: album)
    XCTAssertEqual(cache.byteCount, 2)
    XCTAssertNil(cache[otherRoot])
    XCTAssertNil(cache[edit])
    XCTAssertEqual(cache[album], first)
    cache.removeAll()
    XCTAssertNil(cache[album])
    XCTAssertEqual(cache.byteCount, 0)
  }

  func testVisibleArtworkSurvivesEvictionUntilLastViewLeavesAndRetiresOnLogout() async throws {
    try await withCoverStore { store, api, _ in
      let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
      let target = CatalogFixtures.album(0)
      let sameAlbum = CatalogFixtures.tracks(target)[0]
      await api.respondWithArtwork(Data([7]))
      var card = await store.displayCover(target, origin: origin)
      var row = await store.displayCover(sameAlbum, origin: origin)
      XCTAssertNotNil(card)
      XCTAssertTrue(card === row)
      let changes = Mutex(0)
      _ = withObservationTracking { store.cover(target, origin: origin) } onChange: {
        changes.withLock { $0 += 1 }
      }
      for index in 10..<110 { await store.loadCover(CatalogFixtures.album(index), origin: origin) }
      XCTAssertEqual(changes.withLock { $0 }, 0)
      card = nil
      await store.loadCover(target, origin: origin)
      let calls = await api.coverCalls
      XCTAssertEqual(calls, 81)
      XCTAssertEqual(store.cover(target, origin: origin), Data([7]))
      row = nil
      XCTAssertNil(store.cover(target, origin: origin))
      card = await store.displayCover(target, origin: origin)
      XCTAssertEqual(card?.data, Data([7]))
      await store.logout()
      XCTAssertNil(card?.data)
      XCTAssertNil(store.cover(target, origin: origin))
    }
  }

  func testArtworkSecondPassAndRelaunchAvoidNetworkAcrossMemoryEvictions() async throws {
    let albums = (0..<100).map(CatalogFixtures.album).filter { $0.imageID != nil }
    XCTAssertEqual(albums.count, 80)
    let data = Data([4, 2])
    for directory in [nil, temporaryFixtureURL()] {
      let api = HeldCatalog()
      await api.respondWithArtwork(data)
      func player() async throws -> PlayerStore {
        let storage = try directory.map { try LibraryStorage(directory: $0) } ?? LibraryStorage()
        let store = PlayerStore(
          storage: storage, vault: MemoryVault(), driver: DriverSpy(), deviceID: "test")
        await store.enterFixture(service: api)
        await store.browser?.loadLibraries()
        return store
      }
      var store = try await player()
      var requests: [Int] = []
      for pass in 0..<3 {
        if pass == 2 { store = try await player() }
        let before = await api.coverCalls
        for item in albums {
          await store.loadCover(item)
          XCTAssertEqual(store.cover(item), data)
        }
        requests.append(await api.coverCalls - before)
      }
      XCTAssertEqual(requests, directory == nil ? [80, 80, 80] : [80, 0, 0])
      await store.logout()
      store = try await player()
      await store.loadCover(albums[0])
      let afterSignOut = await api.coverCalls
      XCTAssertEqual(afterSignOut, requests.reduce(0, +) + 1)
    }
  }

  func testArtworkDiskCacheScopesTagsRootsAccountsAndRetiredWrites() async throws {
    let (storage, _, _) = try diskStoreContext()
    func access(_ account: String) async -> CatalogSnapshotAccess {
      let id = storageKey([account])
      return await CatalogSnapshotAccess(storage: storage, account: id, lease: storage.lease(account: id))
    }
    let a = await access("a")
    let b = await access("b")
    let key = ArtworkCache.Key(library: "music", image: "album", tag: "v1")
    let data = Data([1, 2, 3])
    try await storage.cacheArtwork(data, key: key, access: a)
    for missing in [
      ArtworkCache.Key(library: "music", image: "album", tag: "v2"),
      .init(library: "other", image: "album", tag: "v1"),
      .init(library: "music", image: "other", tag: "v1"),
      .init(library: "music", image: "album", tag: nil),
    ] {
      let result = try await storage.cachedArtwork(missing, access: a)
      XCTAssertNil(result)
    }
    let other = try await storage.cachedArtwork(key, access: b)
    XCTAssertNil(other)
    let fresh = await access("a")
    try await storage.cacheArtwork(Data([9]), key: key, access: a)
    let stale = try await storage.cachedArtwork(key, access: a)
    XCTAssertNil(stale)
    let valid = try await storage.cachedArtwork(key, access: fresh)
    XCTAssertEqual(valid, data)
    try await storage.retainCatalogLibraries(["other"], access: fresh)
    let revoked = try await storage.cachedArtwork(key, access: fresh)
    XCTAssertNil(revoked)
  }

  func testArtworkDiskLimitsSurviveReopeningAndPreserveRecentlyReadCovers() throws {
    let directory = temporaryFixtureURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let files = (0..<4).map { directory.appendingPathComponent("\($0).cover") }
    var cache = MediaCacheFolder(at: directory, kind: .covers, limits: (6, 2))
    for file in files.prefix(2) { try cache.store(Data([1, 2]), at: file) }
    cache = MediaCacheFolder(at: directory, kind: .covers, limits: (6, 2))
    cache.touch(files[0])
    try cache.store(Data([3, 4]), at: files[2])
    XCTAssertTrue(FileManager.default.fileExists(atPath: files[0].path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: files[1].path))
    try cache.store(Data(repeating: 1, count: 5), at: files[3])
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["3.cover"])
  }

  func testCatalogCoverRedrawsOnlyForItsOwnBytesAndSignOut() async throws {
    let api = HeldCatalog()
    await api.respondWithArtwork(Data([1]))
    let (store, _) = memoryPlayer()
    await store.enterFixture(service: api)
    await store.browser?.start()
    let changes = Mutex(0)
    let target = CatalogFixtures.album(0)
    func watch() {
      _ = withObservationTracking { store.cover(target) } onChange: {
        changes.withLock { $0 += 1 }
      }
    }
    watch()
    await store.loadCover(target)
    XCTAssertEqual(changes.withLock { $0 }, 1)
    XCTAssertEqual(store.cover(target), Data([1]))
    watch()
    for index in 1...40 { await store.loadCover(CatalogFixtures.album(index)) }
    let calls = await api.coverCalls
    XCTAssertEqual(calls, 33)
    XCTAssertEqual(changes.withLock { $0 }, 1, "Unrelated artwork must leave a visible cover alone")
    await store.logout()
    XCTAssertEqual(changes.withLock { $0 }, 2)
    XCTAssertNil(store.cover(target))
  }
  func testAlbumPlayRequiresAcceptedInitialRootBeforeAnyDetailRequest() async throws {
    let api = HeldCatalog()
    await api.respondWithArtwork(nil)
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api)
    let browser = try XCTUnwrap(store.browser)
    XCTAssertNil(browser.authorizedLibrary)
    let unaccepted = store.playbackOrigin(library: browser.authorizedLibrary)
    store.playAlbum(.fixtureAlbum, origin: unaccepted)
    await browser.start()
    XCTAssertEqual(browser.authorizedLibrary, "fixture-music")
    try await Task.sleep(for: .milliseconds(20))
    let oldCalls = await api.detailCalls
    XCTAssertEqual(oldCalls, 0, "A captured nil root cannot gain authority after suspension")
    XCTAssertFalse(store.playbackRequested)
    XCTAssertNil(driver.current)
    store.playAlbum(.fixtureAlbum, origin: store.playbackOrigin(library: browser.authorizedLibrary))
    try await wait { driver.current != nil }
    XCTAssertTrue(store.playbackRequested)
    XCTAssertEqual(store.current?.libraryID, "fixture-music")
    await store.logout()
  }
  func testScopedSearchCoversUseCapturedRootInsteadOfMainTabAndRetireExactly() async throws {
    try await withCoverStore { store, api, _ in
      let main = try XCTUnwrap(store.browser)
      let search = try XCTUnwrap(main.searchBrowser())
      search.selectLibrary("fixture-concerts")
      let a = try XCTUnwrap(store.playbackOrigin(library: main.authorizedLibrary))
      let b = try XCTUnwrap(store.playbackOrigin(library: search.authorizedLibrary))
      let album = CatalogFixtures.album(0)
      await api.respondWithArtwork(Data([2]))
      await store.loadCover(album, origin: b)
      XCTAssertEqual(store.cover(album, origin: b), Data([2]))
      XCTAssertNil(store.cover(album, origin: a), "Search B must never insert under main tab A")
      await api.respondWithArtwork(Data([1]))
      await store.loadCover(album, origin: a)
      XCTAssertEqual(store.cover(album, origin: a), Data([1]))
      XCTAssertEqual(store.cover(album, origin: b), Data([2]))
      XCTAssertEqual(main.libraryID, "fixture-music")
      await api.setLibraries(["fixture-music"])
      await main.loadLibraries()
      XCTAssertNil(store.cover(album, origin: b))
      let calls = await api.coverCalls
      await api.setLibraries(["fixture-music", "fixture-concerts"])
      await main.loadLibraries()
      await store.loadCover(album, origin: b)
      let afterRetiredEntry = await api.coverCalls
      XCTAssertEqual(afterRetiredEntry, calls)
      XCTAssertEqual(store.cover(album, origin: a), Data([1]))
      let fresh = try XCTUnwrap(store.playbackOrigin(library: "fixture-concerts"))
      XCTAssertNotEqual(b, fresh)
      search.retire()
      let cancelled = Task { await store.loadCover(album, origin: fresh) }
      cancelled.cancel()
      await cancelled.value
      let afterCancelledEntry = await api.coverCalls
      XCTAssertEqual(afterCancelledEntry, calls)
      await store.enterFixture(service: api)
      await store.browser?.start()
      await store.loadCover(album, origin: a)
      await store.loadCover(album, origin: fresh)
      let afterAccountEntry = await api.coverCalls
      XCTAssertEqual(afterAccountEntry, calls)
      XCTAssertNil(store.cover(album, origin: a))
      XCTAssertNil(store.cover(album, origin: fresh))
    }
  }
  func testLoadingAndEmptyCanonicalAlbumRetainDisplayOriginAndCachedCoverWithoutPlayableSelection()
    async throws
  {
    let (storage, vault, driver) = memoryStoreContext()
    let api = HeldCatalog()
    let store = PlayerStore(storage: storage, vault: vault, driver: driver, deviceID: "invented")
    var loading: Task<Void, Never>?
    do {
      await store.enterFixture(service: api)
      let browser = try XCTUnwrap(store.browser)
      await browser.start()
      let album = CatalogFixtures.album(0)
      let origin = try XCTUnwrap(store.playbackOrigin(library: browser.authorizedLibrary))
      let image = Data([1, 2, 3])
      await api.respondWithArtwork(image)
      await store.loadCover(album, origin: origin)
      await api.respondWithDetailTracks([])
      await api.holdDetails()
      let content = try XCTUnwrap(browser.detail(album))
      loading = Task { await content.load() }
      try await wait { await api.detailCalls == 1 }
      XCTAssertTrue(content.loading)
      XCTAssertTrue(content.tracks.isEmpty)
      XCTAssertNil(store.playbackSelection(content.tracks, library: content.authorizedLibrary))
      let loadingDisplay = try XCTUnwrap(store.playbackOrigin(library: content.authorizedLibrary))
      XCTAssertEqual(
        store.cover(album, origin: loadingDisplay), image,
        "Loading cover is independent of Play readiness")
      await api.releaseDetail(1)
      await loading?.value
      XCTAssertFalse(content.loading)
      XCTAssertNil(content.error)
      XCTAssertTrue(content.tracks.isEmpty)
      XCTAssertNil(store.playbackSelection(content.tracks, library: content.authorizedLibrary))
      let emptyDisplay = try XCTUnwrap(store.playbackOrigin(library: content.authorizedLibrary))
      XCTAssertEqual(emptyDisplay, origin)
      XCTAssertEqual(
        store.cover(album, origin: emptyDisplay), image,
        "A genuinely empty album keeps its accepted cover")
      XCTAssertEqual(driver.starts, 0)
      await store.logout()
      XCTAssertNil(content.authorizedLibrary)
      XCTAssertNil(store.cover(album, origin: emptyDisplay))
      await api.releaseAllDetails()
    } catch {
      loading?.cancel()
      await api.releaseAllDetails()
      await loading?.value
      await store.logout()
      throw error
    }
  }
  func testConcurrentTracksSharingArtworkMakeOneScopedRequest() async throws {
    let api = HeldCatalog()
    let (store, _) = memoryPlayer()
    await store.enterFixture(service: api)
    await store.browser?.start()
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    await api.holdArtwork()
    let first = Task { await store.loadCover(tracks[0]) }
    let second = Task { await store.loadCover(tracks[1]) }
    do {
      try await wait { await api.coverCalls > 0 }
      try await wait { store.coverRequestForCheck(tracks[0]).consumers == 2 }
      let calls = await api.coverCalls
      XCTAssertEqual(calls, 1, "One account/root/image/tag request serves both track consumers")
      await api.releaseArtwork(Data([1, 2, 3]))
      await first.value
      await second.value
      XCTAssertEqual(store.cover(tracks[0]), Data([1, 2, 3]))
      XCTAssertEqual(store.cover(tracks[1]), Data([1, 2, 3]))
      await store.logout()
    } catch {
      first.cancel()
      second.cancel()
      await api.releaseArtwork(nil)
      await first.value
      await second.value
      await store.logout()
      throw error
    }
  }
  private func withCoverStore(
    _ operation: (PlayerStore, HeldCatalog, DriverSpy) async throws -> Void
  ) async throws {
    let api = HeldCatalog()
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api)
    await store.browser?.start()
    do { try await operation(store, api, driver) } catch {
      await api.releaseArtwork(nil)
      await store.logout()
      throw error
    }
    await api.releaseArtwork(nil)
    await store.logout()
  }
  func testCoverConsumerCancellationKeepsOtherAndNowPlayingConsumersAlive() async throws {
    try await withCoverStore { store, api, driver in
      let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
      await api.holdArtwork()
      let first = Task { await store.loadCover(tracks[0]) }
      let second = Task { await store.loadCover(tracks[1]) }
      try await wait { await api.coverCalls == 1 }
      store.playItems([tracks[0]], library: "fixture-music")
      try await wait { driver.current != nil }
      try await wait { store.coverRequestForCheck(tracks[0]).consumers == 3 }
      first.cancel()
      await first.value
      let coverFact1 = await api.cancelledCovers.isEmpty
      XCTAssertTrue(coverFact1)
      let data = Data([3, 2, 1])
      await api.releaseArtwork(data)
      await second.value
      try await wait { driver.currentArtwork == data }
      let coverFact2 = await api.coverCalls
      XCTAssertEqual(coverFact2, 1)
      XCTAssertEqual(store.playbackArtwork, data)
    }
  }
  func testAllCoverConsumersCancelAndOldSameKeyCompletionCannotRemoveRetry() async throws {
    try await withCoverStore { store, api, _ in
      let item = CatalogFixtures.album(0)
      await api.holdArtwork()
      let first = Task { await store.loadCover(item) }
      try await wait { await api.coverCalls == 1 }
      let producer = try XCTUnwrap(store.coverRequestForCheck(item).producer)
      first.cancel()
      await first.value
      try await wait { await api.cancelledCovers.contains(1) }
      let retry = Task { await store.loadCover(item) }
      try await wait { await api.coverCalls == 2 }
      await api.releaseCover(1, data: Data([9]))
      await producer.value
      XCTAssertNil(store.cover(item))
      await api.releaseCover(2, data: Data([2]))
      await retry.value
      XCTAssertEqual(store.cover(item), Data([2]))
    }
  }
  func testNilFailedAndOversizedCoversDoNotPoisonRetry() async throws {
    try await withCoverStore { store, api, _ in
      let item = CatalogFixtures.album(0)
      await api.holdArtwork()
      for call in 1...4 {
        let load = Task { await store.loadCover(item) }
        try await wait { await api.coverCalls == call }
        if call == 1 {
          await api.releaseCover(call)
        } else if call == 2 {
          await api.releaseCover(call, error: .unavailable)
        } else if call == 3 {
          await api.releaseCover(call, data: Data(repeating: 1, count: 3_000_001))
        } else {
          await api.releaseCover(call, data: Data([4]))
        }
        await load.value
        XCTAssertEqual(store.cover(item), call == 4 ? Data([4]) : nil)
      }
    }
  }
  func testCoverEpochAndRootRetirementFenceLateSameKeyRequests() async throws {
    for retireAccount in [false, true] {
      try await withCoverStore { store, api, _ in
        let item = CatalogFixtures.album(0)
        let browser = try XCTUnwrap(store.browser)
        let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        await api.holdArtwork()
        let old = Task { await store.loadCover(item, origin: origin) }
        try await wait { await api.coverCalls == 1 }
        let producer = try XCTUnwrap(store.coverRequestForCheck(item, library: origin.library).producer)
        if retireAccount {
          await store.enterFixture(service: api)
          await store.browser?.start()
        } else {
          browser.selectLibrary("fixture-concerts")
          let coverFact3 = await api.cancelledCovers.isEmpty
          XCTAssertTrue(coverFact3)
          await api.setLibraries(["fixture-concerts"])
          await browser.loadLibraries()
        }
        await old.value
        try await wait { await api.cancelledCovers.contains(1) }
        if !retireAccount {
          await api.setLibraries(["fixture-music", "fixture-concerts"])
          await browser.loadLibraries()
          browser.selectLibrary("fixture-music")
        }
        let newOrigin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        let replacement = Task { await store.loadCover(item, origin: newOrigin) }
        try await wait { await api.coverCalls == 2 }
        await api.releaseCover(1, data: Data([9]))
        await producer.value
        XCTAssertNil(store.cover(item, origin: newOrigin))
        await api.releaseCover(2, data: Data([2]))
        await replacement.value
        XCTAssertEqual(store.cover(item, origin: newOrigin), Data([2]))
        if retireAccount {
          await store.loadCover(item, origin: origin)
          let coverFact5 = await api.coverCalls
          XCTAssertEqual(coverFact5, 2, "Retired caller cannot inspect/request a successor cover")
        }
      }
    }
  }
  func testCoverRootKeysAndPlaybackAdoptionAreIndependentOfVisibleLibrary() async throws {
    try await withCoverStore { store, api, driver in
      let item = CatalogFixtures.album(0)
      let track = CatalogFixtures.tracks(item)[0]
      let firstOrigin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
      let secondOrigin = try XCTUnwrap(store.playbackOrigin(library: "fixture-concerts"))
      await api.holdArtwork()
      let first = Task { await store.loadCover(item, origin: firstOrigin) }
      try await wait { await api.coverCalls == 1 }
      let second = Task { await store.loadCover(item, origin: secondOrigin) }
      try await wait { await api.coverCalls == 2 }
      store.playItems([track], origin: firstOrigin)
      try await wait { driver.current != nil }
      store.browser?.selectLibrary("fixture-concerts")
      await api.releaseCover(1, data: Data([1]))
      await api.releaseCover(2, data: Data([2]))
      await first.value
      await second.value
      try await wait { driver.currentArtwork == Data([1]) }
      XCTAssertEqual(store.cover(item, origin: firstOrigin), Data([1]))
      XCTAssertEqual(store.cover(item, origin: secondOrigin), Data([2]))
      XCTAssertEqual(store.playbackArtwork, Data([1]))
      let coverFact6 = await api.coverCalls
      XCTAssertEqual(coverFact6, 2)
    }
  }
  func testDeferredCoverConsumerRejectsRetiredAccountOrReauthorizedRootBeforeRequestEntry()
    async throws
  {
    for retireAccount in [false, true] {
      try await withCoverStore { store, api, _ in
        let item = CatalogFixtures.album(0)
        let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        let deferred = store.deferredCoverRequestForCheck(item, origin: origin)
        if retireAccount {
          await store.enterFixture(service: api)
          await store.browser?.start()
        } else {
          await api.setLibraries(["fixture-concerts"])
          await store.browser?.loadLibraries()
          await api.setLibraries(["fixture-concerts", "fixture-music"])
          await store.browser?.loadLibraries()
          store.browser?.selectLibrary("fixture-music")
        }
        let currentOrigin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        await api.respondWithArtwork(Data([2]))
        await deferred()
        let beforeCurrent = await api.coverCalls
        XCTAssertEqual(
          beforeCurrent, 0,
          "Retired scheduled entry must not inspect/join/request new-owner artwork")
        XCTAssertNil(store.cover(item, origin: currentOrigin))
        await store.loadCover(item, origin: currentOrigin)
        await deferred()
        let afterCurrent = await api.coverCalls
        XCTAssertEqual(afterCurrent, 1)
        XCTAssertEqual(store.cover(item, origin: currentOrigin), Data([2]))
      }
    }
  }
  func testSameImageWithDifferentAcceptedTagsNeverJoinsOrOverwrites() async throws {
    try await withCoverStore { store, api, _ in
      let first = CatalogFixtures.album(0)
      let second = MusicItem(
        id: first.id, title: first.title, artist: first.artist, album: first.album,
        duration: first.duration, number: first.number, kind: first.kind,
        imageID: first.imageID, imageTag: "updated-invented-tag")
      await api.holdArtwork()
      let old = Task { await store.loadCover(first) }
      try await wait { await api.coverCalls == 1 }
      let new = Task { await store.loadCover(second) }
      try await wait { await api.coverCalls == 2 }
      await api.releaseCover(2, data: Data([2]))
      await api.releaseCover(1, data: Data([1]))
      await old.value
      await new.value
      XCTAssertEqual(store.cover(first), Data([1]))
      XCTAssertEqual(store.cover(second), Data([2]))
    }
  }
  func testAllCoverWritersIncrementallyRespectCountAndByteBoundsKeepingCurrentArt() async throws {
    try await withCoverStore { store, api, driver in
      let items = Array(
        (0..<CatalogFixtures.albumCount).map(CatalogFixtures.album)
          .filter { $0.imageID != nil }.prefix(70))
      let data = Data([7])
      await api.respondWithArtwork(data)
      await store.loadCover(items[0])
      store.playItems([CatalogFixtures.tracks(items[0])[0]], library: "fixture-music")
      try await wait { driver.current != nil }
      for item in items[1..<65] { await store.loadCover(item) }
      XCTAssertNotNil(store.cover(items[0]))
      XCTAssertNil(store.cover(items[1]))
      XCTAssertNotNil(store.cover(items[64]))
      XCTAssertEqual(items.filter { store.cover($0) != nil }.count, 64)
      await store.loadCover(items[65])
      XCTAssertEqual(store.cover(items[65]), data)
      XCTAssertNil(store.cover(items[2]))
      XCTAssertEqual(items.filter { store.cover($0) != nil }.count, 64)
      store.playItems([CatalogFixtures.tracks(items[66])[0]], library: "fixture-music")
      try await wait {
        driver.currentArtwork == data && store.current?.track.albumID == items[66].id
      }
      XCTAssertNotNil(store.cover(items[66]))
      XCTAssertEqual(items.filter { store.cover($0) != nil }.count, 64)
      XCTAssertNotNil(store.cover(items[64]))
      await store.enterFixture(service: api)
      await store.browser?.start()
      let large = Data(repeating: 5, count: 2_000_000)
      await api.respondWithArtwork(large)
      await store.loadCover(items[0])
      store.playItems([CatalogFixtures.tracks(items[0])[0]], library: "fixture-music")
      try await wait { driver.current != nil }
      for item in items[1..<7] { await store.loadCover(item) }
      XCTAssertEqual(items.filter { store.cover($0) != nil }.count, 6)
      XCTAssertEqual(store.playbackArtwork, large)
      XCTAssertNil(store.cover(items[1]))
      XCTAssertEqual(store.cover(items[6]), large)
      let calls = await api.coverCalls
      await store.loadCover(items[6])
      let coverFact7 = await api.coverCalls
      XCTAssertEqual(coverFact7, calls)
      XCTAssertEqual(items.filter { store.cover($0) != nil }.count, 6)
    }
  }
  private func pendingPlaybackArtwork(_ store: PlayerStore) throws -> @MainActor () async -> Void {
    let entry = try XCTUnwrap(store.current)
    let producer = try XCTUnwrap(store.coverRequestForCheck(entry.track, library: entry.libraryID).producer)
    let publication = try XCTUnwrap(store.playbackArtworkTaskForCheck)
    return {
      await producer.value
      await publication.value
    }
  }
  func testArtworkRejectsOldRequestAndDuplicateTrackOccurrence() async throws {
    let api = ArtworkCatalog()
    addTeardownBlock { await api.retire() }
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api)
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { await api.artworkCalls == 1 }
    let retired = try pendingPlaybackArtwork(store)
    let original = try XCTUnwrap(store.current)
    let starts = driver.starts
    store.enqueue(original.track, next: true)
    XCTAssertEqual(driver.current, original.id)
    XCTAssertEqual(driver.starts, starts, "Queue insertion keeps the current native occurrence")
    let callsAfterInsert = await api.artworkCalls
    XCTAssertEqual(callsAfterInsert, 1, "Insertion does not replace current artwork ownership")
    let duplicate = store.queue.entries[1]
    XCTAssertEqual(duplicate.track.id, original.track.id)
    XCTAssertNotEqual(duplicate.id, original.id)
    store.select(duplicate.id)
    try await wait { await api.artworkCalls == 2 }
    let old = Data("old-request".utf8)
    let current = Data("current-occurrence".utf8)
    await api.release(1, data: old)
    await api.release(2, data: current)
    await retired()
    try await wait { driver.currentArtwork == current }
    XCTAssertFalse(driver.receivedArtworkData.contains(old))
    XCTAssertEqual(driver.artworkPublications.last?.0, duplicate.id)
    await store.logout()
    XCTAssertNil(driver.currentArtwork)
  }
  func testArtworkRetiresAcrossSameAccountReentryAndMissingOrOversizedImages() async throws {
    let api = ArtworkCatalog()
    addTeardownBlock { await api.retire() }
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api)
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { await api.artworkCalls == 1 }
    let retired = try pendingPlaybackArtwork(store)
    await store.logout()
    await store.enterFixture(service: api)
    store.playSelection(try await acceptedAlbumSelection(store))
    try await wait { await api.artworkCalls == 2 }
    let missing = try pendingPlaybackArtwork(store)
    let old = Data("previous-login".utf8)
    await api.release(1, data: old)
    await api.release(2, data: nil)
    await retired()
    await missing()
    XCTAssertFalse(driver.receivedArtworkData.contains(old))
    XCTAssertNil(driver.currentArtwork)
    XCTAssertEqual(store.phase, .playing)
    store.next()
    try await wait { await api.artworkCalls == 3 }
    let oversized = try pendingPlaybackArtwork(store)
    await api.release(3, data: Data(repeating: 0, count: 3_000_001))
    await oversized()
    XCTAssertTrue(driver.receivedArtworkData.isEmpty)
    await store.logout()
    XCTAssertNil(driver.currentArtwork)
  }
  func testAcceptedAlbumArtworkIsInheritedAndReusedWithoutBlockingPlayback() async throws {
    let image = Data("invented-accepted-album-art".utf8)
    let api = ArtworkCatalog(albumArt: image)
    addTeardownBlock { await api.retire() }
    let album = MusicItem(
      id: "album", title: "Invented", artist: "Invented", album: "Invented", duration: 72,
      number: 0, kind: "MusicAlbum", imageID: "album-art", imageTag: "v1")
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: api)
    store.playSelection(try await acceptedAlbumSelection(store, album: album))
    try await wait { driver.currentArtwork == image }
    XCTAssertEqual(store.current?.track.imageID, "album-art")
    XCTAssertEqual(store.current?.track.imageTag, "v1")
    let calls = await api.artworkCalls
    XCTAssertEqual(calls, 0)
    XCTAssertEqual(store.phase, .playing)
    await store.logout()
    XCTAssertNil(driver.currentArtwork)
  }
}

extension StoreTests {
  func testArtworkToneSharesCoverBudgetAndRejectsLateRetiredExtraction() async throws {
    let (storage, vault, driver) = memoryStoreContext()
    let api = HeldCatalog(FixtureCatalog(source: URL(string: "https://invented.invalid/tone")!))
    await api.respondWithArtwork(Data([1, 2, 3]))
    let gate = ArtworkToneGate()
    addTeardownBlock { await gate.release() }
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "test",
      artworkTone: { await gate.tone($0) })
    await store.enterFixture(service: api)
    await store.browser?.start()
    let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
    let albums = (0..<66).map { index in
      MusicItem(
        id: "tone-\(index)", title: "Invented", artist: "Invented", album: "Invented",
        duration: 18, number: 0, kind: "MusicAlbum", imageID: "tone-\(index)", imageTag: "one")
    }
    for item in albums.prefix(65) { await store.loadCover(item, origin: origin) }
    XCTAssertNil(store.cover(albums[0], origin: origin))
    XCTAssertNil(store.coverTone(albums[0], origin: origin))
    XCTAssertNotNil(store.coverTone(albums[64], origin: origin))
    await store.loadCover(albums[64], origin: origin)
    let calls = await gate.calls
    XCTAssertEqual(calls, 65, "Accepted art identity is extracted once, not once per view or clock")
    await gate.hold()
    let late = Task { await store.loadCover(albums[65], origin: origin) }
    try await wait { await gate.waiting }
    let producer = try XCTUnwrap(store.coverRequestForCheck(albums[65], library: origin.library).producer)
    await store.logout()
    await gate.release()
    await late.value
    await producer.value
    XCTAssertFalse(store.coverRequestForCheck(albums[65], library: origin.library).cached)
  }
}

private func isCoverRefresh(_ fields: [String: String]) -> Bool {
  fields["IncludeItemTypes"] == "MusicAlbum" && fields["EnableImageTypes"] == "Primary"
    && fields["Fields"] == nil && fields["EnableUserData"] == "false"
}

extension StoreTests {
  private func albumCoverPlayer(_ http: ScriptedHTTP, directory: URL? = nil) async throws -> PlayerStore {
    let api = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.invalid"), userID: "test", username: "Demo"),
      token: "fixture-token", deviceID: "fixture", transport: http)
    let storage = try directory.map { try LibraryStorage(directory: $0) } ?? LibraryStorage()
    let store = PlayerStore(storage: storage, vault: MemoryVault(), driver: DriverSpy(), deviceID: "fixture")
    await store.enterFixture(service: api)
    await store.browser?.start()
    return store
  }

  func testRefreshAlbumCoversPagesWholeLibraryAndOnlyDownloadsChangedOrMissingArt() async throws {
    let roots = try JSONSerialization.data(withJSONObject: musicViews("Music"))
    let image = Data([4, 2])
    let count = CatalogQuery.windowSize * 2 + 13
    let http = ScriptedHTTP { request in
      if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: roots, status: 200) }
      let params = query(request)
      if request.url?.lastPathComponent == "Primary" {
        return HTTPReply(data: params["tag"] == "fresh" ? image : Data([1]), status: 200)
      }
      guard isCoverRefresh(params), let start = Int(params["StartIndex"] ?? ""),
        let limit = Int(params["Limit"] ?? ""), start < count
      else { return HTTPReply(data: Data(#"{"Items":[]}"#.utf8), status: 200) }
      let items = (start..<min(count, start + limit)).map { index -> [String: Any] in
        var item: [String: Any] = ["Id": "album-\(index)", "Type": "MusicAlbum"]
        if index == 1 { item["ImageTags"] = ["Primary": "same"] }
        if index == 0 || index > 44 { item["ImageTags"] = ["Primary": "fresh"] }
        return item
      }
      let data = try! JSONSerialization.data(withJSONObject: [
        "Items": items, "StartIndex": start, "TotalRecordCount": count
      ])
      return HTTPReply(data: data, status: 200)
    }
    func album(_ index: Int, tag: String? = nil) -> MusicItem {
      let id = "album-\(index)"
      return MusicItem(id: id, title: "Album", artist: "", album: "", duration: 0, number: 0,
        kind: "MusicAlbum", imageID: tag == nil ? nil : id, imageTag: tag)
    }
    let directory = temporaryFixtureURL()
    let store = try await albumCoverPlayer(http, directory: directory)
    let browser = try XCTUnwrap(store.browser)
    let origin = try XCTUnwrap(store.playbackOrigin(library: "music"))
    let unseen = try await store.refreshAlbumCovers(scope: browser.scope)
    XCTAssertEqual(unseen.checked, count)
    XCTAssertEqual(unseen.updated, 0)
    let beforeBrowsing = await http.requests
    XCTAssertFalse(beforeBrowsing.contains { $0.url?.lastPathComponent == "Primary" })
    let first = album(0)
    let unchanged = album(1, tag: "same")
    let last = album(count - 1, tag: "old")
    _ = await store.displayCover(first, origin: origin)
    _ = await store.displayCover(unchanged, origin: origin)
    for index in 2...44 { _ = await store.displayCover(album(index), origin: origin) }
    _ = await store.displayCover(last, origin: origin)
    let initial = await http.requests.count
    let progress = Mutex<[Int]>([])
    let result = try await store.refreshAlbumCovers(scope: browser.scope) { report in
      progress.withLock { $0.append(report.checked) }
    }
    XCTAssertEqual(result.checked, count)
    XCTAssertEqual(result.total, count)
    XCTAssertEqual(result.updated, 2)
    XCTAssertEqual(result.failed, 0)
    XCTAssertFalse(result.incomplete)
    XCTAssertTrue(progress.withLock { $0.contains(CatalogQuery.windowSize) && $0.last == count })
    XCTAssertEqual(store.cover(first), image)
    XCTAssertEqual(store.cover(last), image)
    XCTAssertEqual(store.cover(unchanged), Data([1]))
    let cold = await http.requests.dropFirst(initial)
    let lookups = cold.filter { isCoverRefresh(query($0)) }.map(query)
    XCTAssertEqual(lookups.compactMap { $0["StartIndex"].flatMap(Int.init) },
      [0, CatalogQuery.windowSize, 2 * CatalogQuery.windowSize])
    XCTAssertEqual(lookups.compactMap { $0["EnableTotalRecordCount"] }, ["true", "false", "false"])
    for lookup in lookups {
      XCTAssertEqual(lookup["ParentId"], "music")
      XCTAssertEqual(lookup["UserId"], "test")
      XCTAssertEqual(lookup["IncludeItemTypes"], "MusicAlbum")
      XCTAssertEqual(lookup["Recursive"], "true")
      XCTAssertEqual(lookup["EnableUserData"], "false")
      XCTAssertEqual(lookup["Limit"], String(CatalogQuery.windowSize))
      XCTAssertNil(lookup["Fields"])
      XCTAssertNil(lookup["Ids"])
    }
    XCTAssertTrue(cold.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
    let downloaded = cold.filter { $0.url?.lastPathComponent == "Primary" }
    XCTAssertEqual(downloaded.compactMap { $0.url?.path }, [first, last].map { "/Items/\($0.id)/Images/Primary" })
    XCTAssertEqual(downloaded.compactMap { query($0)["tag"] }, ["fresh", "fresh"])
    let warm = try await store.refreshAlbumCovers(scope: browser.scope)
    XCTAssertEqual(warm.updated, 0)
    XCTAssertEqual(warm.checked, count)
    let relaunched = try await albumCoverPlayer(http, directory: directory)
    await relaunched.loadCover(album(0, tag: "fresh"))
    XCTAssertEqual(relaunched.cover(album(0, tag: "fresh")), image)
    let final = await http.requests
    XCTAssertEqual(final.filter { $0.url?.lastPathComponent == "Primary" }.count, 4)
    XCTAssertEqual(final.filter { isCoverRefresh(query($0)) }.count, 9)
    let listings = final.map(query).filter { $0["EnableImageTypes"] == "Primary" && !isCoverRefresh($0) }
    XCTAssertFalse(listings.isEmpty)
    XCTAssertTrue(listings.allSatisfy { $0["Fields"]?.contains("Artists") == true })
  }

  func testRefreshAlbumCoversRepairsFailedImageWithSameTagAndSkipsItOnRepeat() async throws {
    try await withCoverStore { store, api, _ in
      let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
      let scope = try XCTUnwrap(store.browser?.scope)
      let album = CatalogFixtures.album(72)
      await api.respondWithArtwork(nil)
      var display = await store.displayCover(album, origin: origin)
      XCTAssertNotNil(display)
      XCTAssertNil(display?.data)
      XCTAssertNil(store.cover(album))
      await api.respondWithArtwork(Data([8]))
      let repaired = try await store.refreshAlbumCovers(scope: scope)
      XCTAssertEqual(repaired.checked, CatalogFixtures.albumCount)
      XCTAssertEqual(repaired.updated, 1)
      XCTAssertEqual(display?.data, Data([8]))
      XCTAssertEqual(store.cover(album), Data([8]))
      let repeated = try await store.refreshAlbumCovers(scope: scope)
      XCTAssertEqual(repeated.updated, 0)
      let calls = await api.coverCalls
      XCTAssertEqual(calls, 2)

      await api.respondWithArtwork(Data([9]))
      let others = (0..<CatalogFixtures.albumCount).map(CatalogFixtures.album)
        .filter { $0.id != album.id && $0.imageID != nil }.prefix(65)
      for item in others { await store.loadCover(item, origin: origin) }
      await store.loadCover(album, origin: origin)
      let totalCalls = await api.coverCalls
      XCTAssertEqual(totalCalls, calls + others.count)
      XCTAssertEqual(store.cover(album), Data([8]))
      XCTAssertEqual(display?.data, Data([8]))
      display = nil
      XCTAssertNil(store.cover(album))
    }
  }

  func testRefreshAlbumCoversReportsOutageAndPartialScanWithoutDiscardingRepairs() async throws {
    let roots = try JSONSerialization.data(withJSONObject: musicViews("Music"))
    for failure in ["outage", "interrupted", "repeated", "nonadjacent", "truncated"] {
      let http = ScriptedHTTP { request in
        if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: roots, status: 200) }
        if request.url?.lastPathComponent == "Primary" { return HTTPReply(data: Data([7]), status: 200) }
        let params = query(request)
        let empty = HTTPReply(data: Data(#"{"Items":[]}"#.utf8), status: 200)
        guard isCoverRefresh(params) else { return empty }
        if failure == "outage" || (params["StartIndex"] == "1" && failure == "interrupted") {
          return HTTPReply(data: Data(), status: 503)
        }
        if params["StartIndex"] == "1", failure == "truncated" { return empty }
        let total = failure == "nonadjacent" ? 3 : 2
        let id = failure == "nonadjacent" && params["StartIndex"] == "1" ? "other" : "fixture-album"
        let payload = #"{"TotalRecordCount":\#(total),"Items":[{"Id":"\#(id)","Type":"MusicAlbum","ImageTags":{"Primary":"new"}}]}"#
        return HTTPReply(data: Data(payload.utf8), status: 200)
      }
      let store = try await albumCoverPlayer(http)
      let browser = try XCTUnwrap(store.browser)
      let origin = try XCTUnwrap(store.playbackOrigin(library: "music"))
      _ = await store.displayCover(.fixtureAlbum, origin: origin)
      do {
        let result = try await store.refreshAlbumCovers(scope: browser.scope)
        XCTAssertNotEqual(failure, "outage")
        XCTAssertTrue(result.incomplete)
        XCTAssertEqual(result.checked, failure == "nonadjacent" ? 2 : 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(store.cover(.fixtureAlbum), Data([7]))
      } catch {
        XCTAssertEqual(failure, "outage")
        XCTAssertFalse(error is CancellationError)
        XCTAssertNil(store.cover(.fixtureAlbum))
      }
      XCTAssertEqual(browser.authorizedLibrary, "music")
    }
  }

  func testRefreshAlbumCoversCancelsHeldPageWhenTheAccountIsReplaced() async throws {
    let roots = try JSONSerialization.data(withJSONObject: musicViews("Music"))
    let http = ScriptedHTTP { request in
      if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: roots, status: 200) }
      let params = query(request)
      guard isCoverRefresh(params) else {
        return HTTPReply(data: Data(#"{"Items":[]}"#.utf8), status: 200)
      }
      let id = params["StartIndex"] == "0" ? "first" : "fixture-album"
      let payload = #"{"TotalRecordCount":2,"Items":[{"Id":"\#(id)","Type":"MusicAlbum","ImageTags":{"Primary":"new"}}]}"#
      return HTTPReply(data: Data(payload.utf8), status: 200)
    }
    let store = try await albumCoverPlayer(http)
    let scope = try XCTUnwrap(store.browser?.scope)
    let origin = try XCTUnwrap(store.playbackOrigin(library: "music"))
    _ = await store.displayCover(.fixtureAlbum, origin: origin)
    await http.holdNext("Items", at: 1)
    let refresh = Task { try await store.refreshAlbumCovers(scope: scope) }
    try await wait { await http.waiting }
    do {
      _ = try await store.refreshAlbumCovers(scope: scope)
      XCTFail("A second check started while the first was active")
    } catch ClientError.unavailable {}
    await store.enterFixture(service: HeldCatalog())
    await store.browser?.start()
    await http.release()
    do {
      _ = try await refresh.value
      XCTFail("The retired page was accepted")
    } catch is CancellationError {}
    let paths = await http.paths
    XCTAssertFalse(paths.contains { $0.hasSuffix("/Images/Primary") })
    XCTAssertNil(store.cover(.fixtureAlbum))
    XCTAssertEqual(store.browser?.authorizedLibrary, "fixture-music")
  }

  func testRefreshAlbumCoversStopsOnExpiredSessionButContinuesPastMissingImages() async throws {
    let roots = try JSONSerialization.data(withJSONObject: musicViews("Music"))
    let ids = ["first", "second"]
    let metadata = try JSONSerialization.data(withJSONObject: [
      "Items": ids.map { ["Id": $0, "Type": "MusicAlbum", "ImageTags": ["Primary": "new"]] as [String: Any] }
    ])
    for status in [401, 403, 404, 503] {
      let http = ScriptedHTTP { request in
        if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: roots, status: 200) }
        if request.url?.lastPathComponent == "Primary" {
          let first = request.url?.path == "/Items/first/Images/Primary"
          return HTTPReply(data: Data([9]), status: first ? status : 200)
        }
        let data = isCoverRefresh(query(request)) ? metadata : Data(#"{"Items":[]}"#.utf8)
        return HTTPReply(data: data, status: 200)
      }
      let store = try await albumCoverPlayer(http)
      let browser = try XCTUnwrap(store.browser)
      let origin = try XCTUnwrap(store.playbackOrigin(library: "music"))
      for id in ids {
        let album = MusicItem(id: id, title: id, artist: "", album: "", duration: 0, number: 0,
          kind: "MusicAlbum", imageID: nil, imageTag: nil)
        _ = await store.displayCover(album, origin: origin)
      }
      do {
        let result = try await store.refreshAlbumCovers(scope: browser.scope)
        XCTAssertNotEqual(status, 401)
        XCTAssertEqual(result.checked, 2)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.updated, 1)
        XCTAssertEqual(browser.authorizedLibrary, "music")
      } catch ClientError.unauthorized {
        XCTAssertEqual(status, 401)
        XCTAssertTrue(browser.libraries.isEmpty)
        try await wait { store.active == nil && !store.busy }
      }
      let paths = await http.paths.filter { $0.hasSuffix("/Images/Primary") }
      XCTAssertEqual(paths, (status == 401 ? ["first"] : ids).map { "/Items/\($0)/Images/Primary" })
    }
  }

  func testRefreshAlbumCoversIgnoresExpiredSessionAfterSwitch() async throws {
    for replaceSession in [false, true] {
      try await withCoverStore { store, api, _ in
        let browser = try XCTUnwrap(store.browser)
        let scope = browser.scope
        let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        _ = await store.displayCover(.fixtureAlbum, origin: origin)
        await api.holdArtwork()
        let refresh = Task { try await store.refreshAlbumCovers(scope: scope) }
        try await wait { await api.coverCalls == 1 }
        if replaceSession {
          await store.enterFixture(service: api)
          await store.browser?.start()
        } else {
          browser.selectLibrary("fixture-concerts")
        }
        await api.releaseCover(1, error: .unauthorized)
        do {
          _ = try await refresh.value
          XCTFail("The refresh outlived its library scope")
        } catch is CancellationError {}
        XCTAssertEqual(store.browser?.authorizedLibrary, replaceSession ? "fixture-music" : "fixture-concerts")
        XCTAssertNotNil(store.active)
      }
    }
  }

  func testRefreshAlbumCoversPreservesTrackArtAndOldBytesUntilReplacementSucceeds() async throws {
    try await withCoverStore { store, api, driver in
      let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
      let other = try XCTUnwrap(store.playbackOrigin(library: "fixture-concerts"))
      let scope = try XCTUnwrap(store.browser?.scope)
      let album = MusicItem(id: "fixture-album", title: "Album", artist: "", album: "", duration: 0,
        number: 0, kind: "MusicAlbum", imageID: "fixture-album", imageTag: "old")
      let inherited = CatalogFixtures.tracks(album)[0]
      let custom = MusicItem(id: "custom", title: "Song", artist: "", album: "", duration: 18,
        number: 1, kind: "Audio", imageID: "custom", imageTag: "original", albumID: album.id)
      await api.respondWithArtwork(Data([1]))
      _ = await store.displayCover(album, origin: origin)
      _ = await store.displayCover(custom, origin: origin)
      _ = await store.displayCover(inherited, origin: origin)
      _ = await store.displayCover(album, origin: other)
      store.playItems([inherited], origin: origin)
      try await wait { driver.currentArtwork == Data([1]) }
      let occurrence = store.current?.id
      await api.respondWithArtwork(nil)
      let failed = try await store.refreshAlbumCovers(scope: scope)
      XCTAssertEqual(failed.checked, CatalogFixtures.albumCount)
      XCTAssertEqual(failed.failed, 1)
      XCTAssertEqual(store.cover(album), Data([1]))
      await api.respondWithArtwork(Data([2]))
      let result = try await store.refreshAlbumCovers(scope: scope)
      XCTAssertEqual(result.updated, 1)
      XCTAssertEqual(store.cover(album), Data([2]))
      XCTAssertEqual(store.cover(inherited), Data([2]))
      XCTAssertEqual(store.cover(custom), Data([1]))
      XCTAssertEqual(store.cover(album, origin: other), Data([1]))
      XCTAssertEqual(driver.currentArtwork, Data([2]))
      XCTAssertEqual(store.current?.id, occurrence)
      await store.enterFixture(service: api)
      await store.browser?.start()
      XCTAssertEqual(store.coverKey(album, library: origin.library).tag, "old")
      let next = try await store.refreshAlbumCovers(scope: XCTUnwrap(store.browser?.scope))
      XCTAssertEqual(next.checked, CatalogFixtures.albumCount)
    }
  }

  func testRefreshAlbumCoversSkipsOfflineDownloads() async throws {
    let (store, _) = memoryPlayer()
    let collection = DownloadCollection(
      id: .init(library: "music", kind: .playlist, item: "mix"), title: "Mix",
      tracks: CatalogFixtures.tracks(CatalogFixtures.album(0)), saved: Date(timeIntervalSince1970: 1))
    await store.enterFixture(service: OfflineCatalog([collection]))
    let origin = try XCTUnwrap(store.playbackOrigin(library: "music"))
    _ = await store.displayCover(.fixtureAlbum, origin: origin)
    do {
      _ = try await store.refreshAlbumCovers(scope: XCTUnwrap(store.browser?.scope))
      XCTFail("Offline playback must not request a refresh")
    } catch ClientError.unavailable {}
    XCTAssertTrue(store.isOffline)
    XCTAssertEqual(store.browser?.authorizedLibrary, "music")
  }

  func testRefreshAlbumCoversRejectsLateLibrarySwitchCancellationAndSignOut() async throws {
    for action in ["switch", "cancel", "logout"] {
      try await withCoverStore { store, api, _ in
        let browser = try XCTUnwrap(store.browser)
        let scope = browser.scope
        let origin = try XCTUnwrap(store.playbackOrigin(library: "fixture-music"))
        _ = await store.displayCover(.fixtureAlbum, origin: origin)
        await api.holdArtwork()
        let refresh = Task { try await store.refreshAlbumCovers(scope: scope) }
        try await wait { await api.coverCalls == 1 }
        switch action {
        case "switch": browser.selectLibrary("fixture-concerts")
        case "cancel": refresh.cancel()
        default: await store.logout()
        }
        try await wait { await api.cancelledCovers == [1] }
        await api.releaseArtwork(Data([9]))
        do {
          _ = try await refresh.value
          XCTFail("Late cover refresh survived \(action)")
        } catch is CancellationError {}
        XCTAssertNil(store.cover(.fixtureAlbum, origin: origin))
        XCTAssertNil(store.coverKey(.fixtureAlbum, library: origin.library).tag)
      }
    }
  }
}
