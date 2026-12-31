import XCTest

@testable import JukeboxCore

@MainActor final class FinishedBooksTests: XCTestCase, StoreTestSupport {
  private let catalog = FixtureCatalog(source: URL(fileURLWithPath: "/fixture"), singleLibrary: true)
  private let earlier = Date(timeIntervalSince1970: 1_700_000_000)
  private let later = Date(timeIntervalSince1970: 1_750_000_000)

  private func opened(
    access: CatalogSnapshotAccess? = nil, service: (any MediaCatalogServing)? = nil
  ) async -> MediaSpace {
    let space = MediaSpace(section: .books, service: service ?? catalog, access: access)
    await space.open()
    await space.loadPlaces(space.access)
    return space
  }

  private func refresh(_ space: MediaSpace) async {
    await space.open(refresh: true)
    await space.loadPlaces(space.access)
  }

  func testHomeAndLibraryOrderSharedCompletionsByDateWithUndatedBooksLast() async throws {
    await catalog.played.finish("coast", on: earlier)
    await catalog.played.finish("sound", on: nil)
    await catalog.played.finish("fieldwork", on: later)
    let space = await opened()
    let root = try XCTUnwrap(space.selected)
    let expected = ["fieldwork", "coast", "sound"]
    XCTAssertTrue(space.finishedTimeline)
    XCTAssertEqual(space.bookLists.finished, expected)

    await space.prepareBooks(space.homeRequests)
    let home = space.bookHome(in: root)
    let shelf = try XCTUnwrap(home.shelves.first { $0.id == .finished })
    XCTAssertEqual(shelf.items.map(\.id), expected)
    XCTAssertEqual(shelf.items.map { space.finishedDate(for: $0) }, [later, earlier, nil])
    XCTAssertTrue(home.audiobooks.isEmpty)
    XCTAssertTrue(home.books.allSatisfy { !expected.contains($0.id) })

    space.configure(shelf.query, on: .library)
    let query = try XCTUnwrap(space.request(for: .library))
    XCTAssertEqual(query.selection, expected)
    await space.library.prepare(query)
    XCTAssertEqual(space.library.items.map(\.id), expected)
  }

  func testRemoteRemovalRestoresLocalReadingAndServerListeningToContinue() async throws {
    await catalog.played.finish("coast", on: earlier)
    await catalog.played.finish("sound", on: later)
    let space = await opened()
    let root = try XCTUnwrap(space.selected)
    await space.prepareBooks(space.homeRequests)
    let coast = try XCTUnwrap(space.shelfItems(.finished).first { $0.id == "coast" })
    space.setLocalPosition(41, for: coast, pageCount: 180)
    await space.loadReading()
    space.configure(MediaQuery(library: root, bookTab: .reading), on: .library)
    XCTAssertEqual(space.request(for: .library)?.selection, [])
    XCTAssertNil(space.homeQuery(.local))
    XCTAssertTrue(space.shelfItems(.resume).isEmpty)

    await catalog.played.set("coast", false)
    await catalog.played.set("sound", false)
    await refresh(space)
    await space.loadReading()
    await space.prepareBooks(space.homeRequests)
    XCTAssertTrue(space.bookLists.finished.isEmpty)
    XCTAssertNil(space.homeQuery(.finished))
    XCTAssertNil(space.finishedDate(for: coast))
    XCTAssertEqual(space.request(for: .library)?.selection, ["coast", "sound"])
    let home = space.bookHome(in: root)
    XCTAssertFalse(home.shelves.contains { $0.id == .finished })
    XCTAssertEqual(home.books.map(\.id), ["coast"])
    XCTAssertEqual(home.audiobooks.map(\.id), ["sound"])
    XCTAssertEqual(space.localPlace(for: coast)?.bookProgress?.page, 42)
  }

  func testSeriesFilterPreservesChronologyBeforePaging() async throws {
    await catalog.played.finish("coast", on: earlier)
    await catalog.played.finish("crossings", on: later)
    await catalog.played.finish("sound", on: nil)
    let space = await opened()
    let root = try XCTUnwrap(space.selected)
    await space.loadBookDirectory()
    let series = BookCredit(role: .series, name: "Coastlines")
    space.configure(MediaQuery(library: root, bookTab: .finished, credit: series, limit: 1), on: .library)
    let query = try XCTUnwrap(space.request(for: .library))
    XCTAssertEqual(query.selection, ["crossings", "coast"])
    await space.library.prepare(query)
    XCTAssertEqual(space.library.items.map(\.id), ["crossings"])
    await space.library.more()
    XCTAssertEqual(space.library.items.map(\.id), ["crossings", "coast"])
  }

