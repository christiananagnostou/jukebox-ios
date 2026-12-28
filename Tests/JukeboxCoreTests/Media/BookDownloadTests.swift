import XCTest

@testable import JukeboxCore

@MainActor final class BookDownloadTests: XCTestCase, StoreTestSupport {
  private var book: LibraryMedia {
    LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf", libraryID: "demo")
  }
  private var audio: LibraryMedia {
    LibraryMedia(id: "sound", title: "A field recording", kind: .audioBook, format: "wav", libraryID: "demo")
  }
  private var catalog: FixtureCatalog {
    get throws {
      let file = try XCTUnwrap(
        Bundle.module.url(forResource: "bridge", withExtension: "wav", subdirectory: "Fixtures"))
      return FixtureCatalog(source: file)
    }
  }

  func testOfflineFinishAndUndoSyncOnlyInTheOriginalAccount() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let service = try catalog
    let download = DownloadedBook(item: book, bytes: 10, saved: .now)
    let downloads = BookDownloads(saved: [download], access: owner, service: nil)
    let local = OfflineBooksCatalog(downloads: downloads)
    func open(_ service: any MediaCatalogServing, _ access: CatalogSnapshotAccess) async -> MediaSpace {
      let space = MediaSpace(section: .books, service: service, access: access)
      await space.open()
      await space.loadPlaces(access)
      return space
    }
    try await storage.saveMediaPosition(2, item: book.id, library: "demo", pageCount: 3, access: owner)
    let offline = await open(local, owner)
    XCTAssertEqual(offline.localPlace(for: book)?.bookProgress?.fraction, 1)
    XCTAssertFalse(offline.isFinishedBook(book))
    await offline.toggleBook(book, in: .finished)
    let originalDate = try XCTUnwrap(offline.finishedDate(for: book))
    let relaunch = await open(local, owner)
    XCTAssertTrue(relaunch.isFinishedBook(book))
    let other = await open(service, await access(storage, account: String(repeating: "b", count: 64)))
    await other.loadPlaces(owner)
    await other.loadFinished()
    XCTAssertFalse(other.isFinishedBook(book))
    let untouched = await service.played.snapshot()
    XCTAssertNil(untouched[book.id])
    let synced = await open(service, owner)
    XCTAssertTrue(synced.isFinishedBook(book))
    XCTAssertEqual(synced.finishedDate(for: book), originalDate)
    let marked = await service.played.snapshot()
    XCTAssertEqual(marked[book.id], true)
    let disconnected = await open(local, owner)
    await disconnected.toggleBook(book, in: .finished)
    XCTAssertFalse(disconnected.isFinishedBook(book))
    let connected = await open(service, owner)
    let undone = await service.played.snapshot()
    XCTAssertEqual(undone[book.id], false)
    XCTAssertFalse(connected.isFinishedBook(book))
    XCTAssertEqual(connected.localPlace(for: book)?.bookProgress?.page, 3)
  }

  func testFinishedLayoutIsAccountScopedAndIndependentOfLibrary() async throws {
    let storage = LibraryStorage()
    let first = await access(storage)
    let second = await access(storage, account: String(repeating: "b", count: 64))
    try await storage.saveFinishedTimeline(false, access: first)
    let space = MediaSpace(section: .books, service: try catalog, access: first)
    space.layout = .wall
    await space.open()
    await space.loadPlaces(first)
    XCTAssertFalse(space.finishedTimeline)
    XCTAssertEqual(space.layout, .wall)
    let other = try await storage.finishedTimeline(second)
    XCTAssertTrue(other)
  }

  func testOfflineFinishAndUndoSyncOnlyInTheOriginalAccount() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let service = try catalog
    let download = DownloadedBook(item: book, bytes: 10, saved: .now)
    let downloads = BookDownloads(saved: [download], access: owner, service: nil)
    let local = OfflineBooksCatalog(downloads: downloads)
    func open(_ service: any MediaCatalogServing, _ access: CatalogSnapshotAccess) async -> MediaSpace {
      let space = MediaSpace(section: .books, service: service, access: access)
      await space.open()
      await space.loadPlaces(access)
      return space
    }
    try await storage.saveMediaPosition(2, item: book.id, library: "demo", pageCount: 3, access: owner)
    let offline = await open(local, owner)
    XCTAssertEqual(offline.localPlace(for: book)?.bookProgress?.fraction, 1)
    XCTAssertFalse(offline.isFinishedBook(book))
    await offline.toggleBook(book, in: .finished)
    let originalDate = try XCTUnwrap(offline.finishedDate(for: book))
    let relaunch = await open(local, owner)
    XCTAssertTrue(relaunch.isFinishedBook(book))
    let other = await open(service, await access(storage, account: String(repeating: "b", count: 64)))
    await other.loadPlaces(owner)
    await other.loadFinished()
    XCTAssertFalse(other.isFinishedBook(book))
    let untouched = await service.played.snapshot()
    XCTAssertNil(untouched[book.id])
    let synced = await open(service, owner)
    XCTAssertTrue(synced.isFinishedBook(book))
    XCTAssertEqual(synced.finishedDate(for: book), originalDate)
    let marked = await service.played.snapshot()
    XCTAssertEqual(marked[book.id], true)
    let disconnected = await open(local, owner)
    await disconnected.toggleBook(book, in: .finished)
    XCTAssertFalse(disconnected.isFinishedBook(book))
    let connected = await open(service, owner)
    let undone = await service.played.snapshot()
    XCTAssertEqual(undone[book.id], false)
    XCTAssertFalse(connected.isFinishedBook(book))
    XCTAssertEqual(connected.localPlace(for: book)?.bookProgress?.page, 3)
  }

  func testFinishedLayoutIsAccountScopedAndIndependentOfLibrary() async throws {
    let storage = LibraryStorage()
    let first = await access(storage)
    let second = await access(storage, account: String(repeating: "b", count: 64))
    try await storage.saveFinishedTimeline(false, access: first)
    let space = MediaSpace(section: .books, service: try catalog, access: first)
    space.layout = .wall
    await space.open()
    await space.loadPlaces(first)
    XCTAssertFalse(space.finishedTimeline)
    XCTAssertEqual(space.layout, .wall)
    let other = try await storage.finishedTimeline(second)
    XCTAssertTrue(other)
  }

  func testDocumentTypesWithoutContentDisposition() throws {
    func format(_ type: String, hint: String? = nil) throws -> String {
      let response = try XCTUnwrap(
        HTTPURLResponse(
          url: URL(string: "https://example.invalid/Items/demo/Download")!, statusCode: 200,
          httpVersion: nil, headerFields: ["Content-Type": type]))
      return try MediaDownload.bookFormat(response, hint: hint)
    }
    XCTAssertEqual(try format("application/pdf"), "pdf")
    XCTAssertEqual(try format("application/epub+zip"), "epub")
    XCTAssertEqual(try format("application/vnd.comicbook+zip"), "cbz")
    XCTAssertEqual(try format("application/x-cbz"), "cbz")
    XCTAssertEqual(try format("application/octet-stream", hint: "EPUB"), "epub")
    XCTAssertThrowsError(try format("text/html", hint: "pdf"))
    XCTAssertThrowsError(try format("application/octet-stream", hint: "../pdf"))
  }

  func testBookOnlyAccountRelaunchesWithoutServerAndKeepsPlaceOnRemoval() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let account = Connection(
      server: try ServerAddress("https://example.invalid"), userID: "reader", username: "Demo")
    try await storage.saveConnections([account])
    await vault.write("example-token", account: account.id)
    let original = await access(storage, account: account.id)
    let downloads = BookDownloads(saved: [], access: original, service: try catalog)
    downloads.add(book)
    downloads.add(book)
    XCTAssertEqual(downloads.requests.count, 1)
    try await wait { downloads.contains(self.book) }
    XCTAssertEqual(downloads.saved.count, 1)
    let path = try await downloads.file(for: book)
    let file = try XCTUnwrap(path)
    var updated = book
    updated.revision = "second-edition"
    XCTAssertEqual(downloads.savedItem(for: updated)?.revision, downloads.saved[0].item.revision)
    XCTAssertNotEqual(downloads.savedItem(for: updated)?.revision, updated.revision)
    let stale = try await storage.downloadedBookFile(updated, access: original, matchingRevision: true)
    XCTAssertNil(stale)
    let source = try XCTUnwrap(
      Bundle.module.url(forResource: "shores", withExtension: "pdf", subdirectory: "Fixtures"))
    XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: source))
    try await storage.saveMediaPosition(1, item: book.id, library: "demo", pageCount: 3, access: original)
    downloads.retire()
    try await storage.retire(account: account.id, erase: false)
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "books",
      factory: { _, _ in OfflineCatalog([]) })
    await store.bootstrap()
    XCTAssertTrue(store.isOffline)
    XCTAssertTrue(store.downloads?.collections.isEmpty == true)
    let restored = try XCTUnwrap(store.bookDownloads)
    let reopened = try await restored.file(for: book)
    XCTAssertEqual(reopened, file)
    XCTAssertFalse(restored.canSave(audio))
    let local = OfflineBooksCatalog(downloads: restored)
    let roots = try await local.mediaLibraries(for: .books)
    let page = try await local.mediaPage(MediaQuery(library: XCTUnwrap(roots.first)), offset: 0)
    XCTAssertEqual(page.items.map(\.id), [book.id])
    let cover = try await local.pdfCover(book)
    XCTAssertGreaterThan(cover.width, 0)
    try await restored.remove(book)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    let place = try await storage.restoreBookPage(book, pageCount: 3, access: restored.access)
    XCTAssertEqual(place, 1)
    let empty = try await storage.downloadInventory(account: account.id)
    XCTAssertTrue(empty.isEmpty)
  }

  func testLibraryRevocationAndAccountLeasesIsolateOfflineAudio() async throws {
    let (storage, _, _) = try diskStoreContext()
    let access = await access(storage)
    var tagged = audio
    tagged.imageTag = "portrait"
    let image = try XCTUnwrap(Data(base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    try await storage.cacheArtwork(image, key: tagged.thumbnailKey, access: access)
    let downloads = BookDownloads(saved: [], access: access, service: try catalog)
    downloads.add(audio)
    try await wait { downloads.contains(self.audio) }
    let stream = try await OfflineBooksCatalog(downloads: downloads).stream(audio, transcode: false)
    XCTAssertTrue(stream.url.isFileURL)
    XCTAssertEqual(try Data(contentsOf: stream.url), try Data(contentsOf: catalog.source))
    let cover = try await storage.bookCover(tagged, access: access)
    XCTAssertEqual(cover, image)
    tagged.imageTag = "new"
    let invalidated = try await storage.bookCover(tagged, access: access)
    XCTAssertNil(invalidated)
    let other = await self.access(storage, account: String(repeating: "b", count: 64))
    let unrelated = try await storage.downloadedBookFile(audio, access: other)
    XCTAssertNil(unrelated)
    let otherInventory = try await storage.downloadInventory(account: other.account)
    XCTAssertTrue(otherInventory.isEmpty)
    try await downloads.retainLibraries(["other-library"])
    XCTAssertTrue(downloads.saved.isEmpty)
    XCTAssertFalse(downloads.canSave(audio))
    try await wait { !FileManager.default.fileExists(atPath: stream.url.path) }
    try await storage.retire(account: access.account, erase: true)
    do {
      _ = try await storage.downloadedBookFile(audio, access: access)
      XCTFail("Retired access must not read private files")
    } catch is CancellationError {}
  }

  func testRevocationSurvivesFailedDeletionAndFreshOfflineInventory() async throws {
    let (storage, _, _) = try diskStoreContext()
    let owner = await access(storage)
    let downloads = BookDownloads(saved: [], access: owner, service: try catalog)
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let saved = try await downloads.file(for: book)
    let file = try XCTUnwrap(saved)
    let package = file.deletingLastPathComponent()
    let folder = package.deletingLastPathComponent()
    let files = FileManager.default
    func setPermissions(_ mode: Int) throws {
      for directory in [folder, package] {
        try files.setAttributes([.posixPermissions: mode], ofItemAtPath: directory.path)
      }
    }
    defer { try? setPermissions(0o700) }
    try setPermissions(0o500)
    try await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await downloads.retainLibraries([])
    }.value
    XCTAssertTrue(downloads.saved.isEmpty)
    XCTAssertTrue(files.fileExists(atPath: file.path))
    let fresh = try LibraryStorage(directory: folder.deletingLastPathComponent())
    let current = await access(fresh)
    let inventory = try await fresh.downloadInventory(account: current.account)
    XCTAssertTrue(inventory.books.isEmpty)
    let blocked = try await fresh.downloadedBookFile(book, access: current)
    XCTAssertNil(blocked)
    XCTAssertTrue(files.fileExists(atPath: file.path))
    try setPermissions(0o700)
    let retry = try await fresh.downloadInventory(account: current.account)
    XCTAssertTrue(retry.books.isEmpty)
    XCTAssertFalse(files.fileExists(atPath: file.path))
  }

  func testUnwritableExclusionsFallBackToRemovingOnlyUnsharedDownloads() async throws {
    let (storage, _, _) = try diskStoreContext()
    let owner = await access(storage)
    let downloads = BookDownloads(saved: [], access: owner, service: try catalog)
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let song = MusicItem.fixtureTracks[0]
    let group = DownloadCollection(id: .init(library: "music", kind: .song, item: song.id),
      title: song.title, tracks: [song], saved: .now)
    let shared = DownloadCollection(id: .init(library: "music", kind: .playlist, item: "mix"),
      title: "Mix", tracks: [song], saved: .now)
    try await storage.writeDownload(group, access: owner)
    try await storage.writeDownload(shared, access: owner)
    let folder = try await storage.checkedDownloadDirectory(owner)
    let audio = folder.appendingPathComponent(group.key(song).stem + ".1.mp3")
    try Data([1]).write(to: audio)
    let directory = try await storage.readingDirectory(owner.account)
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
    defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
    let restored = BookDownloads(saved: [], access: owner, service: try catalog, blocked: [])
    try await restored.retainLibraries([])
    XCTAssertFalse(restored.canSave(book))
    try await storage.revokeDownloads([group.id], access: owner)
    let fresh = try LibraryStorage(directory: await storage.directory)
    let inventory = try await fresh.downloadInventory(account: owner.account)
    XCTAssertTrue(inventory.books.isEmpty)
    XCTAssertEqual(inventory.collections.map(\.id), [shared.id])
    let retained = try XCTUnwrap(inventory.audio[shared.key(song)]?.url)
    XCTAssertEqual(retained.resolvingSymlinksInPath(), audio.resolvingSymlinksInPath())
    XCTAssertEqual(try Data(contentsOf: retained), Data([1]))
    try await storage.revokeDownloads([shared.id], access: owner)
    XCTAssertTrue(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
  }

  func testDownloadPlacesIsolateSharedIDsAndRefreshAfterLocalClear() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    var other = book
    other.libraryID = "second"
    let ids: Set<DownloadedBook.ID> = [.init(book), .init(other), .init(audio)]
    try await storage.saveMediaPosition(2, item: book.id, library: "demo", pageCount: 5, access: owner)
    try await storage.saveMediaPosition(4, item: book.id, library: "second", pageCount: 7, access: owner)
    try await storage.saveMediaPosition(9, item: audio.id, library: "demo", audiobook: true, access: owner)
    try await storage.saveMediaPosition(1, item: "extra", library: "demo", pageCount: 3, access: owner)
    let saved = try await storage.downloadedBookPlaces(ids, access: owner)
    XCTAssertEqual(saved.count, 3)
    XCTAssertEqual(saved[.init(book)]?.bookProgress?.pageLabel, "Page 3 of 5")
    XCTAssertEqual(saved[.init(other)]?.bookProgress?.pageLabel, "Page 5 of 7")
    XCTAssertEqual(saved[.init(audio)]?.position, 9)
    try await storage.saveMediaPosition(0, item: audio.id, library: "demo", audiobook: true, access: owner)
    let refreshed = try await storage.downloadedBookPlaces(ids, access: owner)
    XCTAssertEqual(refreshed[.init(audio)]?.position, 0)
    let next = await access(storage, account: String(repeating: "b", count: 64))
    let unrelated = try await storage.downloadedBookPlaces(ids, access: next)
    XCTAssertTrue(unrelated.isEmpty)
  }

  func testRevokedLoginCannotRestoreBooksOffline() async throws {
    let (storage, vault, driver) = try diskStoreContext()
    let account = Connection(
      server: try ServerAddress("https://example.invalid"), userID: "a", username: "Example")
    try await storage.saveConnections([account])
    await vault.write("example-token", account: account.id)
    let lease = await access(storage, account: account.id)
    let downloads = BookDownloads(saved: [], access: lease, service: try catalog)
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let file = try await downloads.file(for: book)
    let url = try XCTUnwrap(file)
    let transport = ScriptedHTTP([(401, [:])])
    let store = PlayerStore(
      storage: storage, vault: vault, driver: driver, deviceID: "reader",
      factory: { connection, token in
        try JellyfinClient(
          connection: connection, token: token, deviceID: "reader", transport: transport)
      })
    await store.bootstrap()
    XCTAssertNil(store.active)
    XCTAssertNil(store.bookDownloads)
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
  }

  func testDeniedShelfKeepsDownloadsUntilConfirmedLibraryRemoval() async throws {
    let (storage, _, _) = try diskStoreContext()
    let lease = await access(storage)
    let downloads = BookDownloads(saved: [], access: lease, service: try catalog)
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let saved = try await downloads.file(for: book)
    let url = try XCTUnwrap(saved)
    let roots: [String: Any] = [
      "Items": [["Id": "demo", "Name": "Library", "Type": "CollectionFolder", "CollectionType": "books"]]
    ]
    let transport = ScriptedHTTP([
      (200, roots), (403, [:]), (200, roots), (404, [:]), (200, roots), (200, ["Items": []]),
    ])
    let service = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.invalid"), userID: "a", username: "Demo"),
      token: "example-token", deviceID: "reader", transport: transport)
    downloads.connected(to: service)
    let space = MediaSpace(section: .books, service: service, access: lease, bookDownloads: downloads)
    await space.open()
    let shelf = try XCTUnwrap(space.shelves[.newest])
    for status in [403, 404] {
      let request = try XCTUnwrap(space.homeQuery(.newest))
      await shelf.reload(request)
      await space.open(refresh: true)
      let reopened = try await downloads.file(for: book)
      XCTAssertEqual(reopened, url, "HTTP \(status) from one shelf must not delete a saved book")
    }
    await space.open(refresh: true)
    XCTAssertEqual(space.phase, .empty)
    XCTAssertFalse(downloads.contains(book))
    try await wait { !FileManager.default.fileExists(atPath: url.path) }
  }

  func testDeniedUnsupportedAndCancelledDownloadsStayOutOfInventory() async throws {
    let (storage, _, _) = try diskStoreContext()
    let access = await access(storage)
    let downloads = BookDownloads(saved: [], access: access, service: try catalog)
    var denied = book
    denied.canDownload = false
    var unsupported = book
    unsupported.format = "mobi"
    downloads.add(denied)
    downloads.add(unsupported)
    XCTAssertTrue(downloads.requests.isEmpty)
    downloads.add(book)
    downloads.add(audio)
    XCTAssertEqual(downloads.phase(for: audio), .queued)
    downloads.cancel(audio)
    downloads.cancel(book)
    XCTAssertTrue(downloads.requests.isEmpty)
    let unknown = LibraryMedia(id: "missing", title: "Missing", kind: .book, format: "pdf", libraryID: "demo")
    downloads.add(unknown)
    try await wait {
      if case .failed = downloads.phase(for: unknown) { return true }
      return false
    }
    XCTAssertTrue(downloads.saved.isEmpty)
    let inventory = try await storage.downloadInventory(account: access.account)
    XCTAssertTrue(inventory.isEmpty)
  }

  func testDamagedFileIsNeverOfferedAfterRelaunch() async throws {
    let (storage, _, _) = try diskStoreContext()
    let access = await access(storage)
    let downloads = BookDownloads(saved: [], access: access, service: try catalog)
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let file = try await downloads.file(for: book)
    try Data([0]).write(to: XCTUnwrap(file))
    let inventory = try await storage.downloadInventory(account: access.account)
    XCTAssertTrue(inventory.books.isEmpty)
    let missing = try await downloads.file(for: book)
    XCTAssertNil(missing)
    XCTAssertFalse(downloads.contains(book))
    downloads.add(book)
    try await wait { downloads.contains(self.book) }
    let repaired = try await storage.downloadInventory(account: access.account)
    XCTAssertEqual(repaired.books.count, 1)
  }
}
