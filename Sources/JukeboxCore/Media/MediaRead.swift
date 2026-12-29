import Synchronization

final class SharedMediaRead<Value: Sendable, Failure: Error>: Sendable {
  private let work: Task<Value, Failure>
  private let readers = Mutex(1)

  init(_ work: Task<Value, Failure>) {
    self.work = work
  }

  func join() -> Bool {
    readers.withLock { count in
      guard count > 0 else { return false }
      count += 1
      return true
    }
  }

  func cancel() {
    readers.withLock { $0 = 0 }
    work.cancel()
  }

  func result() async -> Result<Value, Failure> {
    await withTaskCancellationHandler {
      await work.result
    } onCancel: {
      let last = self.readers.withLock { count in
        guard count > 0 else { return false }
        count -= 1
        return count == 0
      }
      if last { self.work.cancel() }
    }
  }
}

@MainActor final class MediaRead {
  private enum Operation { case current }
  private let reads = QueryCache<Operation, Void>(capacity: 0)

  var isPending: Bool { reads.isPending(.current) }
  func cancel() { reads.clear() }
  func join() async -> Bool { await reads.join(.current) }

  func run(replacing: Bool = false, _ load: @MainActor @escaping () async -> Void) async {
    guard !Task.isCancelled else { return }
    if replacing { cancel() }
    try? await reads.read(.current, policy: .concurrent) {
      try Task.checkCancellation()
      await load()
    }
  }
}
