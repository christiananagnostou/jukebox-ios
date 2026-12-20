import Observation

@MainActor @Observable final class DesktopQueuePages {
  enum Phase { case more, failed, complete }

  private(set) var phase = Phase.more
  private(set) var entries: [DesktopPlayback.Entry] = []
  @ObservationIgnored private var seen = Set<String>()

  func retry() {
    if phase == .failed { phase = .more }
  }

  func load(_ queue: DesktopPlayback.Queue, from desktop: LinkedDesktop) async {
    guard phase == .more else { return }
    let offset = entries.count
    do {
      let page = try await desktop.page(after: offset, version: queue.id)
      guard !Task.isCancelled, offset == entries.count else { return }
      try append(page, matching: queue)
    } catch {
      if !Task.isCancelled, offset == entries.count { phase = .failed }
    }
  }

  private func append(_ page: DesktopPlayback.Queue, matching queue: DesktopPlayback.Queue) throws {
    guard page.id == queue.id, !entries.isEmpty || page.upNext.starts(with: queue.upNext),
      seen.isDisjoint(with: page.upNext.lazy.map(\.id)) else { throw TransferError.changed }
    seen.formUnion(page.upNext.lazy.map(\.id))
    entries.append(contentsOf: page.upNext)
    phase = page.hasMore ? .more : .complete
  }
}
