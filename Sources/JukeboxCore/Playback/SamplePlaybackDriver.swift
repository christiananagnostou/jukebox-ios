import Foundation

@MainActor final class SamplePlaybackDriver: PlaybackDriving {
  var onEvent: (@MainActor (DriverEvent) -> Void)?
  private let clock: PlaybackClock
  private var current: (id: UUID, duration: Double, position: Double)?
  private var ticker: Task<Void, Never>?

  init(clock: PlaybackClock = .init()) {
    self.clock = clock
  }

  deinit { ticker?.cancel() }

  func start(_ entries: [PreparedEntry], position: Double) async throws {
    try Task.checkCancellation()
    guard entries.count == 1, let item = entries.first, item.source.url.isFileURL else {
      throw ClientError.forbidden
    }
    let id = item.entry.id
    let duration = item.entry.track.duration
    guard duration.isFinite, duration > 0, duration < Double(Int.max), position.isFinite else {
      throw ClientError.invalidResponse
    }
    stop()
    let start = min(duration, max(0, position))
    current = (id, duration, start)
    onEvent?(.advanced(id))
    onEvent?(.timeline(id, duration: duration, seekableEnd: duration))
    onEvent?(.position(id, start))
    _ = resume(id: id)
  }

  func resume(id: UUID) -> Bool {
    guard hasPrepared(id) else { return false }
    if ticker == nil {
      ticker = Task { [weak self, clock] in
        while !Task.isCancelled {
          do { try await clock.sleep(.seconds(1)) } catch { return }
          guard !Task.isCancelled, self?.tick(id) == true else { return }
        }
      }
    }
    onEvent?(.state(id, .playing))
    return true
  }

  private func tick(_ id: UUID) -> Bool {
    guard var item = current, item.id == id else { return false }
    item.position += 1
    guard item.position < item.duration else {
      stop()
      onEvent?(.finished(id))
      return false
    }
    current = item
    onEvent?(.position(id, item.position))
    return true
  }

  func pause() {
    ticker?.cancel()
    ticker = nil
  }

  func stop() {
    pause()
    current = nil
  }

  func seek(_ seconds: Double, request: UUID) {
    guard let item = current else { return }
    guard seconds.isFinite else {
      onEvent?(.seekCancelled(item.id, request: request))
      return
    }
    let position = min(item.duration, max(0, seconds))
    current?.position = position
    onEvent?(.seekCompleted(item.id, position, request: request))
  }

  func append(_ entry: PreparedEntry, isCurrent: @MainActor @Sendable () -> Bool) async throws {
    try Task.checkCancellation()
    guard current != nil, isCurrent() else { throw CancellationError() }
    guard entry.source.url.isFileURL else { throw ClientError.forbidden }
  }

  func prebuffer(_ entry: PreparedEntry, position: Double) async throws -> PlaybackBuffer {
    throw ClientError.forbidden
  }

  func retainCurrent(occurrence: UUID, keeping successor: UUID?) -> CurrentItemRetention {
    guard let current else { return .unbound }
    return current.id == occurrence ? .retained : .changed
  }

  func observeCurrent() -> Bool { true }
  func hasPrepared(_ occurrence: UUID) -> Bool { current?.id == occurrence }
  func hasCompleteLocalFile(occurrence: UUID) -> Bool { hasPrepared(occurrence) }
  func hasPending(_ occurrence: UUID) -> Bool { false }
  func requiresSourceReplacementForSeek(occurrence: UUID, position: Double) -> Bool { false }
  func advancePrepared(to occurrence: UUID) -> Bool { false }
  func prepareReplacement(_ replacement: PlaybackReplacement) -> Bool { false }
  func renewRemoteIntent() {}
  func updateArtwork(_ data: Data?, occurrence: UUID) {}
}
