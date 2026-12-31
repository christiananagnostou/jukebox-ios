import Synchronization
import XCTest

@testable import JukeboxCore

@MainActor final class QueryCacheTests: XCTestCase, StoreTestSupport {
  private typealias Cache = QueryCache<String, Int>

  func testCatalogReadsBoundOutstandingWorkAndReturnSourceOrder() async throws {
    try await checkCatalogReads(cancel: false)
  }

  func testCancellingCatalogReadsStopsBeforeQueuedInputs() async throws {
    try await checkCatalogReads(cancel: true)
  }

  private func checkCatalogReads(cancel: Bool) async throws {
    let entered = Mutex<[Int]>([])
    let gates = (0..<9).map { _ in AsyncStream<Void>.makeStream() }
    defer { gates.forEach { $0.continuation.finish() } }
    let read = Task {
      try await CatalogReads.map(Array(gates.indices)) { index in
        entered.withLock { $0.append(index) }
        for await _ in gates[index].stream { break }
        return index
      }
    }
    try await wait { entered.withLock { $0.count >= 4 } }
    XCTAssertEqual(entered.withLock { $0.sorted() }, [0, 1, 2, 3])
    if cancel {
      read.cancel()
      do {
        _ = try await read.value
        XCTFail("Cancelled batch returned a page")
      } catch is CancellationError {}
      XCTAssertEqual(entered.withLock { $0.sorted() }, [0, 1, 2, 3])
      return
    }
    for i in 3...7 {
      gates[i].continuation.finish()
      try await wait { entered.withLock { $0.count >= i + 2 } }
      XCTAssertEqual(entered.withLock { $0.count }, i + 2)
    }
    gates.forEach { $0.continuation.finish() }
    let results = try await read.value
    XCTAssertEqual(results, Array(0..<9))
  }

  func testFreshnessRetentionAndExplicitRetryUseVerificationTime() async throws {
    let clock = Mutex(ContinuousClock.now)
    let cache = Cache(now: { clock.withLock { $0 } })
    let first = try await cache.read("one") {
      clock.withLock { $0 += .seconds(30) }
      return 12
    }
    XCTAssertEqual(first, 12)
    clock.withLock { $0 += .seconds(59) }
    let fresh = try await cache.read("one") { 15 }
    XCTAssertEqual(fresh, 12)
    clock.withLock { $0 += .seconds(1) }
    do {
      _ = try await cache.read("one") { throw ClientError.unavailable }
      XCTFail("A stale read must revalidate")
    } catch ClientError.unavailable {}
    XCTAssertEqual(cache.cached("one"), 12)
    clock.withLock { $0 += .seconds(240) }
    XCTAssertNil(cache.cached("one"))
    let second = try await cache.read("one") { 21 }
    let reload = try await cache.read("one", policy: .reload) { 30 }
    XCTAssertEqual([second, reload, cache.cached("one")], [21, 30, 30])
  }

  func testRecencyCapacityAndOwnersStayIndependent() async throws {
    let cache = Cache(capacity: 2)
    let other = Cache()
    _ = try await cache.read("one") { 1 }
    _ = try await cache.read("two") { 2 }
    _ = try await other.read("one") { 8 }
    XCTAssertEqual(cache.cached("one"), 1)
    _ = try await cache.read("three") { 3 }
    XCTAssertNil(cache.cached("two"))
    XCTAssertEqual(cache.cached("one"), 1)
    cache.clear()
    XCTAssertNil(cache.cached("one"))
    XCTAssertEqual(other.cached("one"), 8)
  }

