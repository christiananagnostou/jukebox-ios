import XCTest

@testable import JukeboxCore

@MainActor final class UserViewsTests: XCTestCase {
  private let views = [
    ["Type": "CollectionFolder", "CollectionType": "music", "Id": "music", "Name": "Music"],
    ["Type": "UserView", "CollectionType": "books", "Id": "books", "Name": "Books"],
    ["Type": "CollectionFolder", "CollectionType": "homevideos", "Id": "pics", "Name": "Photos"],
    ["Type": "UserView", "CollectionType": "movies", "Id": "films", "Name": "Films"],
  ]

  private func client(_ http: ScriptedHTTP, user: String = "listener") throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://fixture.test/base"), userID: user, username: "Invented"),
      token: "invented-token", deviceID: "test", transport: http)
  }

  private func holding(_ http: ScriptedHTTP) async throws -> JellyfinClient {
    await http.holdNext("UserViews")
    addTeardownBlock { await http.release() }
    return try client(http)
  }

  #if DEBUG
    func testOverlappingCollectionsShareOnlyTheActiveRequest() async throws {
      let http = ScriptedHTTP([(200, ["Items": views]), (200, ["Items": []])])
      let api = try await holding(http)
      let music = Task { try await api.musicLibraries() }
      try await waitForCatalogHold(attempts: 200) { await http.waiting }
      let again = Task { try await api.musicLibraries() }
      let books = Task { try await api.mediaLibraries(for: .books) }
      let photos = Task { try await api.mediaLibraries(for: .photos) }
      let films = Task { try await api.mediaLibraries(for: .movies) }
      try await waitForCatalogHold(attempts: 200) { await api.pendingViewReaders == 5 }
      await http.release()
      let first = try await music.value
      let second = try await again.value
      XCTAssertEqual(first.map(\.id), ["music"])
      XCTAssertEqual(second, first)
      for (read, id) in [(books, "books"), (photos, "pics"), (films, "films")] {
        let roots = try await read.value
        XCTAssertEqual(roots.map(\.id), [id])
      }
      let requests = await http.requests
      XCTAssertEqual(requests.map { $0.url?.path }, ["/base/UserViews"])
      let request = try XCTUnwrap(requests.first)
      XCTAssertEqual(request.httpMethod, "GET")
      XCTAssertEqual(query(request), ["UserId": "listener", "IncludeExternalContent": "false"])
      let next = try await api.mediaLibraries(for: .books)
      XCTAssertTrue(next.isEmpty, "Later discovery must observe the removed library")
      let count = await http.requests.count
      XCTAssertEqual(count, 2)
    }

    func testExplicitRefreshRetiresOnlyItsSectionAndStartsANewGeneration() async throws {
      var changed = views[1]
      changed["Id"] = "new"
      let http = ScriptedHTTP([
        (200, ["Items": views]), (200, ["Items": [changed]]), (200, ["Items": []]),
      ])
      let api = try await holding(http)
      let stale = Task { try await api.mediaLibraries(for: .books) }
      try await waitForCatalogHold(attempts: 200) { await http.waiting }
      let other = Task { try await api.mediaLibraries(for: .photos) }
      try await waitForCatalogHold(attempts: 200) { await api.pendingViewReaders == 2 }
      let space = MediaSpace(section: .books, service: api)
      let refresh = Task { await space.open(refresh: true) }
      try await waitForCatalogHold(attempts: 200) { await http.requests.count == 2 }
      await refresh.value
      XCTAssertEqual(space.selected?.id, "new")
      let next = Task { try await api.mediaLibraries(for: .movies) }
      try await waitForCatalogHold(attempts: 200) { await http.requests.count == 3 }
      await http.release()
      do {
        _ = try await stale.value
        XCTFail("The older response must not restore the previous Books library")
      } catch is CancellationError {}
      let photos = try await other.value
      let movies = try await next.value
      XCTAssertEqual(photos.map(\.id), ["pics"])
      XCTAssertTrue(movies.isEmpty)
    }

    func testCancellationLeavesOtherReadersAndDenialsReachEveryReader() async throws {
      for status in [200, 403] {
        let http = ScriptedHTTP([(status, ["Items": views])])
        let api = try await holding(http)
        let first = Task { try await api.mediaLibraries(for: .books) }
        try await waitForCatalogHold(attempts: 200) { await http.waiting }
        let second = Task { try await api.mediaLibraries(for: .photos) }
        try await waitForCatalogHold(attempts: 200) { await api.pendingViewReaders == 2 }
        if status == 200 { first.cancel() }
        await http.release()
        if status == 200 {
          do {
            _ = try await first.value
            XCTFail("A cancelled consumer accepted the shared response")
          } catch is CancellationError {}
          let roots = try await second.value
          XCTAssertEqual(roots.map(\.id), ["pics"])
        } else {
          for read in [first, second] {
            do {
              _ = try await read.value
              XCTFail("A denied request supplied libraries")
            } catch { XCTAssertEqual(error as? ClientError, .forbidden) }
          }
        }
        let count = await http.requests.count
        XCTAssertEqual(count, 1)
      }
    }
  #endif

  func testCancelledLastReaderCannotAnswerAReplacement() async throws {
    let http = ScriptedHTTP([(200, ["Items": views]), (200, ["Items": []])])
    let api = try await holding(http)
    let old = Task { try await api.mediaLibraries(for: .books) }
    try await waitForCatalogHold(attempts: 200) { await http.waiting }
    old.cancel()
    let replacement = Task { try await api.mediaLibraries(for: .books) }
    try await waitForCatalogHold(attempts: 200) { await http.requests.count == 2 }
    await http.release()
    let fresh = try await replacement.value
    XCTAssertTrue(fresh.isEmpty)
    do {
      _ = try await old.value
      XCTFail("A cancelled request returned an obsolete library")
    } catch is CancellationError {}
  }

  func testClientsNeverShareUserViewsAcrossAccounts() async throws {
    let http = ScriptedHTTP([(200, ["Items": views]), (200, ["Items": []])])
    let first = try await holding(http)
    let second = try client(http, user: "other")
    let old = Task { try await first.mediaLibraries(for: .books) }
    try await waitForCatalogHold(attempts: 200) { await http.waiting }
    let current = Task { try await second.mediaLibraries(for: .books) }
    try await waitForCatalogHold(attempts: 200) { await http.requests.count == 2 }
    await http.release()
    let before = try await old.value
    let after = try await current.value
    XCTAssertEqual(before.map(\.id), ["books"])
    XCTAssertTrue(after.isEmpty)
    let users = await http.requests.compactMap { query($0)["UserId"] }
    XCTAssertEqual(users, ["listener", "other"])
  }

  func testCurrentDenialDropsMusicPermissionAndCannotStartAnItemRead() async throws {
    for status in [401, 403] {
      let http = ScriptedHTTP([(200, ["Items": views]), (status, [:]), (200, ["Items": []])])
      let api = try client(http)
      let roots = try await api.musicLibraries()
      XCTAssertEqual(roots.map(\.id), ["music"])
      do {
        _ = try await api.musicLibraries(refresh: true)
        XCTFail("A denied refresh supplied roots")
      } catch let error as ClientError {
        XCTAssertEqual(error, status == 401 ? .unauthorized : .forbidden)
      }
      do {
        _ = try await api.catalogPage(CatalogQuery(library: "music"))
        XCTFail("A previously allowed folder was used after denial")
      } catch ClientError.forbidden {}
      let paths = await http.requests.compactMap { $0.url?.lastPathComponent }
      XCTAssertEqual(paths, Array(repeating: "UserViews", count: 3))
    }
  }

  func testRootLimitAndDuplicateChecksApplyToTheRequestedProjection() async throws {
    let repeated = [views[1], views[1], views[0]]
    let oversized = Array(repeating: views[1], count: 129)
    let http = ScriptedHTTP([
      (200, ["Items": repeated]), (200, ["Items": repeated]), (200, ["Items": oversized]),
    ])
    let api = try client(http)
    let music = try await api.musicLibraries()
    XCTAssertEqual(music.map(\.id), ["music"])
    for section in [MediaSection.books, .movies] {
      do {
        _ = try await api.mediaLibraries(for: section)
        XCTFail("Invalid library listing accepted")
      } catch { XCTAssertEqual(error as? ClientError, .invalidResponse) }
    }
  }
}
