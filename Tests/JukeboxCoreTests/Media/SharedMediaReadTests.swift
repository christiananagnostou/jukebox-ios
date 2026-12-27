import XCTest

@testable import JukeboxCore

@MainActor final class SharedMediaReadTests: XCTestCase, StoreTestSupport {
  func testLeavingTheOriginalScreenKeepsAJoinedPageReadAlive() async throws {
    let gate = ControlledSleep()
    let page = ScannedPage(rotation: 0, paragraphs: ["A sheltered bay."])
    let work = Task {
      await gate.hold()
      try Task.checkCancellation()
      return page
    }
    let read = SharedMediaRead(work)
    let first = Task { await read.result() }
    try await wait { await gate.calls == 1 }
    XCTAssertTrue(read.join())
    first.cancel()
    let second = Task { await read.result() }
    await gate.retire()
    _ = await first.value
    let retained = try await second.value.get()
    XCTAssertEqual(retained, page)
    XCTAssertFalse(work.isCancelled)
  }

  func testLastCancellationRejectsNewJoinsEvenIfDecoderHasNotReturned() async throws {
    let gate = ControlledSleep()
    let work = Task {
      await gate.hold()
      try Task.checkCancellation()
    }
    let read = SharedMediaRead(work)
    let first = Task { await read.result() }
    XCTAssertTrue(read.join())
    let last = Task { await read.result() }
    try await wait { await gate.calls == 1 }
    first.cancel()
    last.cancel()
    try await wait { work.isCancelled }
    XCTAssertFalse(read.join())
    await gate.retire()
    for reader in [first, last] {
      guard case .failure(let error) = await reader.value else {
        XCTFail("A cancelled read returned a result")
        continue
      }
      XCTAssertTrue(error is CancellationError)
    }
  }
}
