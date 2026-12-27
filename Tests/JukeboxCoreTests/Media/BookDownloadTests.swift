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

  private func access(
    _ storage: LibraryStorage, account: String = String(repeating: "a", count: 64)
  ) async -> CatalogSnapshotAccess {
    CatalogSnapshotAccess(storage: storage, account: account, lease: await storage.lease(account: account))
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
    XCTAssertThrowsError(try MediaDownload.checkLimit(MediaDownload.maximumBytes + 1))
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
    downloads.retainLibraries(["other-library"])
    XCTAssertTrue(downloads.saved.isEmpty)
    XCTAssertFalse(downloads.canSave(audio))
    try await wait { !FileManager.default.fileExists(atPath: stream.url.path) }
    try await storage.retire(account: access.account, erase: true)
    do {
      _ = try await storage.downloadedBookFile(audio, access: access)
      XCTFail("Retired access must not read private files")
    } catch is CancellationError {}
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
