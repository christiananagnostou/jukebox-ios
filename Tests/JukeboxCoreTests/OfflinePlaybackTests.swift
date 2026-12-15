import XCTest

@testable import JukeboxCore

private actor DownloadServer: OriginalSongDownloading {
  private(set) var transfers: [String] = []
  private(set) var streams = 0
  private(set) var validations = 0
  private var identity: (any Error)?
  private var libraryError: (any Error)?
  private var stopAt: Int?
  private var unsupported: String?
  private var hold: CheckedContinuation<Void, Never>?
  var held: Bool { hold != nil }
  var block = false
  func blockTransfer() { block = true }
  func release() {
    hold?.resume()
    hold = nil
  }
  func interrupt(_ call: Int) { stopAt = call }
  func reject(_ id: String) { unsupported = id }
  func disconnect(_ reason: any Error) { identity = reason }
  func failLibraryLoad(_ reason: (any Error)?) { libraryError = reason }
  func verifyIdentity() throws { if let identity { throw identity } }
  func validate(ids: [String]) throws -> [MusicItem] {
    validations += 1
    return ids.compactMap { CatalogFixtures.song($0) }
  }
  func catalog(_ query: CatalogQuery) throws -> [MusicItem] {
    guard query.library == "fixture-music" else { throw ClientError.forbidden }
    return query.ids.reversed().compactMap { CatalogFixtures.song($0) }
  }
  func albumTracks(library: String, album: String) -> [MusicItem] { [] }
  func musicLibraries(refresh: Bool) throws -> [MusicLibrary] {
    if let libraryError { throw libraryError }
    return [MusicLibrary(id: "fixture-music", title: "Music")]
  }
  func artwork(item: MusicItem) -> Data? { nil }
  func media(
    library: String, trackID: String, quality: StreamQuality,
    isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) throws -> MediaSource {
    streams += 1
    return MediaSource(url: URL(string: "https://example.invalid/audio")!, quality: quality)
  }
  func downloadOriginal(_ track: MusicItem) async throws -> SongExport {
    transfers.append(track.id)
    if track.id == unsupported { throw DownloadError.unsupported }
    if transfers.count == stopAt { throw URLError(.networkConnectionLost) }
    if block {
      block = false
      await withCheckedContinuation { hold = $0 }
    }
    let sample = try XCTUnwrap(
      Bundle.module.url(forResource: "bridge", withExtension: "flac", subdirectory: "Fixtures"))
    return try await FixtureCatalog(source: sample).downloadOriginal(track)
  }
}

