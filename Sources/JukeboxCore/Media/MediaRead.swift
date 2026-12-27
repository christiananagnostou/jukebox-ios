import Synchronization

@MainActor final class MediaRead {
  private final class Request: Sendable {
    let work: Task<Void, Never>
    private let readers = Mutex(1)

    init(_ load: @MainActor @escaping () async -> Void) {
      work = Task { @MainActor in
        if !Task.isCancelled { await load() }
      }
    }

    func join() -> Bool {
      readers.withLock { count in
        guard count > 0 else { return false }
        count += 1
        return true
      }
    }

    @MainActor func wait() async {
      await withTaskCancellationHandler {
        await work.value
      } onCancel: {
        let last = self.readers.withLock { count in
          count -= 1
          return count == 0
        }
        if last { self.work.cancel() }
      }
    }
  }

  private var pending: Request?
  var isPending: Bool { pending != nil }

  func cancel() {
    pending?.work.cancel()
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
    let request = Request(load)
    pending = request
    await wait(for: request)
  }

  private func wait(for request: Request) async {
    await request.wait()
    if pending === request { pending = nil }
  }
}
