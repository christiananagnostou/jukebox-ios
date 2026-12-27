import XCTest

@testable import JukeboxCore

@MainActor final class ReadingFilesTests: XCTestCase, StoreTestSupport {
  private var item = LibraryMedia(id: "coast", title: "On distant shores", kind: .book,
    format: "pdf", sourceID: "original", libraryID: "demo", revision: "v1")
  private let files = ReadingFiles()
  private var fetches = 0

  private func fetch() throws -> URL {
    fetches += 1
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data("Draft \(fetches)".utf8).write(to: url)
    return url
  }

  func testReopeningUsesOneFetchWithoutDeletingAnOpenDocument() async throws {
    var first: ReadingFile? = try await files.open(item) { try self.fetch() }
    let url = try XCTUnwrap(first?.url)
    let reopened = try await files.open(item) { try self.fetch() }
    XCTAssertTrue(first === reopened)
    XCTAssertEqual(fetches, 1)
    files.invalidate()
    first = nil
    XCTAssertEqual(try Data(contentsOf: url), Data("Draft 1".utf8))
    let next = try await files.open(item) { try self.fetch() }
    XCTAssertNotEqual(next.url, reopened.url)
    XCTAssertEqual(fetches, 2)
  }

  func testChangesAndUnknownRevisionsNeverServeOldBytes() async throws {
    let first = try await files.open(item) { try self.fetch() }
    files.discard(first.url)
    _ = try await files.open(item) { try self.fetch() }
    item.sourceID = "new-source"
    _ = try await files.open(item) { try self.fetch() }
    item.libraryID = "other"
    _ = try await files.open(item) { try self.fetch() }
    item.revision = "v2"
    _ = try await files.open(item) { try self.fetch() }
    item.revision = nil
    _ = try await files.open(item) { try self.fetch() }
    _ = try await files.open(item) { try self.fetch() }
    XCTAssertEqual(fetches, 7)
  }

  func testRetryAfterFailureAndPermissionRevocation() async throws {
    do {
      _ = try await files.open(item) { throw ClientError.unavailable }
      XCTFail("Expected a fetch failure")
    } catch ClientError.unavailable {}
    let file = try await files.open(item) { try self.fetch() }
    item.canDownload = false
    do {
      _ = try await files.open(item) { try self.fetch() }
      XCTFail("Lost permission should prevent a warm read")
    } catch ClientError.forbidden {}
    item.canDownload = true
    let reopened = try await files.open(item) { try self.fetch() }
    XCTAssertNotEqual(file.url, reopened.url)
    XCTAssertEqual(fetches, 2)
  }

  func testConcurrentOpenIsSharedAndInvalidationRejectsLateBytes() async throws {
    item.revision = nil
    let gate = controlledSleep()
    let first = Task {
      try await files.open(item) {
        await gate.hold()
        return try self.fetch()
      }
    }
    try await wait { await gate.calls == 1 }
    var entered = false
    let second = Task {
      entered = true
      return try await files.open(item) { try self.fetch() }
    }
    try await wait { entered }
    await gate.releaseAll()
    let a = try await first.value
    let b = try await second.value
    XCTAssertTrue(a === b)
    XCTAssertEqual(fetches, 1)
    files.invalidate()
    var abandoned: URL?
    do {
      _ = try await files.open(item) {
        let url = try self.fetch()
        abandoned = url
        self.files.invalidate()
        return url
      }
      XCTFail("A library switch must discard pending files")
    } catch is CancellationError {}
    let path = try XCTUnwrap(abandoned?.path)
    XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    _ = try await files.open(item) { try self.fetch() }
    XCTAssertEqual(fetches, 3)
  }
}