  func testOnlyReachingTheLastPageFinishesOnceWithoutRestampingOrUndoing() async throws {
    let space = await opened()
    await space.reachedBookPage(0, count: 1, for: coast)
    await space.reachedBookPage(998, count: 1_000, for: coast)
    await space.reachedBookPage(1_000, count: 1_000, for: coast)
    await space.reachedBookPage(1, count: 2, for: sound)
    XCTAssertTrue(space.bookLists.finished.isEmpty)
    await space.reachedBookPage(999, count: 1_000, for: coast)
    let date = try XCTUnwrap(space.finishedDate(for: coast))
    await space.reachedBookPage(999, count: 1_000, for: coast)
    await space.reachedBookPage(30, count: 1_000, for: coast)
    XCTAssertEqual(space.finishedDate(for: coast), date)
    let remote = await opened()
    XCTAssertTrue(remote.isFinishedBook(coast))
    await remote.toggleBook(coast, in: .finished)
    let updated = await opened()
    XCTAssertFalse(updated.isFinishedBook(coast))
  }

  func testLastPageOfflineQueuesCompletionAndAllowsUndoBeforeSync() async {
    let access = await newAccess()
    let local = await offline(access)
    await local.reachedBookPage(1, count: 2, for: fieldwork)
    await local.reachedBookPage(2, count: 3, for: coast)
    XCTAssertTrue(local.isFinishedBook(fieldwork))
    XCTAssertTrue(local.isFinishedBook(coast))
    await local.toggleBook(coast, in: .finished)
    let online = await opened(access: access)
    XCTAssertEqual(online.bookLists.finished, [fieldwork.id])
    let fresh = await opened()
    XCTAssertEqual(fresh.bookLists.finished, [fieldwork.id])
  }

  func testExplicitFinishAndUndoReachFreshClientsWithoutRestampingAudio() async throws {
    await catalog.played.finish("sound", on: earlier)
    await catalog.played.set("sound", false)
    let space = await opened()
    let root = try XCTUnwrap(space.selected)
    await space.prepareBooks(space.homeRequests)
    let coast = try XCTUnwrap(space.shelfItems(.newest).first { $0.id == "coast" })
    let sound = try XCTUnwrap(space.shelfItems(.resume).first { $0.id == "sound" })
    XCTAssertEqual(sound.lastPlayed, earlier)
    XCTAssertTrue(space.bookLists.finished.isEmpty)
    await space.toggleBook(coast, in: .wanted)
    let before = Date.now
    await space.toggleBook(coast, in: .finished)
    let finished = try XCTUnwrap(space.finishedDate(for: coast))
    XCTAssertGreaterThanOrEqual(finished, before)
    XCTAssertLessThanOrEqual(finished, .now)
    XCTAssertTrue(space.bookLists.wanted.isEmpty)
    await space.toggleBook(sound, in: .finished)
    XCTAssertEqual(space.finishedDate(for: sound), earlier)
    XCTAssertEqual(space.bookLists.finished, ["coast", "sound"])
    XCTAssertTrue(space.bookHome(in: root).audiobooks.isEmpty)

    let second = await opened()
    XCTAssertEqual(second.bookLists.finished, ["coast", "sound"])
    XCTAssertEqual(second.finishedDate(for: coast), finished)
    XCTAssertEqual(second.finishedDate(for: sound), earlier)
    await second.toggleBook(coast, in: .finished)
    await second.toggleBook(sound, in: .finished)
    XCTAssertTrue(second.bookLists.finished.isEmpty)
    let third = await opened()
    XCTAssertTrue(third.bookLists.finished.isEmpty)
    await third.prepareBooks(third.homeRequests)
    let resumed = try XCTUnwrap(third.bookHome(in: root).audiobooks.first)
    XCTAssertEqual(resumed.id, sound.id)
    XCTAssertEqual(resumed.lastPlayed, earlier)
    XCTAssertEqual(third.listeningPoint(for: resumed).seconds, sound.resume)
  }

