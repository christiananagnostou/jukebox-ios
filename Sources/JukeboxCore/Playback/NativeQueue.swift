import AVFoundation

extension AVQueuePlayer {
  @MainActor func resumeStalledItem(_ expected: AVPlayerItem, from local: AVPlayerItem) -> Bool {
    guard currentItem === expected, local.status != .failed,
      abs(expected.currentTime().seconds - local.currentTime().seconds) <= 0.01,
      canInsert(local, after: expected)
    else { return false }
    insert(local, after: expected)
    if currentItem === expected { remove(expected) }
    return currentItem === local
  }

  @MainActor func retainFuture(
    after current: AVPlayerItem, keeping keep: (AVPlayerItem) -> Bool,
    didRemove: (AVPlayerItem) -> Void
  ) -> Bool {
    for item in items().reversed() where item !== current {
      guard currentItem === current, currentItem !== item else { return false }
      if keep(item) { continue }
      remove(item)
      guard currentItem === current else { return false }
      didRemove(item)
    }
    return currentItem === current
  }
}
