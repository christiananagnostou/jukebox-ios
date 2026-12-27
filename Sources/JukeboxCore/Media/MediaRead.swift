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
  private typealias Request = SharedMediaRead<Void, Never>
  private var pending: Request?
  var isPending: Bool { pending != nil }

  func cancel() {
    pending?.cancel()
    pending = nil
  }

  func join() async -> Bool {
    guard !Task.isCancelled, let request = pending, request.join() else { return false }
    await wait(for: request)
    return true
  }

  func run(replacing: Bool = false, _ load: @MainActor @escaping () async -> Void) async {
    guard !Task.isCancelled else { return }
    if !replacing, await join() { return }
    cancel()
    let request = Request(Task { @MainActor in
      if !Task.isCancelled { await load() }
    })
    pending = request
    await wait(for: request)
  }

  private func wait(for request: Request) async {
    _ = await request.result()
    if pending === request { pending = nil }
  }
}