  func testServerUndoRemovesCachedCompletionButKeepsWanted() async throws {
    let book = LibraryMedia(id: "coast", title: "Coast", kind: .book, libraryID: "demo")
    await catalog.played.finish(book.id, on: earlier)
    let space = await opened()
    await space.toggleBook(book, in: .wanted)
    XCTAssertTrue(space.isFinishedBook(book))
    let other = await opened()
    XCTAssertTrue(other.bookLists.wanted.isEmpty)
    await other.toggleBook(book, in: .finished)
    await refresh(space)
    XCTAssertTrue(space.bookLists.finished.isEmpty)
    XCTAssertEqual(space.bookLists.wanted, [book.id])
  }

  func testNewerPlayedFlagAloneCannotReplaceLocalListeningPosition() async throws {
    let space = await opened()
    let root = try XCTUnwrap(space.selected)
    var sound = LibraryMedia(id: "sound", title: "Sound", kind: .audioBook, duration: 18, libraryID: root.id)
    space.setLocalPosition(9, for: sound)
    let saved = try XCTUnwrap(space.localPlace(for: sound)?.savedAt)
    sound.lastPlayed = saved.addingTimeInterval(1)
    sound.played = true
    XCTAssertEqual(space.listeningPoint(for: sound).seconds, 9)
    sound.resume = 3
    XCTAssertEqual(space.listeningPoint(for: sound).seconds, 3)
  }

  private var views: [String: Any] {
    ["Items": [["Id": "demo", "Name": "Books", "Type": "UserView", "CollectionType": "books"]]]
  }

  private func page(_ id: String, played: Bool = true, total: Int = 1) -> [String: Any] {
    let row: [String: Any] = ["Id": id, "Name": id, "Type": "Book", "UserData": ["Played": played]]
    return ["Items": [row], "TotalRecordCount": total]
  }

