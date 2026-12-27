import XCTest

@testable import JukeboxCore

@MainActor final class BookCompletionTransportTests: XCTestCase {
  private let library = MediaLibrary(id: "shelf", title: "Books", section: .books)
  private let prior = "2025-01-01T00:00:00.5000000Z"

  private func client(_ http: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://fixture.test/base"), userID: "listener", username: "Invented"),
      token: "ephemeral-secret", deviceID: "fixture", transport: http)
  }

  private func item(_ kind: LibraryMedia.Kind) -> LibraryMedia {
    LibraryMedia(id: "a", title: "Coast", kind: kind, libraryID: library.id)
  }

  private func page(_ kind: LibraryMedia.Kind, played: Bool) -> [String: Any] {
    let user: [String: Any] = [
      "Played": played, "LastPlayedDate": prior, "PlaybackPositionTicks": 42,
      "PlayCount": 3, "IsFavorite": true,
    ]
    let row: [String: Any] = ["Id": "a", "Type": kind.rawValue, "UserData": user]
    return ["Items": [row]]
  }

  private func update(_ http: ScriptedHTTP, kind: LibraryMedia.Kind) async throws -> [String: Any] {
    let requests = await http.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["GET", "POST"])
    let url = try XCTUnwrap(requests.first?.url)
    XCTAssertEqual(url.path, "/base/Items")
    let args = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    for (name, value) in [
      "ParentId": library.id, "Ids": "a", "IncludeItemTypes": kind.rawValue,
      "UserId": "listener", "EnableUserData": "true", "EnableImages": "false",
    ] {
      XCTAssertTrue(args.contains(.init(name: name, value: value)), name)
    }
    XCTAssertFalse(args.contains { $0.name == "Fields" })
    let write = try XCTUnwrap(requests.last)
    XCTAssertEqual(write.url?.path, "/base/UserItems/a/UserData")
    XCTAssertEqual(write.url?.query, "UserId=listener")
    XCTAssertEqual(write.value(forHTTPHeaderField: "Content-Type"), "application/json")
    let data = try XCTUnwrap(write.httpBody)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  func testNewPrintCompletionStampsNowAndRepeatedMarkKeepsServerDate() async throws {
    let unread = try JSONSerialization.data(withJSONObject: page(.book, played: false))
    let http = ScriptedHTTP { request in
      HTTPReply(data: request.httpBody ?? unread, status: 200)
    }
    let before = Date.now.addingTimeInterval(-1)
    let date = try await client(http).setBookFinished(item(.book), in: library, value: true)
    let body = try await update(http, kind: .book)
    XCTAssertEqual(Set(body.keys), ["Played", "LastPlayedDate"])
    XCTAssertEqual(body["Played"] as? Bool, true)
    let sent = try XCTUnwrap(mediaDate(body["LastPlayedDate"] as? String))
    XCTAssertGreaterThanOrEqual(sent, before)
    XCTAssertLessThanOrEqual(sent, .now)
    XCTAssertEqual(date, sent)

    let alreadyFinished = ScriptedHTTP([(200, page(.book, played: true))])
    let existing = try await client(alreadyFinished).setBookFinished(item(.book), in: library, value: true)
    XCTAssertEqual(existing, mediaDate(prior))
    let paths = await alreadyFinished.paths
    XCTAssertEqual(paths, ["/base/Items"])
  }

  func testAudiobookCompletionAndBothUndosWriteOnlyPlayed() async throws {
    let cases: [(LibraryMedia.Kind, Bool)] = [(.audioBook, true), (.audioBook, false), (.book, false)]
    for (kind, value) in cases {
      let http = ScriptedHTTP([
        (200, page(kind, played: !value)), (200, ["Played": value, "LastPlayedDate": prior]),
      ])
      let result = try await client(http).setBookFinished(item(kind), in: library, value: value)
      XCTAssertEqual(result, value ? mediaDate(prior) : nil)
      let body = try await update(http, kind: kind)
      XCTAssertEqual(Array(body.keys), ["Played"])
      XCTAssertEqual(body["Played"] as? Bool, value)
    }
    let undated = ScriptedHTTP([(200, page(.audioBook, played: false)), (200, ["Played": true])])
    let result = try await client(undated).setBookFinished(item(.audioBook), in: library, value: true)
    XCTAssertNil(result)
  }

  func testOldIDsResolveEitherBookKindAndNeverStampTheImportDate() async throws {
    for kind in [LibraryMedia.Kind.book, .audioBook] {
      let http = ScriptedHTTP([
        (200, page(kind, played: false)), (200, ["Played": true, "LastPlayedDate": prior]),
      ])
      let date = try await client(http).setBookFinished(id: "a", kind: nil, in: library, value: true, at: nil)
      XCTAssertEqual(date, mediaDate(prior))
      let requests = await http.requests
      XCTAssertEqual(requests.map(\.httpMethod), ["GET", "POST"])
      let url = try XCTUnwrap(requests.first?.url)
      let args = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
      XCTAssertTrue(args.contains(.init(name: "ParentId", value: library.id)))
      XCTAssertTrue(args.contains(.init(name: "Ids", value: "a")))
      let body = try XCTUnwrap(requests.last?.httpBody)
      XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: body), ["Played": true])
    }
  }

  func testCancellationDuringMembershipCheckPreventsWrite() async throws {
    let unread = try JSONSerialization.data(withJSONObject: page(.book, played: false))
    let http = ScriptedHTTP { _ in
      withUnsafeCurrentTask { $0?.cancel() }
      return HTTPReply(data: unread, status: 200)
    }
    let service = try client(http)
    let task = Task { try await service.setBookFinished(item(.book), in: library, value: true) }
    do {
      _ = try await task.value
      XCTFail("Completed a cancelled request")
    } catch is CancellationError {}
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/Items"])
  }

  func testMissingOrContradictoryConfirmationFailsWithoutFallback() async throws {
    let cases: [(Bool, [String: Any])] = [
      (true, [:]), (true, ["Played": false]), (true, ["Played": true, "LastPlayedDate": "unknown"]),
      (false, [:]), (false, ["Played": true]),
    ]
    for (value, reply) in cases {
      let http = ScriptedHTTP([(200, page(.book, played: !value)), (200, reply)])
      do {
        _ = try await client(http).setBookFinished(item(.book), in: library, value: value)
        XCTFail("Accepted an unconfirmed update: \(reply)")
      } catch ClientError.invalidResponse {}
      let paths = await http.paths
      XCTAssertEqual(paths, ["/base/Items", "/base/UserItems/a/UserData"])
    }
  }

  func testInvalidScopeAndMismatchedMembershipCannotWrite() async throws {
    let http = ScriptedHTTP([])
    let service = try client(http)
    let movies = MediaLibrary(id: library.id, title: "Films", section: .movies)
    let other = MediaLibrary(id: "other", title: "Other", section: .books)
    for (book, root) in [(item(.movie), movies), (item(.book), movies), (item(.audioBook), other)] {
      do {
        _ = try await service.setBookFinished(book, in: root, value: true)
        XCTFail("Accepted a non-book or mismatched library")
      } catch ClientError.forbidden {}
    }
    for kind in [LibraryMedia.Kind.book, .audioBook] {
      do {
        try await service.setMediaMark(.played, item: item(kind), in: library, value: true)
        XCTFail("Accepted a generic played operation for a book")
      } catch ClientError.forbidden {}
    }
    let paths = await http.paths
    XCTAssertTrue(paths.isEmpty)

    let pages: [[String: Any]] = [
      ["Items": []], ["Items": [["Id": "b", "Type": "Book"]]], page(.audioBook, played: false),
    ]
    for response in pages {
      let transport = ScriptedHTTP([(200, response)])
      do {
        _ = try await client(transport).setBookFinished(item(.book), in: library, value: true)
        XCTFail("Accepted missing or mismatched membership")
      } catch ClientError.forbidden, ClientError.invalidResponse {}
      let paths = await transport.paths
      XCTAssertEqual(paths, ["/base/Items"])
    }
  }
}
