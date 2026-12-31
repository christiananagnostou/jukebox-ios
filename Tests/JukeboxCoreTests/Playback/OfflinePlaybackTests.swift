import XCTest

@testable import JukeboxCore

private actor DownloadServer: SongDownloadRequests {
  private(set) var transfers: [String] = []
  private(set) var streams = 0
  private(set) var validations = 0
  private var identity: (any Error)?
  private var libraryError: (any Error)?
  private var libraries = ["fixture-music"]
  private var stopAt: Int?
  private var unsupported: String?
  private var endpoint: URL?
  private(set) var batches: [Int] = []
  func host(_ endpoint: URL) { self.endpoint = endpoint }
  func originalSongRequest(_ track: MusicItem) throws -> URLRequest {
    URLRequest(url: try XCTUnwrap(endpoint).appendingPathComponent(track.id))
  }
  private var hold: CheckedContinuation<Void, Never>?
  var held: Bool { hold != nil }
  enum Request { case transfer, secondTransfer, validation, artwork }
  private var blocked: Request?
  func block(_ request: Request) { blocked = request }
  private func suspendIfBlocked(_ request: Request) async {
    guard blocked == request else { return }
    blocked = nil
    await withCheckedContinuation { hold = $0 }
  }
  func release() {
    blocked = nil
    hold?.resume()
    hold = nil
  }
  func interrupt(_ call: Int) { stopAt = call }
  func reject(_ id: String) { unsupported = id }
  func disconnect(_ reason: (any Error)?) { identity = reason }
  func failLibraryLoad(_ reason: (any Error)?) { libraryError = reason }
  func allowLibraries(_ ids: [String]) { libraries = ids }
  func verifyIdentity() throws { if let identity { throw identity } }
  func validate(ids: [String]) async throws -> [MusicItem] {
    validations += 1
    await suspendIfBlocked(.validation)
    return ids.compactMap { CatalogFixtures.song($0) }
  }
  func catalog(_ query: CatalogQuery) throws -> [MusicItem] {
    guard query.library == "fixture-music" else { throw ClientError.forbidden }
    batches.append(query.ids.count)
    return query.ids.reversed().compactMap { CatalogFixtures.song($0) }
  }
  func albumTracks(library: String, album: String) -> [MusicItem] { [] }
  func musicLibraries(refresh: Bool) throws -> [MusicLibrary] {
    if let libraryError { throw libraryError }
    return libraries.map { MusicLibrary(id: $0, title: "Music") }
  }
  private(set) var artworkRequests: [String?] = []
  private var image: Data?
  func useArtwork(_ data: Data) { image = data }
  func artwork(item: MusicItem) async -> Data? {
    artworkRequests.append(item.imageTag)
    await suspendIfBlocked(.artwork)
    return image
  }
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
    let sample = try XCTUnwrap(
      Bundle.module.url(forResource: "bridge", withExtension: "flac", subdirectory: "Fixtures"))
    let export = try await FixtureCatalog(source: sample).downloadOriginal(track)
    await suspendIfBlocked(.transfer)
    if transfers.count == 2 { await suspendIfBlocked(.secondTransfer) }
    return export
  }
}

