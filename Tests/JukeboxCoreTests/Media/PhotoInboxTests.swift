import XCTest

@testable import JukeboxCore

private actor InboxHTTP: HTTPTransport, FileTransport {
  var replies: [HTTPReply]
  private(set) var requests: [URLRequest] = []
  private(set) var files: [URL] = []

  init(_ replies: [HTTPReply]) { self.replies = replies }

  func send(_ request: URLRequest) async throws -> HTTPReply {
    try await send(request, file: nil)
  }

  func send(_ request: URLRequest, file: URL?) async throws -> HTTPReply {
    requests.append(request)
    if let file { files.append(file) }
    guard !replies.isEmpty else { throw ClientError.invalidResponse }
    return replies.removeFirst()
  }
}

@MainActor final class PhotoInboxTests: XCTestCase {
  private let root = MediaLibrary(id: "camera", title: "Camera roll", section: .photos)
  private var coast: MediaFolder {
    MediaFolder(id: "coast", name: "Coast", parentID: "trip", library: root)
  }

  private func client(_ http: InboxHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://fixture.invalid/base"), userID: "user", username: "Demo"),
      token: "demo-only", deviceID: "sample", transport: http)
  }

  private func target(_ folder: String, library: String = "camera") throws -> HTTPReply {
    HTTPReply(data: try JSONSerialization.data(withJSONObject: [
      "version": 1, "library": library, "folder": folder, "maxBytes": 64,
    ]), status: 200)
  }

  private func file() throws -> URL {
    let directory = temporaryFixtureURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let photo = directory.appending(component: "Souvenir.png")
    try Data("sample".utf8).write(to: photo)
    return photo
  }

  func testStockServerCanUseFilesAndAnUnwritableFolderCannotSilentlyRedirect() async throws {
    let http = InboxHTTP([
      HTTPReply(data: Data(), status: 404), HTTPReply(data: Data(), status: 403),
      try target("camera"), try target("coast", library: "other"),
    ])
    let service = try client(http)
    let absent = try await service.photoInbox(in: [root], folder: nil)
    XCTAssertNil(absent)
    for _ in 0..<3 {
      do {
        _ = try await service.photoInbox(in: [root], folder: coast)
        XCTFail("Only the requested folder in this library is acceptable")
      } catch is PhotoInbox.Failure {}
    }
    let files = await http.files
    XCTAssertTrue(files.isEmpty)
  }

  func testSavedFilesFolderIsOnlyForFreshUnscopedImports() async throws {
    let account = await access(LibraryStorage())
    let preference = try XCTUnwrap(PickedFolder.Preference(access: account, folder: nil, retrying: false))
    let saved = temporaryFixtureURL()
    try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: false)
    try await preference.save(PickedFolder(saved))

    for folder in [coast, MediaFolder.root(root)] {
      XCTAssertNil(PickedFolder.Preference(access: account, folder: folder, retrying: false))
    }
    XCTAssertNil(PickedFolder.Preference(access: account, folder: nil, retrying: true))
    XCTAssertNil(PickedFolder.Preference(access: nil, folder: nil, retrying: false))

    let restored = try await preference.restore()
    XCTAssertEqual(restored?.url.resolvingSymlinksInPath().path, saved.resolvingSymlinksInPath().path)
    try await preference.save(nil)
    let forgotten = try await preference.restore()
    XCTAssertNil(forgotten)
  }

  func testFolderUploadUsesTheSignedInOriginAndTheExactItem() async throws {
    let http = InboxHTTP([
      try target("coast"), HTTPReply(data: Data("stored".utf8), status: 201),
      HTTPReply(data: Data("duplicate".utf8), status: 200),
    ])
    let resolved = try await client(http).photoInbox(in: [root], folder: coast)
    let inbox = try XCTUnwrap(resolved)
    XCTAssertEqual(inbox.folder, coast)
    let photo = try file()
    let first = try await inbox.upload(photo)
    let retry = try await inbox.upload(photo)
    XCTAssertEqual(first, .copied)
    XCTAssertEqual(retry, .duplicate)
    let requests = await http.requests
    let files = await http.files
    XCTAssertEqual(files, [photo, photo])
    XCTAssertEqual(requests.first?.url?.path, "/base/jukebox-photos/v1/target/camera/coast")
    let post = try XCTUnwrap(requests.last)
    XCTAssertEqual(post.url?.absoluteString, "https://fixture.invalid/base/jukebox-photos/v1/items/camera/coast")
    XCTAssertEqual(post.httpMethod, "POST")
    XCTAssertNil(post.httpBody)
    XCTAssertTrue(post.value(forHTTPHeaderField: "Authorization")?.contains("demo-only") == true)
    XCTAssertEqual(post.value(forHTTPHeaderField: "X-Jukebox-Filename"),
      Data(photo.lastPathComponent.utf8).base64EncodedString())
  }

  func testInboxDiscoveryDistinguishesMissingAccessAndChangedFolderThenRetries() async throws {
    let failures: [(Int, PhotoInbox.Failure)] = [
      (401, .signIn), (403, .permission), (409, .changed), (502, .configuration), (503, .unavailable),
    ]
    let replies = failures.map { HTTPReply(data: Data(), status: $0.0) }
    let http = InboxHTTP(replies + [try target("coast")])
    let service = try client(http)
    for (_, expected) in failures {
      do {
        _ = try await service.photoInbox(in: [root], folder: coast)
        XCTFail("Failed checks must not authorize a different destination")
      } catch let failure as PhotoInbox.Failure { XCTAssertEqual(failure, expected) }
    }
    let resolved = try await service.photoInbox(in: [root], folder: coast)
    XCTAssertEqual(resolved?.folder, coast)
    let requests = await http.requests
    XCTAssertEqual(requests.count, failures.count + 1)
    XCTAssertTrue(requests.allSatisfy {
      $0.httpMethod == "GET" && $0.url?.path == "/base/jukebox-photos/v1/target/camera/coast"
    })
    let files = await http.files
    XCTAssertTrue(files.isEmpty)
  }

  func testInboxRevokedDuringUploadRequiresTheSameFolderOnRetry() async throws {
    let http = InboxHTTP([
      try target("coast"), HTTPReply(data: Data(), status: 403),
      try target("camera"), try target("coast"), HTTPReply(data: Data("stored".utf8), status: 201),
    ])
    let service = try client(http)
    let photo = try file()
    let resolved = try await service.photoInbox(in: [root], folder: coast)
    let first = try XCTUnwrap(resolved)
    do {
      _ = try await first.upload(photo)
      XCTFail("A rejected write cannot be acknowledged")
    } catch let failure as PhotoInbox.Failure { XCTAssertEqual(failure, .permission) }
    do {
      _ = try await service.photoInbox(in: [root], folder: coast)
      XCTFail("A retry cannot silently switch to the default library")
    } catch let failure as PhotoInbox.Failure { XCTAssertEqual(failure, .changed) }
    let retried = try await service.photoInbox(in: [root], folder: coast)
    let inbox = try XCTUnwrap(retried)
    let copied = try await inbox.upload(photo)
    XCTAssertEqual(copied, .copied)
    let requests = await http.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["GET", "POST", "GET", "GET", "POST"])
    XCTAssertTrue(requests.allSatisfy { $0.url?.path.hasSuffix("/camera/coast") == true })
    let files = await http.files
    XCTAssertEqual(files, [photo, photo])
  }

  func testDefaultResolvesOnlyToARootAndRejectsUnconfirmedUploads() async throws {
    let http = InboxHTTP([
      try target("camera"), HTTPReply(data: Data("<html>".utf8), status: 200),
      HTTPReply(data: Data(), status: 307), HTTPReply(data: Data(), status: 507),
    ])
    let resolved = try await client(http).photoInbox(in: [root], folder: nil)
    let inbox = try XCTUnwrap(resolved)
    XCTAssertEqual(inbox.folder, .root(root))
    let photo = try file()
    for expected in [PhotoInbox.Failure.unavailable, .unavailable, .full] {
      do {
        _ = try await inbox.upload(photo)
        XCTFail("Missing upload acknowledgement")
      } catch let error as PhotoInbox.Failure { XCTAssertEqual(error, expected) }
    }
    try Data(count: 65).write(to: photo)
    do {
      _ = try await inbox.upload(photo)
      XCTFail("Oversized file sent")
    } catch let error as PhotoInbox.Failure { XCTAssertEqual(error, .tooLarge) }
    let files = await http.files
    XCTAssertEqual(files.count, 3)
  }
}