  func testRefreshOvertakesAnUncooperativeEarlierRead() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    let earlier = Task { try await cache.read("a") { await gate.hold(); return 1 } }
    try await wait { await gate.calls == 1 }
    let current = try await cache.read("a", policy: .reload) { 2 }
    await gate.retire()
    let passive = try await earlier.value
    XCTAssertEqual(passive, 2)
    XCTAssertEqual(current, 2)
    XCTAssertEqual(cache.cached("a"), 2)
  }

  func testSoftInvalidationLetsExistingReadersFinishWithoutReseeding() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    let old = Task { try await cache.read("a") { await gate.hold(); return 1 } }
    try await wait { await gate.calls == 1 }
    cache.invalidate()
    let new = try await cache.read("a") { 2 }
    await gate.retire()
    let previous = try await old.value
    XCTAssertEqual(previous, 1)
    XCTAssertEqual(new, 2)
    XCTAssertEqual(cache.cached("a"), 2)
  }

  func testClearDropsAllGenerationsAndTheSameKeyCanImmediatelyRestart() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    let old = Task { try await cache.read("a") { await gate.hold(); return 1 } }
    try await wait { await gate.calls == 1 }
    cache.invalidate()
    let current = Task { try await cache.read("a") { await gate.hold(); return 2 } }
    try await wait { await gate.calls == 2 }
    cache.clear()
    let fresh = try await cache.read("a") { 3 }
    await gate.retire()
    for task in [old, current] {
      do {
        _ = try await task.value
        XCTFail("Retired scope completed")
      } catch is CancellationError {}
    }
    XCTAssertEqual(fresh, 3)
    XCTAssertEqual(cache.cached("a"), 3)
  }

  func testConcurrentPolicyJoinsOnceAndDoesNotRetainResults() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    let readers = (0..<100).map { _ in
      Task { try await cache.read("a", policy: .concurrent) { await gate.hold(); return 42 } }
    }
    try await wait { cache.pendingReaderCount == 100 }
    try await wait { await gate.calls == 1 }
    let direct = try await cache.read("a", policy: .direct) { 41 }
    XCTAssertEqual(direct, 41)
    for task in readers.prefix(99) { task.cancel() }
    try await wait { cache.pendingReaderCount == 1 }
    XCTAssertFalse(cache.pendingRead("a").producer?.isCancelled ?? true)
    await gate.retire()
    for (index, reader) in readers.enumerated() {
      do {
        let value = try await reader.value
        XCTAssertEqual(index, 99)
        XCTAssertEqual(value, 42)
      } catch is CancellationError { XCTAssertLessThan(index, 99) }
    }
    let count = await gate.calls
    XCTAssertEqual(count, 1)
    XCTAssertNil(cache.cached("a"))
    XCTAssertEqual(cache.pendingReaderCount, 0)
  }

  func testAllObserversReceiveDenialAndWarmEntriesAreRemoved() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    _ = try await cache.read("a") { 0 }
    let readers = (0..<2).map { _ in
      Task {
        try await cache.read("b") {
          await gate.hold()
          throw ClientError.forbidden
        }
      }
    }
    try await wait { cache.pendingReaderCount == 2 }
    try await wait { await gate.calls == 1 }
    await gate.retire()
    for task in readers {
      do {
        _ = try await task.value
        XCTFail("Denial returned a result")
      } catch ClientError.forbidden {}
    }
    XCTAssertNil(cache.cached("a"))
    XCTAssertNil(cache.cached("b"))
    XCTAssertEqual(cache.pendingReaderCount, 0)
  }

  func testRemovingOneLibraryStopsItsReadersButLeavesOtherKeysAlone() async throws {
    let cache = Cache()
    let gate = controlledSleep()
    let removed = Task { try await cache.read("removed") { await gate.hold(); return 1 } }
    let live = Task { try await cache.read("live") { await gate.hold(); return 2 } }
    try await wait { await gate.calls == 2 }
    cache.clear { $0 == "removed" }
    XCTAssertFalse(cache.isPending("removed"))
    XCTAssertTrue(cache.isPending("live"))
    let next = try await cache.read("removed") { 3 }
    await gate.retire()
    do {
      _ = try await removed.value
      XCTFail("A removed library returned data")
    } catch is CancellationError {}
    let retained = try await live.value
    XCTAssertEqual([retained, next], [2, 3])
    XCTAssertEqual(cache.cached("live"), 2)
    XCTAssertEqual(cache.cached("removed"), 3)
  }

  func testIndependentDenialInvalidatesPriorContentEvenDuringDelayedReads() async throws {
    let cache = Cache()
    _ = try await cache.read("one") { 1 }
    do {
      _ = try await cache.read("one", policy: .direct) { throw ClientError.unauthorized }
      XCTFail("Direct reads must never use cached data")
    } catch ClientError.unauthorized {}
    XCTAssertNil(cache.cached("one"))
    let gate = controlledSleep()
    let old = Task { try await cache.read("one", policy: .direct) { await gate.hold(); return 2 } }
    try await wait { await gate.calls == 1 }
    cache.clear()
    await gate.retire()
    do {
      _ = try await old.value
      XCTFail("A direct read crossed the account boundary")
    } catch is CancellationError {}
  }
}