@MainActor final class OfflinePlaybackTests: XCTestCase, StoreTestSupport {
  private let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
  private let server = DownloadServer()
  private let library = "fixture-music"
  private var account: Connection {
    get throws {
      Connection(
        server: try ServerAddress("https://example.invalid"), userID: "a", username: "Demo")
    }
  }
  private func makeStore(_ storage: LibraryStorage, _ vault: MemoryVault, _ driver: DriverSpy)
    -> PlayerStore
  {
    let server = server
    return PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "offline",
      factory: { _, _ in server })
  }
  private func signedIn(_ storage: LibraryStorage, _ vault: MemoryVault, _ driver: DriverSpy)
    async throws -> PlayerStore
  {
    let listener = try account
    try await storage.saveConnections([listener])
    await vault.write("test-token", account: listener.id)
    let store = makeStore(storage, vault, driver)
    await store.bootstrap()
    try await store.browser?.prepareSavedQueueLibraries()
    return store
  }
  private func mix(_ songs: [MusicItem]? = nil) -> DownloadCollection {
    DownloadCollection(
      id: .init(library: library, kind: .playlist, item: "mix"), title: "Mix",
      tracks: songs ?? [tracks[0], tracks[1], tracks[0]], saved: Date())
  }
  private func settle(_ condition: () -> Bool) async throws {
    let limit = ContinuousClock.now + .seconds(8)
    while !condition() {
      guard ContinuousClock.now < limit else { throw Timeout.expired }
      try await Task.sleep(for: .milliseconds(5))
    }
  }
  private enum Timeout: Error { case expired }

  func testLocalCurrentLookaheadAndRelaunchKeepRepeatedOccurrenceAndPosition() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let playlist = mix()
    downloads.add(playlist)
    try await settle { downloads.activity[playlist.id] == .ready }
    let requests = await server.transfers
    XCTAssertEqual(requests, [tracks[0].id, tracks[1].id])
    XCTAssertEqual(downloads.songCount, 2)
    XCTAssertEqual(downloads.completed[playlist.id], 3)
    store.quality(.high)
    store.playDownload(playlist.id, startAt: 0)
    try await settle { driver.appended.count == 1 }
    XCTAssertEqual(driver.startedSources.first?.url.isFileURL, true)
    XCTAssertEqual(driver.startedSources.first?.quality, .original)
    XCTAssertEqual(store.streamQuality, .high)
    let ids = store.queue.entries.map(\.id)
    XCTAssertEqual(Set(ids).count, 3)
    driver.advance()
    try await settle { driver.appended.count == 2 }
    driver.advance()
    driver.sampledPausePosition = 1.25
    store.pause()
    try await store.saveNow()
    let streams = await server.streams
    XCTAssertEqual(streams, 0)

    await server.disconnect(URLError(.notConnectedToInternet))
    let relaunchedDriver = DriverSpy()
    let newStorage = try await LibraryStorage(directory: storage.directory)
    let fresh = makeStore(newStorage, vault, relaunchedDriver)
    await fresh.bootstrap()
    XCTAssertTrue(fresh.isOffline)
    XCTAssertEqual(fresh.queue.entries.map(\.id), ids)
    XCTAssertEqual(fresh.queue.entries.map(\.track.id), playlist.tracks.map(\.id))
    XCTAssertEqual(fresh.queue.index, 2)
    XCTAssertEqual(fresh.queue.position, 1.25)
    fresh.play()
    try await settle { relaunchedDriver.starts == 1 }
    XCTAssertEqual(relaunchedDriver.startedPositions, [1.25])
    XCTAssertEqual(
      relaunchedDriver.startedSources.first?.url.resolvingSymlinksInPath(),
      driver.startedSources.first?.url.resolvingSymlinksInPath())
    XCTAssertEqual(relaunchedDriver.startedSources.first?.preferPreciseTiming, true)
    relaunchedDriver.completeLocalOccurrence = fresh.current?.id
    fresh.seek(1.5)
    XCTAssertEqual(relaunchedDriver.lastSeek, 1.5)
    fresh.playDownload(playlist.id, startAt: 0)
    try await settle { relaunchedDriver.appended.count == 1 }
    fresh.next()
    XCTAssertEqual(fresh.queue.index, 1)
    let validations = await server.validations
    XCTAssertEqual(validations, 0)
    await fresh.logout()
    let cleared = try await newStorage.downloadInventory(account: account.id)
    XCTAssertTrue(cleared.collections.isEmpty)
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: try XCTUnwrap(driver.startedSources.first).url.path))
  }

  func testInterruptedPlaylistResumesOnlyMissingSongsAndRemovalKeepsSharedFiles() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    await server.interrupt(2)
    let playlist = mix()
    downloads.add(playlist)
    try await settle { downloads.failure != nil }
    XCTAssertEqual(downloads.completed[playlist.id], 2)
    store.playDownload(playlist.id, startAt: 2)
    XCTAssertEqual(store.queue.entries.map(\.track.id), [tracks[0].id, tracks[0].id])
    XCTAssertEqual(store.queue.index, 1)
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertEqual(inventory.audio.count, 1)
    XCTAssertEqual(inventory.collections.first?.tracks, playlist.tracks)
    downloads.resume(playlist.id)
    try await settle { downloads.activity[playlist.id] == .ready }
    let album = try XCTUnwrap(store.playbackSelection(tracks, library: library))
    store.download(album, kind: .album, id: "fixture-album", title: "Album")
    let song = try XCTUnwrap(store.playbackSelection([tracks[0]], library: library))
    store.download(song, kind: .song, id: tracks[0].id, title: tracks[0].title)
    try await settle { downloads.activity.values.filter { $0 == .ready }.count == 3 }
    let transfers = await server.transfers
    XCTAssertEqual(transfers, [tracks[0].id, tracks[1].id] + tracks.dropFirst().map(\.id))
    await downloads.remove(playlist.id)
    XCTAssertEqual(downloads.songCount, tracks.count)
    await downloads.remove(.init(library: library, kind: .album, item: "fixture-album"))
    XCTAssertEqual(downloads.songCount, 1)
    let left = try await storage.downloadInventory(account: account.id)
    XCTAssertEqual(left.audio.count, 1)
    XCTAssertEqual(left.collections.first?.tracks, [tracks[0]])
    await downloads.remove(.init(library: library, kind: .song, item: tracks[0].id))
    XCTAssertEqual(downloads.bytes, 0)
    let folder = try await storage.downloadsDirectory(account.id)
    let files = try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(folder).path)
    XCTAssertTrue(files.isEmpty)
  }

  func testSignOutRetiresHeldTransferAndDoesNotRecreateFiles() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    await server.blockTransfer()
    let downloads = try XCTUnwrap(store.downloads)
    downloads.add(mix())
    try await wait { await server.held }
    await store.logout()
    await server.release()
    XCTAssertFalse(downloads.canDownload)
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(inventory.collections.isEmpty)
    XCTAssertNil(store.downloads)
  }

  func testPauseResumeAndRevocationStopFurtherTransfers() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let playlist = mix()
    await server.blockTransfer()
    downloads.add(playlist)
    try await wait { await server.held }
    downloads.pause(playlist.id)
    XCTAssertEqual(downloads.activity[playlist.id], .paused)
    await server.release()
    downloads.resume(playlist.id)
    try await settle { downloads.activity[playlist.id] == .ready }
    let transfers = await server.transfers
    XCTAssertEqual(transfers, [tracks[0].id, tracks[0].id, tracks[1].id])
    downloads.retainLibraries([])
    try await settle { downloads.collections.isEmpty }
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(inventory.collections.isEmpty)
    XCTAssertNil(downloads.playable(playlist.id, startAt: 0))
  }

  func testAnUnplayableOriginalDoesNotBlockLaterSongsOrClaimCompletion() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    await server.reject(tracks[1].id)
    let playlist = mix(tracks)
    downloads.add(playlist)
    try await settle { downloads.failure != nil }
    XCTAssertEqual(downloads.completed[playlist.id], 3)
    XCTAssertNil(downloads.playable(playlist.id, startAt: 1))
    let local = try XCTUnwrap(downloads.playable(playlist.id, startAt: 2))
    XCTAssertEqual(local.songs, [tracks[0], tracks[2], tracks[3]])
    XCTAssertEqual(local.start, 1)
  }

  func testLargePlaylistWritesOneManifestAndDownloadsEachFileOnceAcrossRelaunch() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let playlist = mix((0..<7790).map { tracks[$0 % tracks.count] })
    downloads.add(playlist)
    try await settle { downloads.activity[playlist.id] == .ready }
    let transfers = await server.transfers
    XCTAssertEqual(transfers, tracks.map(\.id))
    let directory = try await storage.downloadsDirectory(account.id)
    let files = try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(directory).path)
    XCTAssertEqual(files.filter { $0.hasSuffix(".json") }.count, 1)
    XCTAssertEqual(files.filter { $0.hasSuffix(".flac") }.count, 4)
    await server.disconnect(URLError(.cannotConnectToHost))
    let offline = makeStore(storage, vault, DriverSpy())
    await offline.bootstrap()
    let local = try XCTUnwrap(offline.downloads?.playable(playlist.id, startAt: 7788))
    XCTAssertEqual(local.start, 7788)
    XCTAssertEqual(local.songs.map(\.id), playlist.tracks.map(\.id))
    offline.playDownload(playlist.id, shuffled: true)
    XCTAssertTrue(offline.shuffleEnabled)
    XCTAssertEqual(offline.queue.entries.count, 7790)
    offline.playDownload(playlist.id, startAt: 7788)
    XCTAssertFalse(offline.shuffleEnabled)
    XCTAssertEqual(offline.queue.index, 7788)
    XCTAssertEqual(offline.queue.playlistID, playlist.id.item)
    XCTAssertEqual(offline.queue.entries.map(\.track.id), playlist.tracks.map(\.id))
  }

  func testAbsentOrTruncatedFileFallsBackOnlineAndRetainedAccountCannotLeak() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let list = mix()
    downloads.add(list)
    try await settle { downloads.activity[list.id] == .ready }
    let account = try account
    let folder = try await storage.downloadInventory(account: account.id)
    let file = try XCTUnwrap(folder.audio[list.key(tracks[0])])
    try Data([0]).write(to: file.url)
    store.playDownload(list.id, startAt: 0)
    try await settle { driver.starts > 0 }
    XCTAssertEqual(driver.startedSources.first?.url.scheme, "https")
    XCTAssertEqual(downloads.activity[list.id], .paused)
    let other = Connection(server: account.server, userID: "another", username: account.username)
    let separate = try await storage.downloadInventory(account: other.id)
    XCTAssertTrue(separate.collections.isEmpty)
    await server.disconnect(ClientError.unauthorized)
    let fresh = makeStore(storage, vault, DriverSpy())
    await fresh.bootstrap()
    XCTAssertNil(fresh.active)
    XCTAssertNil(fresh.downloads)
    let cleared = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(cleared.collections.isEmpty)
  }

  func testOfflineDoesNotMaskIdentityOrTransportTrustErrors() {
    for error in [
      ClientError.unauthorized, .forbidden, .secureStorage, .secureConnectionFailed,
      .invalidResponse,
    ] {
      XCTAssertFalse(OfflineCatalog.allowsFallback(error))
    }
    XCTAssertFalse(OfflineCatalog.allowsFallback(URLError(.serverCertificateUntrusted)))
    XCTAssertFalse(OfflineCatalog.allowsFallback(CancellationError()))
    XCTAssertTrue(OfflineCatalog.allowsFallback(URLError(.timedOut)))
  }

  func testConnectionLossBetweenIdentityAndLibrariesStillRestoresOfflineAndReconnects() async throws
  {
    let (storage, vault, driver) = try diskStoreContext()
    let first = try await signedIn(storage, vault, driver)
    let group = mix()
    first.downloads?.add(group)
    try await settle { first.downloads?.activity[group.id] == .ready }
    first.playDownload(group.id, startAt: 2)
    try await settle { driver.starts == 1 }
    driver.sampledPausePosition = 2.5
    first.pause()
    try await first.saveNow()
    await server.failLibraryLoad(URLError(.networkConnectionLost))
    let second = makeStore(storage, vault, DriverSpy())
    await second.bootstrap()
    try await settle { second.isOffline && second.current != nil }
    XCTAssertFalse(try XCTUnwrap(second.downloads).canDownload)
    XCTAssertEqual(second.queue.index, 2)
    XCTAssertEqual(second.queue.position, 2.5)
    await server.failLibraryLoad(nil)
    await second.activate(try account)
    XCTAssertFalse(second.isOffline)
    XCTAssertTrue(try XCTUnwrap(second.downloads).canDownload)
    XCTAssertEqual(second.queue.index, 2)
    XCTAssertEqual(second.queue.position, 2.5)
    XCTAssertEqual(second.queue.entries.map(\.id), first.queue.entries.map(\.id))
  }

  func testUnreadableDownloadFolderDoesNotBlockOnlineAccount() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let path = try await storage.downloadsDirectory(account.id)
    try Data([0]).write(to: XCTUnwrap(path))
    let store = try await signedIn(storage, vault, driver)
    XCTAssertEqual(store.active, try account)
    XCTAssertFalse(store.isOffline)
    XCTAssertNil(store.downloads)
    XCTAssertNotNil(store.error)
  }

  func testOpeningOfflineWithoutPlayingPreservesUnavailableStreamingPosition() {
    let saved = QueueState(
      entries: tracks.map { QueueEntry($0, libraryID: library) }, index: 1, position: 9)
    let offline = OfflineQueue(saved) { $0.id != saved.current?.id }
    var current = offline.playable
    XCTAssertEqual(current.current?.id, saved.entries[2].id)
    XCTAssertEqual(offline.checkpoint(current), saved)
    current.position = 5
    XCTAssertEqual(offline.checkpoint(current).index, 2)
    XCTAssertEqual(offline.checkpoint(current).position, 5)
  }

  func testLargeQueueProjectionKeepsStreamingEntriesOnProgressOnlySave() {
    var saved = QueueState(
      entries: (0..<7790).map { QueueEntry(tracks[$0 % 2], libraryID: library) },
      index: 7120, position: 4.125)
    saved.playlistID = "mix"
    let offline = OfflineQueue(saved) { $0.track.id == self.tracks[0].id }
    var current = offline.playable
    XCTAssertEqual(current.entries.count, 3895)
    XCTAssertEqual(current.current?.id, saved.current?.id)
    XCTAssertEqual(current.position, 4.125)
    current.index += 1
    current.position = 1
    let checkpoint = offline.checkpoint(current)
    XCTAssertEqual(checkpoint.entries, saved.entries)
    XCTAssertEqual(checkpoint.index, 7122)
    XCTAssertEqual(checkpoint.position, 1)
    current.entries.removeLast()
    XCTAssertEqual(offline.checkpoint(current), current)
  }
}