private actor InterruptedDenialVault: TokenVault {
  let base: MemoryVault
  private var interrupted = false
  init(_ vault: MemoryVault) { base = vault }
  func read(account: String) async -> String? { await base.read(account: account) }
  func write(_ token: String, account: String) async throws {
    try begin()
    await base.write(token, account: account)
  }
  func erase(account: String) async throws {
    try begin()
    await base.erase(account: account)
  }
  private func begin() throws {
    guard !interrupted else { throw ClientError.secureStorage }
    interrupted = true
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
  private func makeStore(
    _ storage: LibraryStorage, _ vault: any TokenVault, _ driver: DriverSpy, http: ScriptedHTTP? = nil
  ) -> PlayerStore {
    let server = server
    addTeardownBlock { await server.release() }
    return PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "offline",
      factory: { account, token in
        guard let http else { return server }
        return try JellyfinClient(connection: account, token: token, deviceID: "offline", transport: http)
      })
  }
  private func signedIn(
    _ storage: LibraryStorage, _ vault: MemoryVault, _ driver: DriverSpy,
    transfers: MusicTransferSession? = nil
  ) async throws -> PlayerStore {
    let listener = try account
    try await storage.saveConnections([listener])
    await vault.write("test-token", account: listener.id)
    let store = makeStore(storage, vault, driver)
    store.musicTransfers = transfers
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

  private func downloadHost(pause: Bool = false) async throws -> BridgeWireServer {
    let bytes = try Data(
      contentsOf: XCTUnwrap(
        Bundle.module.url(forResource: "bridge", withExtension: "flac", subdirectory: "Fixtures")))
    let headers = Data(
      "HTTP/1.1 200 OK\r\nContent-Type: audio/flac\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        .utf8)
    let host = try BridgeWireServer(
      headers + bytes, pauseAt: pause ? headers.count : nil, pauseFor: 30)
    await server.host(try await host.start())
    return host
  }

  func testSystemTransfersUseBoundedBatchesAndKeepRepeatedPositions() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let host = try await downloadHost()
    defer { host.stop() }
    let manager = MusicTransferSession(root: await storage.directory, configuration: .ephemeral)
    defer { manager.invalidate() }
    let store = try await signedIn(storage, vault, driver, transfers: manager)
    let downloads = try XCTUnwrap(store.downloads)
    let songs = (0..<21).flatMap { CatalogFixtures.tracks(CatalogFixtures.album($0)) }
    let group = mix(songs + songs.reversed())
    downloads.add(group)
    try await settle { downloads.activity[group.id] == .ready || downloads.failure != nil }
    XCTAssertNil(downloads.failure)
    XCTAssertEqual(downloads.completed[group.id], 168)
    XCTAssertEqual(downloads.songCount, 84)
    let batches = await server.batches
    XCTAssertEqual(batches, [40, 40, 4])
    let foreground = await server.transfers
    XCTAssertTrue(foreground.isEmpty)
    let ready = try XCTUnwrap(downloads.playable(group.id, startAt: 165))
    XCTAssertEqual(ready.start, 165)
    XCTAssertEqual(ready.songs, group.tracks)
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertEqual(inventory.audio.count, 84)
  }

  private func versionedSong(_ index: Int, _ version: String?) -> MusicItem {
    let song = tracks[index]
    return MusicItem(
      id: song.id, title: song.title, artist: song.artist, album: song.album,
      duration: song.duration, number: song.number, kind: song.kind,
      imageID: "same-image", imageTag: version)
  }

  private func useCoverFixture() async throws -> Data {
    let bytes = try XCTUnwrap(Data(base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9WLjRZ8AAAAASUVORK5CYII="))
    await server.useArtwork(bytes)
    return bytes
  }

  func testCoverVersionsShareOnlyTheMatchingOfflineFiles() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let access = try XCTUnwrap(store.mediaStorage)
    let bytes = try await useCoverFixture()
    let songs = [versionedSong(0, nil), versionedSong(1, ""), versionedSong(2, "updated")]
    let group = mix(songs)
    downloads.add(group)
    try await settle { downloads.activity[group.id] == .ready && !downloads.coversPendingForCheck }
    for song in songs {
      let saved = try await storage.downloadCover(song, access: access)
      XCTAssertEqual(saved, bytes)
    }
    let single = DownloadCollection(
      id: .init(library: library, kind: .song, item: songs[2].id), title: "Shared",
      tracks: [songs[2]], saved: Date())
    downloads.add(single)
    try await settle { downloads.activity[single.id] == .ready && !downloads.coversPendingForCheck }
    let requests = await server.artworkRequests
    XCTAssertEqual(requests, [nil, "updated"])
    await downloads.remove(group.id)
    let removed = try await storage.downloadCover(songs[0], access: access)
    let retained = try await storage.downloadCover(songs[2], access: access)
    XCTAssertNil(removed)
    XCTAssertEqual(retained, bytes)
    await downloads.remove(single.id)
    let folder = try await storage.downloadsDirectory(account.id)
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(folder).path).isEmpty)
  }

  func testSharedAudioSavesDistinctCoversForQueuedAndAlreadyReadySongs() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let access = try XCTUnwrap(store.mediaStorage)
    let bytes = try await useCoverFixture()
    let group = mix([versionedSong(0, "playlist")])
    await server.block(.transfer)
    downloads.add(group)
    try await wait { await server.held }
    for version in ["queued", "ready"] {
      let song = versionedSong(0, version)
      let single = DownloadCollection(
        id: .init(library: library, kind: .song, item: song.id), title: "Shared", tracks: [song], saved: .now)
      downloads.add(single)
      if version == "queued" {
        try await settle { downloads.completed[single.id] == 0 }
        XCTAssertEqual(downloads.activity[single.id], .queued)
        await server.release()
      }
      try await settle { downloads.activity[single.id] == .ready && !downloads.coversPendingForCheck }
      let saved = try await storage.downloadCover(song, access: access)
      XCTAssertEqual(saved, bytes)
      await downloads.remove(single.id)
      let removed = try await storage.downloadCover(song, access: access)
      let retained = try await storage.downloadCover(group.tracks[0], access: access)
      XCTAssertNil(removed)
      XCTAssertEqual(retained, bytes)
    }
    let transfers = await server.transfers
    XCTAssertEqual(transfers, [tracks[0].id])
  }

  func testCompletedTrackSavesItsCoverBeforeTheNextTransferFinishes() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let bytes = try await useCoverFixture()
    let group = mix([versionedSong(0, "first"), versionedSong(1, "second")])
    await server.block(.secondTransfer)
    downloads.add(group)
    try await wait { await server.held }
    try await settle { !downloads.coversPendingForCheck }
    let worker = try XCTUnwrap(downloads.workerForCheck)
    downloads.pause(group.id)
    await server.release()
    await worker.value
    let saved = try await storage.downloadCover(group.tracks[0], access: XCTUnwrap(store.mediaStorage))
    XCTAssertEqual(saved, bytes)
    XCTAssertEqual(downloads.activity[group.id], .paused)
  }

  private func stageFirstSong(
    _ group: DownloadCollection, storage: LibraryStorage, vault: MemoryVault
  ) async throws -> (CatalogSnapshotAccess, URL) {
    let listener = try account
    let job = MusicDownloadJob(group.id)
    try await storage.saveConnections([listener])
    await vault.write("test-token", account: listener.id)
    let access = CatalogSnapshotAccess(
      storage: storage, account: listener.id, lease: await storage.lease(account: listener.id))
    try await storage.writeDownload(group, access: access)
    try await storage.enqueueDownload(job, access: access)
    let key = MusicTransferKey(account: listener.id, job: job, track: group.tracks[0])
    let root = await storage.directory
    let sample = try XCTUnwrap(
      Bundle.module.url(forResource: "bridge", withExtension: "flac", subdirectory: "Fixtures"))
    try FileManager.default.copyItem(
      at: sample, to: key.directory(root).appendingPathComponent(key.song + ".flac"))
    return (access, key.directory(root))
  }

  func testStagedAudioDoesNotCancelHeldArtworkOrWaitToFinishTheJob() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let host = try await downloadHost()
    defer { host.stop() }
    let root = await storage.directory
    let manager = MusicTransferSession(root: root, configuration: .ephemeral)
    defer { manager.invalidate() }
    let bytes = try await useCoverFixture()
    let song = versionedSong(0, "staged")
    let group = mix([song])
    let (_, directory) = try await stageFirstSong(group, storage: storage, vault: vault)
    let store = makeStore(storage, vault, driver)
    store.musicTransfers = manager
    await server.block(.artwork)
    await store.bootstrap()
    let downloads = try XCTUnwrap(store.downloads)
    try await wait { await server.held }
    try await settle {
      downloads.activity[group.id] == .ready && !FileManager.default.fileExists(atPath: directory.path)
    }
    XCTAssertTrue(host.receivedRanges.isEmpty)
    let next = DownloadCollection(
      id: .init(library: library, kind: .song, item: tracks[1].id), title: "Next",
      tracks: [tracks[1]], saved: Date())
    downloads.add(next)
    try await settle { downloads.activity[next.id] == .ready }
    await server.release()
    try await settle { !downloads.coversPendingForCheck }
    let currentAccess = try XCTUnwrap(store.mediaStorage)
    let saved = try await storage.downloadCover(song, access: currentAccess)
    XCTAssertEqual(saved, bytes)
  }

  func testLibraryLossDuringArtworkFetchCannotRecreateRemovedCover() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    _ = try await useCoverFixture()
    await server.block(.artwork)
    let group = mix([versionedSong(0, "original")])
    downloads.add(group)
    try await wait { await server.held }
    downloads.retainLibraries([])
    try await settle { downloads.collections.isEmpty && !downloads.revokingForCheck }
    await server.release()
    try await settle { !downloads.coversPendingForCheck }
    let folder = try await storage.downloadsDirectory(account.id)
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: XCTUnwrap(folder).path).isEmpty)
  }

  func testRelaunchCollectsFinishedFilesAndRestartsOnlyWorkThatWasRunning() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let host = try await downloadHost()
    defer { host.stop() }
    let manager = MusicTransferSession(root: await storage.directory, configuration: .ephemeral)
    defer { manager.invalidate() }
    let group = mix()
    let paused = DownloadCollection(
      id: .init(library: library, kind: .song, item: tracks[3].id), title: "Paused",
      tracks: [tracks[3]], saved: Date())
    let (access, directory) = try await stageFirstSong(group, storage: storage, vault: vault)
    try await storage.writeDownload(paused, access: access)
    let store = makeStore(storage, vault, driver)
    store.musicTransfers = manager
    await store.bootstrap()
    let downloads = try XCTUnwrap(store.downloads)
    try await settle { downloads.activity[group.id] == .ready }
    XCTAssertEqual(downloads.activity[paused.id], .paused)
    XCTAssertEqual(host.receivedRanges.count, 1)
    XCTAssertEqual(downloads.completed[group.id], 3)
    try await settle { !FileManager.default.fileExists(atPath: directory.path) }
  }

  func testPauseRetiresRunningSystemRequestsAndSignOutClearsStaging() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let host = try await downloadHost(pause: true)
    defer { host.stop() }
    let manager = MusicTransferSession(root: await storage.directory, configuration: .ephemeral)
    defer { manager.invalidate() }
    let listener = try account
    let store = try await signedIn(storage, vault, driver, transfers: manager)
    let downloads = try XCTUnwrap(store.downloads)
    let group = mix()
    downloads.add(group)
    try await settle { host.receivedRanges.count == 2 }
    let before = try await storage.downloadInventory(account: listener.id)
    let job = try XCTUnwrap(before.jobs.first)
    let folder = try await storage.downloadsDirectory(listener.id)
    let directory = try XCTUnwrap(folder)
    downloads.pause(group.id)
    try await settle { !FileManager.default.fileExists(atPath: job.directory(in: directory).path) }
    XCTAssertEqual(downloads.activity[group.id], .paused)
    downloads.resume(group.id)
    try await settle { host.receivedRanges.count == 4 }
    await store.logout()
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
  }

  func testBackgroundWakeFinishesOnceAfterBothEventsAndHandoff() async throws {
    let (storage, _, _) = try diskStoreContext()
    let manager = MusicTransferSession(root: await storage.directory, configuration: .ephemeral)
    defer { manager.invalidate() }
    var completions = 0
    manager.reconnect { completions += 1 }
    manager.urlSessionDidFinishEvents(forBackgroundURLSession: .shared)
    XCTAssertEqual(completions, 0)
    manager.checkpoint()
    manager.checkpoint()
    XCTAssertEqual(completions, 1)
    manager.reconnect { completions += 1 }
    manager.checkpoint()
    XCTAssertEqual(completions, 1)
    manager.urlSessionDidFinishEvents(forBackgroundURLSession: .shared)
    manager.urlSessionDidFinishEvents(forBackgroundURLSession: .shared)
    XCTAssertEqual(completions, 2)
  }

  func testSystemDownloadConfigurationAndOpaqueTransferIdentifier() throws {
    let config = MusicTransferSession.configuration()
    XCTAssertFalse(config.isDiscretionary)
    XCTAssertEqual(config.identifier, "dev.jukebox.ios.music.downloads")
    XCTAssertNil(config.httpCookieStorage)
    XCTAssertNil(config.urlCredentialStorage)
    XCTAssertNil(config.urlCache)
    XCTAssertEqual(config.httpMaximumConnectionsPerHost, 3)
    let job = MusicDownloadJob(mix().id)
    let key = MusicTransferKey(account: try account.id, job: job, track: tracks[0])
    XCTAssertEqual(MusicTransferKey(key.tag), key)
    XCTAssertFalse(key.tag.contains(tracks[0].id))
    XCTAssertNil(MusicTransferKey("../" + key.tag))
    XCTAssertNil(MusicTransferKey(key.tag + ".arbitrary"))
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
    let access = try XCTUnwrap(store.mediaStorage)
    let artwork = try await useCoverFixture()
    await server.interrupt(2)
    let playlist = mix()
    downloads.add(playlist)
    try await settle { downloads.failure != nil && !downloads.coversPendingForCheck }
    let saved = try await storage.downloadCover(tracks[0], access: access)
    XCTAssertEqual(saved, artwork)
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
    await server.block(.transfer)
    let downloads = try XCTUnwrap(store.downloads)
    downloads.add(mix())
    try await wait { await server.held }
    let worker = try XCTUnwrap(downloads.workerForCheck)
    let folder = try await storage.downloadsDirectory(account.id)
    let directory = try XCTUnwrap(folder)
    await store.logout()
    await server.release()
    await worker.value
    XCTAssertFalse(downloads.canDownload)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(inventory.collections.isEmpty)
    XCTAssertTrue(inventory.audio.isEmpty)
    XCTAssertNil(store.downloads)
  }

  func testPauseResumeAndRevocationStopFurtherTransfers() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let playlist = mix()
    await server.block(.transfer)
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
    try await settle { downloads.collections.isEmpty && !downloads.revokingForCheck }
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(inventory.collections.isEmpty)
    XCTAssertNil(downloads.playable(playlist.id, startAt: 0))
  }

  func testRevocationBeforeFirstWriteDoesNotBlockReadmission() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let group = mix()
    downloads.add(group)
    downloads.retainLibraries([])
    try await settle { !downloads.revokingForCheck }
    downloads.retainLibraries([library])
    downloads.add(group)
    XCTAssertEqual(downloads.activity[group.id], .queued)
    try await settle { downloads.activity[group.id] == .ready && !downloads.coversPendingForCheck }
    XCTAssertNil(downloads.failure)
  }

  private func installBook(in access: CatalogSnapshotAccess) async throws -> LibraryMedia {
    let book = LibraryMedia(id: "book", title: "Coast", kind: .book, format: "pdf", libraryID: "books")
    let staged = await access.storage.directory.appendingPathComponent("book.pdf")
    let sample = try XCTUnwrap(
      Bundle.module.url(forResource: "shores", withExtension: "pdf", subdirectory: "Fixtures"))
    try FileManager.default.copyItem(at: sample, to: staged)
    _ = try await access.storage.installBook(book, staged: staged, cover: nil, access: access)
    return book
  }

  func testUnreadableMusicExclusionsStillAllowRevocation() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let group = mix()
    let downloads = try XCTUnwrap(store.downloads)
    downloads.add(group)
    try await settle { downloads.activity[group.id] == .ready && !downloads.coversPendingForCheck }
    let account = try account.id
    let access = try XCTUnwrap(store.mediaStorage)
    let book = try await installBook(in: access)
    try await storage.saveRevocations([], for: .music, account: account)
    let marker = try await storage.readingDirectory(account).appendingPathComponent("revoked-music")
    let files = FileManager.default
    try files.setAttributes([.posixPermissions: 0o200], ofItemAtPath: marker.path)
    defer { try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path) }
    let folder = try await storage.checkedDownloadDirectory(access)
    let metadata = try XCTUnwrap(files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .first { $0.pathExtension == "json" })
    try files.setAttributes([.posixPermissions: 0o200], ofItemAtPath: metadata.path)
    let fresh = try LibraryStorage(directory: await storage.directory)
    let next = makeStore(fresh, vault, DriverSpy())
    await next.bootstrap()
    try await next.browser?.prepareSavedQueueLibraries()
    let blocked = try XCTUnwrap(next.downloads)
    XCTAssertNotNil(next.error)
    XCTAssertTrue(blocked.collections.isEmpty)
    XCTAssertTrue(next.bookDownloads?.contains(book) == true)
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: metadata.path)
    blocked.retainLibraries([])
    try await settle { !blocked.revokingForCheck }
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: marker.path)
    let inventory = try await fresh.downloadInventory(account: account)
    XCTAssertTrue(inventory.collections.isEmpty)
    blocked.retainLibraries([library])
    try await settle { !blocked.revokingForCheck }
    XCTAssertTrue(blocked.canDownload)
  }

  func testRevokedMusicStaysUnavailableUntilFailedCleanupCanRetryOnRelaunch() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let group = mix()
    downloads.add(group)
    try await settle { downloads.activity[group.id] == .ready && !downloads.coversPendingForCheck }
    let inventory = try await storage.downloadInventory(account: account.id)
    let audio = try XCTUnwrap(inventory.audio[group.key(tracks[0])])
    let files = FileManager.default
    try Data([0]).write(to: audio.url)
    try files.setAttributes([.immutable: true], ofItemAtPath: audio.url.path)
    defer { try? files.setAttributes([.immutable: false], ofItemAtPath: audio.url.path) }
    await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      downloads.retainLibraries([])
    }.value
    try await settle { !downloads.revokingForCheck }
    XCTAssertNotNil(downloads.failure)
    XCTAssertTrue(downloads.collections.isEmpty)
    XCTAssertEqual(downloads.songCount, 0)
    XCTAssertNil(downloads.playable(group.id, startAt: 0))
    let fresh = try LibraryStorage(directory: await storage.directory)
    let blocked = try await fresh.downloadInventory(account: account.id)
    XCTAssertTrue(blocked.isEmpty)
    XCTAssertTrue(blocked.audio.isEmpty)
    XCTAssertTrue(files.fileExists(atPath: audio.url.path))
    try files.setAttributes([.immutable: false], ofItemAtPath: audio.url.path)
    let retry = try await fresh.downloadInventory(account: account.id)
    XCTAssertTrue(retry.isEmpty)
    XCTAssertTrue(try files.contentsOfDirectory(atPath: audio.url.deletingLastPathComponent().path).isEmpty)
  }

  func testAnUnplayableOriginalDoesNotBlockLaterSongsOrClaimCompletion() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let store = try await signedIn(storage, vault, driver)
    let downloads = try XCTUnwrap(store.downloads)
    let bytes = try await useCoverFixture()
    await server.reject(tracks[1].id)
    let later = versionedSong(2, "shared")
    let playlist = mix([tracks[0], versionedSong(1, "shared"), later, tracks[3]])
    downloads.add(playlist)
    try await settle { downloads.failure != nil && !downloads.coversPendingForCheck }
    let saved = try await storage.downloadCover(later, access: XCTUnwrap(store.mediaStorage))
    XCTAssertEqual(saved, bytes)
    XCTAssertEqual(downloads.completed[playlist.id], 3)
    XCTAssertNil(downloads.playable(playlist.id, startAt: 1))
    let local = try XCTUnwrap(downloads.playable(playlist.id, startAt: 2))
    XCTAssertEqual(local.songs, [tracks[0], later, tracks[3]])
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

  func testEmptyDownloadsOpenOfflineAndReconnectWithoutLosingTheStreamingQueue() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let listener = try account
    try await storage.saveConnections([listener])
    await vault.write("saved", account: listener.id)
    let entries = [0, 1, 0].map { QueueEntry(tracks[$0], libraryID: library) }
    let queue = QueueState(entries: entries, index: 2, position: 2.5)
    try await storage.save(queue, account: listener.id)
    await server.disconnect(URLError(.cannotConnectToHost))
    let store = makeStore(storage, vault, driver)
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    XCTAssertEqual(store.active, listener)
    XCTAssertNil(store.current)
    XCTAssertTrue(try XCTUnwrap(store.downloads).collections.isEmpty)
    XCTAssertFalse(try XCTUnwrap(store.downloads).canDownload)
    XCTAssertNil(store.mediaCatalog)
    XCTAssertNil(store.desktop)
    try await store.saveNow()
    let saved = try await storage.restore(account: listener.id)
    XCTAssertEqual(saved, queue)
    await store.activate(listener)
    XCTAssertTrue(store.isOffline)
    let token = await vault.read(account: listener.id)
    XCTAssertEqual(token, "saved")
    await server.disconnect(nil)
    await store.activate(listener)
    XCTAssertFalse(store.isOffline)
    XCTAssertEqual(store.queue, queue)
    XCTAssertEqual(driver.starts, 0)
  }

  func testLibraryDiscoveryCanOpenOfflineWithNoDownloads() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let listener = try account
    try await storage.saveConnections([listener])
    await vault.write("saved", account: listener.id)
    let store = makeStore(storage, vault, driver)
    await store.bootstrap()
    XCTAssertFalse(store.isOffline)
    await server.failLibraryLoad(URLError(.networkConnectionLost))
    await store.browser?.start()
    XCTAssertTrue(store.isOffline)
    XCTAssertNil(store.browser?.authorizedLibrary)
    XCTAssertFalse(try XCTUnwrap(store.downloads).canDownload)
    XCTAssertEqual(store.active, listener)
  }

  private func savedCollection(_ section: MediaSection, wire: ScriptedHTTP) async throws
    -> (PlayerStore, MediaSpace)
  {
    let (storage, vault, driver) = memoryStoreContext()
    let listener = try account
    try await storage.saveConnections([listener])
    await vault.write("saved", account: listener.id)
    let lease = await storage.lease(account: listener.id)
    try await storage.saveCatalogPreferencesIfCurrent(
      CatalogBrowsePreferences(lastSection: section.rawValue),
      account: listener.id, lease: lease, revision: 1)
    let store = makeStore(storage, vault, driver, http: wire)
    addTeardownBlock { await wire.release() }
    await store.bootstrap()
    let browser = try XCTUnwrap(store.browser)
    XCTAssertEqual(browser.mediaMode, .collection(section))
    await browser.start()
    let space = MediaSpace(section: section, service: try XCTUnwrap(store.mediaCatalog))
    space.onInitialDiscovery = browser.startupDiscoveryHandler(for: section)
    return (store, space)
  }

  func testSavedCollectionDiscoversOfflineAndReconnectsWithoutProbingMusic() async throws {
    let listener = try account
    let identity = ["Id": listener.userID]
    for section in MediaSection.allCases {
      let wire = ScriptedHTTP([(200, identity), (503, [:]), (200, identity)])
      let (store, space) = try await savedCollection(section, wire: wire)
      await space.open()
      XCTAssertTrue(store.isOffline)
      XCTAssertEqual(store.active, listener)
      XCTAssertEqual(store.browser?.mediaMode, .collection(section))
      XCTAssertFalse(try XCTUnwrap(store.downloads).canDownload)
      XCTAssertNil(store.mediaCatalog)
      await store.activate(listener)
      XCTAssertFalse(store.isOffline)
      XCTAssertEqual(store.browser?.mediaMode, .collection(section))
      XCTAssertNotNil(store.mediaCatalog)
      XCTAssertNil(store.browser?.startupDiscoveryHandler(for: section))
      let paths = await wire.paths
      XCTAssertEqual(paths, ["/Users/Me", "/UserViews", "/Users/Me"])
    }
  }

  func testSavedCollectionAdmissionOrDenialEndsStartupFallback() async throws {
    let view = ["Id": "b", "Name": "Books", "Type": "CollectionFolder", "CollectionType": "books"]
    for status in [200, 401, 403] {
      let wire = ScriptedHTTP([(200, ["Id": "a"]), (status, ["Items": [view]]), (503, [:])])
      let (store, space) = try await savedCollection(.books, wire: wire)
      await space.open()
      XCTAssertFalse(store.isOffline)
      XCTAssertNil(store.browser?.initialOfflineFallback)
      if status == 200 {
        XCTAssertEqual(space.phase, .ready)
      } else {
        guard case .failed = space.phase else { return XCTFail("Expected access denial") }
        XCTAssertNil(space.selected)
      }
      await space.open(refresh: true)
      XCTAssertFalse(store.isOffline)
      XCTAssertEqual(space.selected?.id, status == 200 ? "b" : nil)
      let paths = await wire.paths
      XCTAssertEqual(paths, ["/Users/Me", "/UserViews", "/UserViews"])
    }
  }

  func testCancelledCollectionDiscoveryLeavesStartupDecisionToRetry() async throws {
    let wire = ScriptedHTTP([(200, ["Id": "a"]), (503, [:]), (503, [:])])
    let (store, space) = try await savedCollection(.photos, wire: wire)
    await wire.holdNext("UserViews")
    let request = Task { await space.open() }
    try await wait { await wire.waiting }
    request.cancel()
    await wire.release()
    await request.value
    XCTAssertFalse(store.isOffline)
    XCTAssertNotNil(space.onInitialDiscovery)
    await space.open(refresh: true)
    XCTAssertTrue(store.isOffline)
  }

  func testDepartedCollectionCannotMoveCurrentSessionOffline() async throws {
    let wire = ScriptedHTTP([(200, ["Id": "a"]), (503, [:])])
    let (store, space) = try await savedCollection(.movies, wire: wire)
    await wire.holdNext("UserViews")
    let request = Task { await space.open() }
    try await wait { await wire.waiting }
    store.browser?.mediaMode = .collection(.books)
    await wire.release()
    await request.value
    XCTAssertFalse(store.isOffline)
    XCTAssertEqual(store.browser?.mediaMode, .collection(.books))
    XCTAssertNotNil(store.mediaCatalog)
  }

  func testPendingMusicAdmissionOwnsStartupFallback() async throws {
    let wire = ScriptedHTTP([(200, ["Id": "a"]), (200, ["Items": []]), (503, [:])])
    let (store, space) = try await savedCollection(.books, wire: wire)
    let browser = try XCTUnwrap(store.browser)
    await wire.holdNext("UserViews")
    let request = Task { try await browser.prepareSavedQueueLibraries() }
    try await wait { await wire.waiting }
    let media = Task { await space.open() }
    try await wait { space.phase != .opening && space.phase != .idle }
    await media.value
    guard case .failed = space.phase else { return XCTFail("Expected media discovery to fail") }
    XCTAssertFalse(store.isOffline)
    await wire.release()
    try await request.value
    XCTAssertFalse(store.isOffline)
    XCTAssertNil(browser.initialOfflineFallback)
  }

  func testInterruptedDownloadWithoutAudioStaysPausedOffline() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let first = try await signedIn(storage, vault, driver)
    let group = mix()
    try await storage.writeDownload(group, access: XCTUnwrap(first.mediaStorage))
    await server.disconnect(URLError(.notConnectedToInternet))
    let store = makeStore(storage, vault, DriverSpy())
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    let downloads = try XCTUnwrap(store.downloads)
    XCTAssertEqual(downloads.songCount, 0)
    XCTAssertEqual(downloads.activity[group.id], .paused)
    XCTAssertNil(downloads.playable(group.id, startAt: nil))
    await server.disconnect(nil)
    await store.activate(try account)
    XCTAssertEqual(store.downloads?.activity[group.id], .paused)
    let transfers = await server.transfers
    XCTAssertTrue(transfers.isEmpty)
  }

  func testForbiddenIdentityClosesOfflineAccessUntilAnOnlineCheckEvenAfterRelaunch() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let listener = try account
    let first = try await signedIn(storage, vault, driver)
    let group = mix()
    first.downloads?.add(group)
    try await settle { first.downloads?.activity[group.id] == .ready }
    let wire = ScriptedHTTP([(503, [:]), (403, [:]), (503, [:])])
    let store = makeStore(storage, vault, driver, http: wire)
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    let old = try XCTUnwrap(store.downloads)
    await store.activate(listener)
    XCTAssertNil(store.active)
    XCTAssertNil(store.downloads)
    XCTAssertNil(store.bookDownloads)
    XCTAssertNil(old.playable(group.id, startAt: nil))
    await store.retryAccountStartup()
    XCTAssertNil(store.active)
    let paths = await wire.paths
    XCTAssertEqual(paths, Array(repeating: "/Users/Me", count: 3))
    let token = await vault.read(account: listener.id)
    XCTAssertNotNil(token)
    let fresh = try LibraryStorage(directory: await storage.directory)
    await server.disconnect(URLError(.notConnectedToInternet))
    let retry = makeStore(fresh, vault, DriverSpy())
    await retry.bootstrap()
    XCTAssertNil(retry.active)
    XCTAssertNil(retry.downloads)
    await server.disconnect(nil)
    await retry.retryAccountStartup()
    XCTAssertEqual(retry.active, listener)
    XCTAssertEqual(retry.downloads?.activity[group.id], .ready)
    await server.disconnect(URLError(.notConnectedToInternet))
    let allowed = makeStore(fresh, vault, DriverSpy())
    await allowed.bootstrap()
    XCTAssertTrue(allowed.isOffline)
    XCTAssertEqual(allowed.downloads?.activity[group.id], .ready)
  }

  func testDeniedAccountWithUnwritableIndexRequiresSignInAndKeepsSavedFiles() async throws {
    try await checkDeniedAccount(interrupted: false)
  }

  func testInterruptedDenialBlocksAccessWithoutLosingSavedFiles() async throws {
    try await checkDeniedAccount(interrupted: true)
  }

  private func checkDeniedAccount(interrupted: Bool) async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let listener = try account
    let first = try await signedIn(storage, vault, driver)
    let group = mix([tracks[0]])
    first.downloads?.add(group)
    try await settle { first.downloads?.activity[group.id] == .ready }
    let other = Connection(server: listener.server, userID: "b", username: "Other")
    try await storage.saveConnections([listener, other])
    await vault.write("other-token", account: other.id)
    let saved = QueueState(entries: [
      QueueEntry(tracks[0], libraryID: library), QueueEntry(tracks[1], libraryID: library),
    ], position: 2.5)
    try await storage.save(saved, account: listener.id)
    let wire = ScriptedHTTP([(503, [:]), (403, [:])])
    let credentials: any TokenVault = interrupted ? InterruptedDenialVault(vault) : vault
    let store = makeStore(storage, credentials, driver, http: wire)
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    XCTAssertEqual(store.queue.entries, [saved.entries[0]])

    let directory = await storage.directory
    let index = directory.appendingPathComponent("connections.json")
    let backup = directory.appendingPathComponent("previous.json")
    try FileManager.default.moveItem(at: index, to: backup)
    try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
    await store.activate(listener)
    try FileManager.default.removeItem(at: index)
    try FileManager.default.moveItem(at: backup, to: index)
    XCTAssertNil(store.active)
    let token = await vault.read(account: listener.id)
    let otherToken = await vault.read(account: other.id)
    if !interrupted { XCTAssertNil(token) }
    XCTAssertEqual(otherToken, "other-token")

    let fresh = try LibraryStorage(directory: directory)
    await server.disconnect(URLError(.notConnectedToInternet))
    let retry = makeStore(fresh, vault, DriverSpy())
    await retry.bootstrap()
    guard case .recovery(.expired(let expired)) = retry.session else {
      return XCTFail("An unrecorded denial must require a new sign-in")
    }
    XCTAssertEqual(expired.id, listener.id)
    let remaining = await vault.read(account: listener.id)
    XCTAssertNil(remaining)
    XCTAssertNil(retry.active)
    XCTAssertNil(retry.downloads)
    XCTAssertNil(retry.bookDownloads)
    XCTAssertEqual(retry.connections, [listener, other])
    let checkpoint = try await fresh.restore(account: listener.id)
    let inventory = try await fresh.downloadInventory(account: listener.id)
    XCTAssertEqual(checkpoint, saved)
    XCTAssertEqual(inventory.audio.count, 1)
    await retry.retryAccountStartup()
    guard case .signedOut(let suggested) = retry.session else { return XCTFail("Expected sign-in") }
    XCTAssertEqual(suggested, listener)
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

  private func playingOffline(saved: QueueState? = nil, http: ScriptedHTTP? = nil) async throws
    -> (PlayerStore, DriverSpy, LibraryStorage, MemoryVault)
  {
    let (storage, vault, driver) = try diskStoreContext()
    let first = try await signedIn(storage, vault, DriverSpy())
    let group = mix()
    first.downloads?.add(group)
    try await settle { first.downloads?.activity[group.id] == .ready }
    if let saved { try await storage.save(saved, account: account.id) }
    await server.disconnect(URLError(.notConnectedToInternet))
    let store = makeStore(storage, vault, driver, http: http)
    await store.bootstrap()
    try await store.browser?.prepareSavedQueueLibraries()
    XCTAssertTrue(store.isOffline)
    if saved != nil {
      try await settle { !store.hasRemainingQueue && store.current != nil }
      store.play()
    } else {
      store.playDownload(group.id, startAt: 1)
    }
    try await settle { store.playing && driver.prepared.count == 2 }
    let current = try XCTUnwrap(store.current)
    driver.completeLocalOccurrence = current.id
    driver.onEvent?(.position(current.id, 2.5))
    await server.disconnect(nil)
    return (store, driver, storage, vault)
  }

  func testUndoOfflineRemovalPreservesStreamingEntriesOnReconnect() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let listener = try account
    let first = try await signedIn(storage, vault, DriverSpy())
    let group = mix([tracks[0]])
    first.downloads?.add(group)
    try await settle { first.downloads?.activity[group.id] == .ready }
    let saved = QueueState(entries: [
      QueueEntry(tracks[0], libraryID: library), QueueEntry(tracks[1], libraryID: library),
    ])
    try await storage.save(saved, account: listener.id)
    await server.disconnect(URLError(.notConnectedToInternet))
    let store = makeStore(storage, vault, driver)
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    XCTAssertEqual(store.queue.entries, [saved.entries[0]])
    let original = store.queueContents.id
    let undo = try XCTUnwrap(store.editQueueSong(
      .remove, at: 0, membership: original, revision: store.outputRevision))
    try await store.saveNow()
    let removed = try await storage.restore(account: listener.id)
    XCTAssertEqual(removed?.entries, [])
    store.undoUpcoming(undo)
    XCTAssertNotEqual(store.queueContents.id, original)
    XCTAssertEqual(store.queue.entries, [saved.entries[0]])
    XCTAssertFalse(store.canUndoUpcoming(undo))
    try await store.saveNow()
    let restored = try await storage.restore(account: listener.id)
    XCTAssertEqual(restored, saved)
    await server.disconnect(nil)
    await store.activate(listener)
    XCTAssertFalse(store.isOffline)
    XCTAssertEqual(store.queue, saved)
    XCTAssertEqual(driver.starts, 0)
  }

  func testReconnectPersistsFavoriteLibrariesAfterAdmission() async throws {
    let (store, driver, storage, _) = try await playingOffline()
    let access = try XCTUnwrap(store.mediaStorage)
    var choices = FavoriteCategories()
    choices.select(.songs, in: library)
    choices.select(.songs, in: "other")
    var preferences = CatalogBrowsePreferences(sorts: [.albums: .year], favoriteCategories: choices)
    try await storage.saveCatalogPreferencesIfCurrent(
      preferences, account: access.account, lease: access.lease, revision: 0)
    await server.failLibraryLoad(URLError(.notConnectedToInternet))
    await store.activate(try account)
    XCTAssertTrue(store.isOffline)
    let unchanged = try await storage.catalogPreferences(account: access.account)
    XCTAssertEqual(unchanged, preferences)
    await server.failLibraryLoad(nil)
    try await duringValidation(store) {
      let pending = try? await storage.catalogPreferences(account: access.account)
      XCTAssertEqual(pending, preferences)
    }
    XCTAssertFalse(store.isOffline)
    preferences.favoriteCategories?.retain([library])
    XCTAssertEqual(store.browser?.browsePreferences, preferences)
    try await wait {
      let saved = try? await storage.catalogPreferences(account: access.account)
      return saved == preferences
    }
    XCTAssertEqual(driver.starts, 1)
  }

  func testReconnectKeepsPlayingTheSameDownloadAndItsPreparedSuccessor() async throws {
    let (store, driver, _, _) = try await playingOffline()
    let current = try XCTUnwrap(store.current)
    let ids = store.queue.entries.map(\.id)
    let browser = try XCTUnwrap(store.browser)
    let downloads = try XCTUnwrap(store.downloads)
    let stops = driver.stops
    let pauses = driver.pauses
    await store.activate(try account)
    XCTAssertFalse(store.isOffline)
    XCTAssertTrue(downloads === store.downloads && downloads.canDownload)
    browser.selectionHapticsEnabled = false
    XCTAssertTrue(browser.selectionHapticsEnabled)
    XCTAssertTrue(store.playing)
    XCTAssertEqual(store.queue.entries.map(\.id), ids)
    XCTAssertEqual(store.current?.id, current.id)
    XCTAssertEqual(store.playbackPosition, 2.5)
    XCTAssertEqual(driver.stops, stops)
    XCTAssertEqual(driver.pauses, pauses)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(driver.prepared, Array(ids.suffix(2)))
    if driver.prepared.count == 2 { driver.advance() }
    XCTAssertEqual(store.current?.id, ids.last)
  }

  func testReconnectReportsTheLivePositionExactlyOnce() async throws {
    let root = ["Id": library, "Type": "CollectionFolder", "CollectionType": "music", "Name": "Music"]
    let songs = tracks.prefix(2).map { ["Id": $0.id, "Name": $0.title, "Type": "Audio"] }
    let http = ScriptedHTTP([
      (503, [:]), (200, ["Id": "a"]), (200, ["Items": [root]]), (200, ["Items": songs]), (204, [:]),
    ])
    let (store, driver, _, _) = try await playingOffline(http: http)
    let current = try XCTUnwrap(store.current)
    driver.sampledPausePosition = 4.25
    await store.activate(try account)
    driver.onEvent?(.state(current.id, .playing))
    await store.playbackReports?.flush()
    let reports = await http.requests.filter { $0.url?.path == "/Sessions/Playing" }
    XCTAssertEqual(reports.count, 1)
    let body = try JSONSerialization.jsonObject(with: XCTUnwrap(reports.first?.httpBody)) as? [String: Any]
    XCTAssertEqual(body?["PositionTicks"] as? Int, 42_500_000)
    XCTAssertEqual(body?["PlaylistItemId"] as? String, current.id.uuidString)
  }

  func testReconnectRestoresTheStreamingRepeatFromAnotherAuthorizedLibrary() async throws {
    let entries = [
      QueueEntry(tracks[0], libraryID: library), QueueEntry(tracks[1], libraryID: library),
      QueueEntry(tracks[1], libraryID: "other"), QueueEntry(tracks[0], libraryID: library),
    ]
    let (store, driver, _, _) = try await playingOffline(saved: QueueState(entries: entries, index: 1))
    store.setRepeatMode(.all)
    XCTAssertEqual(driver.prepared, [entries[1].id, entries[3].id])
    await server.allowLibraries([library, "other"])
    await store.activate(try account)
    try await settle { driver.prepared.count == 2 }
    XCTAssertEqual(store.queue.entries.map(\.id), entries.map(\.id))
    XCTAssertEqual(driver.prepared, [entries[1].id, entries[2].id])
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(store.repeatMode, .all)
    XCTAssertEqual(store.playbackPosition, 2.5)
    let streams = await server.streams
    XCTAssertEqual(streams, 1)
    driver.advance()
    XCTAssertEqual(store.current?.libraryID, "other")
  }

  func testReconnectDoesNotRetainMissingAudio() async throws {
    let (store, driver, storage, _) = try await playingOffline()
    let inventory = try await storage.downloadInventory(account: account.id)
    let file = try XCTUnwrap(inventory.audio[mix().key(tracks[1])])
    try FileManager.default.removeItem(at: file.url)
    await store.activate(try account)
    XCTAssertFalse(store.playing)
    XCTAssertNil(driver.current)
    XCTAssertEqual(store.downloads?.activity[mix().id], .paused)
  }

  func testReconnectRetiresRevokedLibraryAndItsPreparedSongs() async throws {
    let (store, driver, _, _) = try await playingOffline()
    await server.allowLibraries(["other"])
    await store.activate(try account)
    XCTAssertFalse(store.playing)
    XCTAssertTrue(driver.prepared.isEmpty)
    XCTAssertTrue(store.queue.entries.isEmpty)
    try await settle { store.downloads?.collections.isEmpty == true }
  }

  func testReconnectExpiresSessionWhenLibrariesRejectCredentials() async throws {
    let (store, driver, _, _) = try await playingOffline()
    await server.failLibraryLoad(ClientError.unauthorized)
    await store.activate(try account)
    XCTAssertNil(store.active)
    XCTAssertNil(store.downloads)
    XCTAssertNil(driver.current)
  }

  func testReconnectCannotCarryALocalSongToAnotherAccount() async throws {
    let (store, driver, _, vault) = try await playingOffline()
    let other = Connection(server: try account.server, userID: "another", username: "Demo")
    await vault.write("another-token", account: other.id)
    await store.activate(other)
    XCTAssertEqual(store.active, other)
    XCTAssertNil(store.current)
    XCTAssertNil(driver.current)
    XCTAssertEqual(store.downloads?.songCount, 0)
  }

  private func duringValidation(_ store: PlayerStore, _ action: () async -> Void) async throws {
    let listener = try account
    await server.block(.validation)
    let reconnect = Task { await store.activate(listener) }
    try await wait { await server.held }
    await action()
    await server.release()
    await reconnect.value
  }

  func testReconnectDoesNotUndoPauseDuringValidation() async throws {
    let (store, driver, _, _) = try await playingOffline()
    try await duringValidation(store) { store.pause() }
    XCTAssertFalse(store.playing)
    XCTAssertTrue(store.isOffline)
    XCTAssertEqual(driver.starts, 1)
  }

  func testPausedReconnectKeepsBookRemovalDuringQueueValidation() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let first = try await signedIn(storage, vault, driver)
    let book = try await installBook(in: XCTUnwrap(first.mediaStorage))
    let saved = QueueState(entries: [QueueEntry(tracks[0], libraryID: library)], position: 7)
    try await storage.save(saved, account: account.id)
    await server.disconnect(URLError(.notConnectedToInternet))
    let store = makeStore(storage, vault, driver)
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    let books = try XCTUnwrap(store.bookDownloads)
    XCTAssertTrue(books.contains(book))

    await server.disconnect(nil)
    try await duringValidation(store) {
      do { try await books.remove(book) } catch { XCTFail("Book removal failed") }
      XCTAssertTrue(books.saved.isEmpty)
    }
    XCTAssertFalse(store.isOffline)
    XCTAssertTrue(try XCTUnwrap(store.bookDownloads).saved.isEmpty)
    let inventory = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(inventory.books.isEmpty)
    XCTAssertEqual(store.queue, saved)
    XCTAssertEqual(driver.starts, 0)
  }

  func testReconnectCannotResurrectADownloadRemovedDuringValidation() async throws {
    let (store, driver, _, _) = try await playingOffline()
    try await duringValidation(store) { await store.downloads?.remove(mix().id) }
    XCTAssertTrue(store.downloads?.collections.isEmpty == true)
    XCTAssertNil(driver.current)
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
    XCTAssertEqual(offline.checkpoint(current, playing: true).index, 2)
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
