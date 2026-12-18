import AVFoundation

@MainActor final class TransferBuffer {
  let player = AVQueuePlayer()
  let item: AVPlayerItem
  let url: URL
  let source: MediaSource
  private var bridge: MediaHTTPBridge?

  init(_ entry: PreparedEntry, at position: Double) async throws {
    source = try entry.source.starting(at: position)
    let listener = source.usesBridge ? MediaHTTPBridge() : nil
    var accepted = false
    defer { if !accepted { listener?.stop() } }
    try await listener?.start()
    (item, url) = try NativePlayer.makeItem(source, bridge: listener, diagnostic: nil)
    bridge = listener
    player.allowsExternalPlayback = false
    player.isMuted = true
    player.insert(item, after: nil)
    accepted = true
  }

  deinit { bridge?.stop() }

  func takeBridge() -> MediaHTTPBridge? {
    defer { bridge = nil }
    return bridge
  }

  func discard() {
    player.removeAllItems()
    takeBridge()?.stop()
  }

  var ready: Bool {
    player.status == .readyToPlay && player.currentItem === item && item.status == .readyToPlay
  }

  func prepare(at position: Double) async throws {
    let timeout = Task {
      try await Task.sleep(for: .seconds(12))
      player.cancelPendingPrerolls()
      item.cancelPendingSeeks()
      player.removeAllItems()
    }
    defer { timeout.cancel() }
    while !ready {
      guard player.currentItem === item, player.status != .failed, item.status != .failed else {
        throw PlaybackProblem.noSource
      }
      try await Task.sleep(for: .milliseconds(25))
    }
    if position > source.timeOrigin {
      let target = CMTime(seconds: position - source.timeOrigin, preferredTimescale: 1000)
      guard await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
      else { throw PlaybackProblem.seek }
    }
    try Task.checkCancellation()
    guard ready, await player.preroll(atRate: 1), ready else { throw PlaybackProblem.nativeStart }
  }
}

extension NativePlayer {
  func prebuffer(_ entry: PreparedEntry, position: Double) async throws -> PlaybackBuffer {
    let buffer = try await TransferBuffer(entry, at: position)
    try await buffer.prepare(at: position)
    return PlaybackBuffer(source: entry.source, ready: { buffer.ready }) { [weak self] first, position in
      guard let self, first.entry.id == entry.entry.id else { throw CancellationError() }
      guard buffer.ready, buffer.source.canResumeBuffer(at: position, target: first.source) else {
        buffer.discard()
        return try await self.start([first], position: position)
      }
      let accepted = PreparedEntry(entry: first.entry, source: buffer.source,
        authority: first.authority, artwork: first.artwork, diagnostic: first.diagnostic)
      try await self.start([accepted], position: position, buffer: buffer)
    }
  }
}