  private func opened(_ http: ScriptedHTTP, access: CatalogSnapshotAccess? = nil) async throws -> MediaSpace {
    let client = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test"), userID: "reader", username: "Sample"),
      token: "fixture", deviceID: "demo", transport: http)
    return await opened(access: access, service: client)
  }

  func testFailedSecondPageKeepsLastCompleteMembership() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, page("coast", total: 2)), (200, page("fieldwork", total: 2)),
      (200, views), (200, page("signal", total: 2)), (503, [:]),
    ])
    let space = try await opened(http)
    XCTAssertEqual(Set(space.bookLists.finished), ["coast", "fieldwork"])
    await refresh(space)
    XCTAssertTrue(space.finishedFailed)
    XCTAssertEqual(Set(space.bookLists.finished), ["coast", "fieldwork"])
    let requests = await http.requests.filter { $0.url?.lastPathComponent == "Items" }
    let queries = requests.compactMap { $0.url }.map {
      URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }
    XCTAssertEqual(queries.map { $0.first { $0.name == "StartIndex" }?.value }, ["0", "1", "0", "1"])
    for query in queries {
      XCTAssertTrue(query.contains(.init(name: "IsPlayed", value: "true")))
      XCTAssertTrue(query.contains(.init(name: "ParentId", value: "demo")))
    }
  }

  func testWarmReturnReusesPlayedScanAndRelaunchChecksOnce() async throws {
    let access = await newAccess()
    let listing = page("coast")
    let http = ScriptedHTTP([(200, views), (200, listing), (200, views), (200, listing)])
    let first = try await opened(http, access: access)
    XCTAssertTrue(first.isFinishedBook(coast))
    let cold = await http.requests.count
    XCTAssertEqual(cold, 2)
    await first.loadPlaces(access)
    await first.loadFinished()
    let warm = await http.requests.count
    XCTAssertEqual(warm, cold)
    let next = try await opened(http, access: access)
    XCTAssertTrue(next.isFinishedBook(coast))
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/Items") }.count, 2)
    XCTAssertEqual(paths.count, cold * 2)
  }

  func testLibrarySwitchCancelsOldScanAndPrivateActionsRemainAvailable() async throws {
    let access = await newAccess()
    let roots = ["demo", "other"].map {
      ["Id": $0, "Name": $0, "Type": "UserView", "CollectionType": "books"]
    }
    let http = ScriptedHTTP([
      (200, ["Items": roots]), (200, ["Items": []]),
      (200, ["Items": roots]), (200, page(coast.id)), (200, page(fieldwork.id)),
    ])
    let space = try await opened(http, access: access)
    let next = try XCTUnwrap(space.libraries.first { $0.id == "other" })
    await http.holdNext("Items")
    let loading = Task { await refresh(space) }
    try await wait { await http.waiting }
    let save = Task { await space.toggleBook(coast, in: .wanted) }
    try await wait { space.bookLists.wanted == [self.coast.id] }
    space.select(next)
    await space.loadPlaces(access)
    await http.release()
    await loading.value
    await save.value
    XCTAssertEqual(space.bookLists.finished, [fieldwork.id])
    XCTAssertTrue(space.bookLists.wanted.isEmpty)
    let old = try await access.storage.bookLists(in: "demo", access: access)
    XCTAssertTrue(old.finished.isEmpty)
    XCTAssertEqual(old.wanted, [coast.id])
  }

  func testReaderCanResumeCancelledHomeScanWithoutAcceptingItsLateResults() async throws {
    let http = ScriptedHTTP([
      (200, views), (200, ["Items": []]),
      (200, views), (200, page(fieldwork.id)), (200, page(coast.id)),
    ])
    let space = try await opened(http)
    await space.open(refresh: true)
    await http.holdNext("Items")
    let home = Task { await space.loadFinished() }
    try await wait { await http.waiting }
    home.cancel()
    await space.loadFinished()
    await http.release()
    await home.value
    XCTAssertEqual(space.bookLists.finished, [coast.id])
    XCTAssertFalse(space.finishedFailed)
  }

  func testOfflineWriteFailureReportsLocalErrorAndKeepsThePreviousState() async throws {
    let access = await newAccess()
    let space = await offline(access)
    try await access.storage.retire(account: access.account, erase: false)
    await space.toggleBook(coast, in: .finished)
    XCTAssertFalse(space.isFinishedBook(coast))
    XCTAssertEqual(space.notice, "Couldn’t update your reading list on this device.")
  }

  func testRejectedMarkLeavesWantedIntactAndAllowsRetry() async throws {
    let unread = page("coast", played: false)
    let http = ScriptedHTTP([
      (200, views), (200, ["Items": []]), (200, unread), (503, [:]),
      (200, unread), (200, ["Played": true, "LastPlayedDate": "2025-01-01T00:00:00Z"]),
    ])
    let space = try await opened(http)
    let coast = LibraryMedia(id: "coast", title: "Coast", kind: .book, libraryID: "demo")
    await space.toggleBook(coast, in: .wanted)
    await space.toggleBook(coast, in: .finished)
    XCTAssertNotNil(space.notice)
    XCTAssertTrue(space.bookLists.finished.isEmpty)
    XCTAssertNil(space.finishedDate(for: coast))
    XCTAssertEqual(space.bookLists.wanted, ["coast"])

    await space.toggleBook(coast, in: .finished)
    XCTAssertEqual(space.bookLists.finished, ["coast"])
    XCTAssertEqual(space.finishedDate(for: coast), mediaDate("2025-01-01T00:00:00Z"))
    XCTAssertTrue(space.bookLists.wanted.isEmpty)
  }

  private let coast = LibraryMedia(id: "coast", title: "Coast", kind: .book, format: "pdf", libraryID: "demo")
  private let sound = LibraryMedia(id: "sound", title: "Sound", kind: .audioBook, format: "wav", libraryID: "demo")
  private let fieldwork = LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, libraryID: "demo")

  private func newAccess() async -> CatalogSnapshotAccess {
    let storage = LibraryStorage()
    let account = String(repeating: "a", count: 64)
    return CatalogSnapshotAccess(storage: storage, account: account, lease: await storage.lease(account: account))
  }

  private func offline(_ access: CatalogSnapshotAccess) async -> MediaSpace {
    let saved = [coast, sound, fieldwork].map { DownloadedBook(item: $0, bytes: 10, saved: earlier) }
    let downloads = BookDownloads(saved: saved, access: access, service: nil)
    return await opened(access: access, service: OfflineBooksCatalog(downloads: downloads))
  }

  func testLegacyIDsJoinTheOfflineQueueAndSyncOnceWithoutInventingDates() async throws {
    let access = await newAccess()
    let data = Data(#"{"finished":["coast","sound","fieldwork"],"wanted":["coast"]}"#.utf8)
    let old = try JSONDecoder().decode(BookLists.self, from: data)
    _ = try await access.storage.updateBookLists(in: "demo", access: access) { $0 = old }
    let local = await offline(access)
    XCTAssertEqual(local.bookLists.shared?[coast.id]?.pending, .legacy)
    let account = String(repeating: "b", count: 64)
    let otherAccount = CatalogSnapshotAccess(
      storage: access.storage, account: account, lease: await access.storage.lease(account: account))
    let untouched = await opened(access: otherAccount)
    XCTAssertTrue(untouched.bookLists.finished.isEmpty)
    await catalog.played.finish(fieldwork.id, on: earlier)
    await catalog.played.finish(sound.id, on: later)
    await catalog.played.set(sound.id, false)
    let synced = await opened(access: access)
    XCTAssertFalse(synced.finishedFailed)
    XCTAssertEqual(synced.bookLists.finished, [sound.id, fieldwork.id, coast.id])
    XCTAssertEqual(synced.bookLists.wanted, [coast.id])
    let other = await opened()
    XCTAssertEqual(other.bookLists.finished, synced.bookLists.finished)
    XCTAssertTrue(other.bookLists.wanted.isEmpty)
    XCTAssertEqual(other.finishedDate(for: fieldwork), earlier)
    XCTAssertEqual(other.finishedDate(for: sound), later)
    XCTAssertNil(other.finishedDate(for: coast))
    for book in [coast, sound, fieldwork] { await other.toggleBook(book, in: .finished) }
    let restarted = await opened(access: access)
    XCTAssertTrue(restarted.bookLists.finished.isEmpty)
    XCTAssertEqual(restarted.bookLists.wanted, [coast.id])
  }

  func testFailedImportRetriesOnRelaunchAndDoesNotReplayAfterConfirmation() async throws {
    let access = await newAccess()
    _ = try await access.storage.toggleBook(coast, in: .finished, access: access)
    let unread = page(coast.id, played: false)
    let http = ScriptedHTTP([
      (200, views), (200, unread), (503, [:]), (200, ["Items": []]),
      (200, views), (200, unread), (200, ["Played": true]), (503, [:]),
      (200, views), (200, ["Items": []]),
    ])
    let failed = try await opened(http, access: access)
    XCTAssertTrue(failed.finishedFailed)
    XCTAssertEqual(failed.bookLists.shared?[coast.id]?.pending, .legacy)
    let confirmed = try await opened(http, access: access)
    XCTAssertTrue(confirmed.finishedFailed)
    XCTAssertTrue(confirmed.isFinishedBook(coast))
    XCTAssertNil(confirmed.bookLists.shared?[coast.id]?.pending)
    let undone = try await opened(http, access: access)
    XCTAssertFalse(undone.finishedFailed)
    XCTAssertFalse(undone.isFinishedBook(coast))
    let writes = await http.requests.filter { $0.httpMethod == "POST" }
    XCTAssertEqual(writes.count, 2)
  }

  func testUndoBeforeFirstSyncCancelsLegacyUpload() async throws {
    let access = await newAccess()
    _ = try await access.storage.toggleBook(coast, in: .finished, access: access)
    let local = await offline(access)
    await local.toggleBook(coast, in: .finished)
    let http = ScriptedHTTP([(200, views), (200, ["Items": []])])
    let online = try await opened(http, access: access)
    XCTAssertTrue(online.bookLists.finished.isEmpty)
    let methods = await http.requests.map(\.httpMethod)
    XCTAssertEqual(methods, ["GET", "GET"])
  }

  func testUpgradeHonorsRemoteUndoAndPreservesQueuedChangesFromPreviousBuild() async throws {
    let access = await newAccess()
    let data = Data("""
      {"finished":["coast","sound","fieldwork"],"wanted":[],
       "shared":{"coast":{"wasPrivate":true},"sound":{"pending":"AudioBook"},
                 "fieldwork":{"pending":"Book","date":100}}}
      """.utf8)
    let old = try JSONDecoder().decode(BookLists.self, from: data)
    _ = try await access.storage.updateBookLists(in: "demo", access: access) { $0 = old }
    let online = await opened(access: access)
    XCTAssertFalse(online.finishedFailed)
    XCTAssertFalse(online.isFinishedBook(coast))
    let other = await opened()
    XCTAssertEqual(other.bookLists.finished, [fieldwork.id, sound.id])
    XCTAssertEqual(other.finishedDate(for: fieldwork), Date(timeIntervalSinceReferenceDate: 100))
  }

  func testReversingOfflineChangesBeforeSyncLeavesNewerRemoteChangesIntact() async {
    let access = await newAccess()
    await catalog.played.finish(sound.id, on: earlier)
    _ = await opened(access: access)
    let local = await offline(access)
    XCTAssertEqual(local.bookLists.finished, [sound.id])
    await local.toggleBook(coast, in: .finished)
    await local.toggleBook(sound, in: .finished)
    XCTAssertEqual(local.bookLists.finished, [coast.id])
    let reopened = await offline(access)
    await reopened.toggleBook(coast, in: .finished)
    await reopened.toggleBook(sound, in: .finished)
    XCTAssertEqual(reopened.bookLists.finished, [sound.id])

    await catalog.played.finish(coast.id, on: later)
    await catalog.played.set(sound.id, false)
    let synced = await opened(access: access)
    XCTAssertEqual(synced.bookLists.finished, [coast.id])
    XCTAssertEqual(synced.finishedDate(for: coast), later)
    let fresh = await opened()
    XCTAssertEqual(fresh.bookLists.finished, [coast.id])
  }

  func testStaleOfflineSpacesKeepBothFinishesAndWanted() async {
    let access = await newAccess()
    let first = await offline(access)
    let second = await offline(access)
    await first.toggleBook(fieldwork, in: .wanted)
    await first.toggleBook(coast, in: .finished)
    await second.toggleBook(sound, in: .finished)
    let restored = await offline(access)
    XCTAssertEqual(Set(restored.bookLists.finished), [coast.id, sound.id])
    XCTAssertEqual(restored.bookLists.wanted, [fieldwork.id])
    let synced = await opened(access: access)
    XCTAssertEqual(synced.bookLists.wanted, [fieldwork.id])
    let fresh = await opened()
    XCTAssertEqual(Set(fresh.bookLists.finished), [coast.id, sound.id])
  }

  func testRetryAfterFailedPlayedScanDoesNotReplayConfirmedFinishOverRemoteUndo() async throws {
    let access = await newAccess()
    let local = await offline(access)
    await local.toggleBook(coast, in: .finished)
    let http = ScriptedHTTP([
      (200, views), (200, page(coast.id, played: false)),
      (200, ["Played": true, "LastPlayedDate": "2025-01-01T00:00:00Z"]), (503, [:]),
      (200, ["Items": []]),
    ])
    let space = try await opened(http, access: access)
    XCTAssertTrue(space.finishedFailed)
    XCTAssertTrue(space.isFinishedBook(coast))
    await space.loadFinished()
    XCTAssertFalse(space.finishedFailed)
    XCTAssertFalse(space.isFinishedBook(coast))
    let requests = await http.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "GET", "GET"])
    let retry = try XCTUnwrap(requests.last?.url)
    let query = URLComponents(url: retry, resolvingAgainstBaseURL: false)?.queryItems ?? []
    XCTAssertTrue(query.contains(.init(name: "IsPlayed", value: "true")))
  }

  func testMissingOrForbiddenPendingBookDoesNotBlockOtherRemoteFinishes() async throws {
    for status in [200, 403, 404] {
      let access = await newAccess()
      let local = await offline(access)
      await local.toggleBook(coast, in: .finished)
      XCTAssertTrue(local.isFinishedBook(coast))
      let http = ScriptedHTTP([(200, views), (status, ["Items": []]), (200, page(fieldwork.id))])
      let space = try await opened(http, access: access)
      XCTAssertTrue(space.isFinishedBook(fieldwork), "Pending item lookup returned HTTP \(status)")
      let requests = await http.requests
      XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "GET"])
    }
  }

  func testServerScanAcknowledgesLostWriteResponseBeforeRemoteUndo() async throws {
    let access = await newAccess()
    let local = await offline(access)
    await local.toggleBook(coast, in: .finished)
    let http = ScriptedHTTP([
      (200, views), (200, page(coast.id, played: false)), (503, [:]), (200, page(coast.id)),
      (200, views), (200, ["Items": []]),
    ])
    let space = try await opened(http, access: access)
    XCTAssertFalse(space.finishedFailed)
    XCTAssertTrue(space.isFinishedBook(coast))
    await refresh(space)
    XCTAssertFalse(space.finishedFailed)
    XCTAssertFalse(space.isFinishedBook(coast))
    let requests = await http.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "GET", "GET", "GET"])
  }
}
