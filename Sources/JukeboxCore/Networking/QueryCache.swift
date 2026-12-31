import Foundation
import Synchronization

enum CatalogReads {
  private static let maximumInFlight = 4

  @concurrent static func map<Input: Sendable, Output: Sendable>(
    _ inputs: [Input], read: @escaping @Sendable (Input) async throws -> Output
  ) async throws -> [Output] {
    try Task.checkCancellation()
    if inputs.count == 1 {
      let value = try await read(inputs[0])
      try Task.checkCancellation()
      return [value]
    }
    return try await withThrowingTaskGroup(of: (Int, Output).self) { group in
      var results = [Output?](repeating: nil, count: inputs.count)
      for index in inputs.indices {
        if index >= maximumInFlight, let (finished, value) = try await group.next() {
          results[finished] = value
        }
        try Task.checkCancellation()
        group.addTask { (index, try await read(inputs[index])) }
      }
      for try await (index, value) in group { results[index] = value }
      try Task.checkCancellation()
      return results.compactMap { $0 }
    }
  }
}

enum QueryPolicy {
  case browse, reload, concurrent, finishInBackground, direct

  static func display(retain: Bool, refresh: Bool) -> Self {
    if retain { return refresh ? .reload : .browse }
    return refresh ? .direct : .concurrent
  }
}

enum QueryLifetime {
  static let fresh: Duration = .seconds(60)
  static let retention: Duration = .seconds(300)
}

@MainActor final class QueryCache<Key: Hashable & Sendable, Value: Sendable> {
  private struct Entry {
    let key: Key
    let value: Value
    let verified: ContinuousClock.Instant
  }

  private struct Request: Hashable {
    let key: Key
    let version: UInt64
  }

  @MainActor private final class Flight {
    nonisolated let interest: Mutex<Int>
    var retainResult = false
    var readers: [UUID: CheckedContinuation<Value, Error>] = [:]
    var work: Task<Void, Never>?

    init(background: Bool) {
      interest = Mutex(background ? 2 : 1)
    }

    func join() -> Bool {
      interest.withLock { count in
        guard count > 0 else { return false }
        count += 1
        return true
      }
    }

    func finish(_ result: Result<Value, Error>) {
      for reader in readers.values { reader.resume(with: result) }
      readers.removeAll()
      work = nil
    }

    func cancel() {
      work?.cancel()
      finish(.failure(CancellationError()))
    }
  }

  private let capacity: Int
  private let now: @Sendable () -> ContinuousClock.Instant
  private var entries: [Entry] = []
  private var pending: [Request: Flight] = [:]
  private var version: UInt64 = 0
  private var scope: UInt64 = 0

  #if DEBUG
    var pendingReaderCount: Int { pending.values.reduce(0) { $0 + $1.readers.count } }

    func pendingRead(_ key: Key) -> (consumers: Int, producer: Task<Void, Never>?) {
      let flight = pending[Request(key: key, version: version)]
      return (flight?.readers.count ?? 0, flight?.work)
    }
  #endif

  nonisolated init(capacity: Int = 8, now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
    self.capacity = max(0, capacity)
    self.now = now
  }

  func isPending(_ key: Key) -> Bool {
    pending[Request(key: key, version: version)] != nil
  }

  func cached(_ key: Key) -> Value? {
    snapshot(key)?.value
  }

  func snapshot(_ key: Key) -> (value: Value, isFresh: Bool)? {
    guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
    let hit = entries.remove(at: index)
    let age = hit.verified.duration(to: now())
    guard age < QueryLifetime.retention else { return nil }
    entries.insert(hit, at: 0)
    return (hit.value, age < QueryLifetime.fresh)
  }

  func read(
    _ key: Key, policy: QueryPolicy = .browse,
    load: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    try Task.checkCancellation()
    if policy == .browse, let hit = snapshot(key), hit.isFresh {
      return hit.value
    }
    let owner = scope
    do {
      let value: Value
      if policy == .direct {
        value = try await load()
      } else {
        let request = Request(key: key, version: version)
        let flight = start(request, policy: policy, load: load)
        value = try await observe(flight, request: request)
      }
      try Task.checkCancellation()
      guard owner == scope else { throw CancellationError() }
      return value
    } catch {
      guard owner == scope, !Task.isCancelled else { throw CancellationError() }
      if policy == .direct { reject(error) }
      throw error
    }
  }

  private func start(
    _ request: Request, policy: QueryPolicy,
    load: @escaping @Sendable () async throws -> Value
  ) -> Flight {
    let flight: Flight
    if let existing = pending[request], existing.join() {
      if policy == .browse { existing.retainResult = true }
      if policy != .reload { return existing }
      flight = existing
      flight.work?.cancel()
    } else {
      pending[request]?.cancel()
      flight = Flight(background: policy == .finishInBackground)
      pending[request] = flight
    }
    if policy == .reload { entries.removeAll { $0.key == request.key } }
    flight.retainResult = policy == .browse || policy == .reload
    flight.work = Task {
      let result: Result<Value, Error>
      do {
        try Task.checkCancellation()
        result = .success(try await load())
      } catch { result = .failure(error) }
      guard self.pending[request] === flight, !Task.isCancelled else { return }
      self.pending[request] = nil
      guard flight.interest.withLock({ $0 > 0 }) else { flight.cancel(); return }
      if request.version == self.version {
        switch result {
        case .success(let value):
          if flight.retainResult { self.remember(value, for: request.key) }
        case .failure(let error): self.reject(error)
        }
      }
      flight.finish(result)
    }
    return flight
  }

  private func observe(_ flight: Flight, request: Request) async throws -> Value {
    let id = UUID()
    let task = flight.work
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { flight.readers[id] = $0 }
    } onCancel: {
      let last = flight.interest.withLock { count in
        count -= 1
        return count == 0
      }
      if last { task?.cancel() }
      Task { @MainActor in
        if last, self.pending[request] === flight {
          self.pending[request] = nil
          flight.cancel()
        } else {
          flight.readers.removeValue(forKey: id)?.resume(throwing: CancellationError())
        }
      }
    }
  }

  private func reject(_ error: Error) {
    guard capacity > 0, let failure = error as? ClientError,
      failure == .unauthorized || failure == .forbidden else { return }
    invalidate()
  }

  private func remember(_ value: Value, for key: Key) {
    guard capacity > 0 else { return }
    entries.removeAll { $0.key == key }
    if entries.count == capacity { entries.removeLast() }
    entries.insert(Entry(key: key, value: value, verified: now()), at: 0)
  }

  func invalidate() {
    version &+= 1
    entries.removeAll()
  }

  func clear(where matches: (Key) -> Bool) {
    entries.removeAll { matches($0.key) }
    for request in pending.keys where matches(request.key) {
      pending.removeValue(forKey: request)?.cancel()
    }
  }

  func clear() {
    scope &+= 1
    clear { _ in true }
  }
}
