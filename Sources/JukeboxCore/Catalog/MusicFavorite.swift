import Foundation
import Observation

@MainActor @Observable final class MusicFavorite {
  private enum Phase { case idle, saving(Bool), failed }
  private var phase = Phase.idle
  private(set) var confirmed: Bool?
  private(set) var revision = 0
  private let isCurrent: @MainActor () -> Bool
  private let rejected: @MainActor (ClientError) -> Void
  private let changed: @MainActor (MusicItem) -> Void

  init(
    _ confirmed: Bool?, isCurrent: @escaping @MainActor () -> Bool,
    rejected: @escaping @MainActor (ClientError) -> Void,
    changed: @escaping @MainActor (MusicItem) -> Void = { _ in }
  ) {
    self.confirmed = confirmed
    self.isCurrent = isCurrent
    self.rejected = rejected
    self.changed = changed
  }

  private var target: Bool? {
    if case .saving(let value) = phase { return value }
    return nil
  }
  var pending: Bool { target != nil }
  var value: Bool? { target ?? confirmed }
  var error: String? {
    if case .failed = phase { return "Favorite couldn’t save. Try again." }
    return nil
  }

  func accept(_ value: Bool?, readAt version: Int) {
    guard version == revision, !pending, isCurrent() else { return }
    confirmed = value
    phase = .idle
  }

  func toggle(_ item: MusicItem, library: String, service: any MusicCatalogServing) {
    guard isCurrent(), let value else { return }
    let writing = pending
    phase = .saving(!value)
    guard !writing else { return }
    revision += 1
    Task {
      let before = confirmed
      defer {
        if pending { phase = .idle }
        if isCurrent(), confirmed != before {
          var updated = item
          updated.favorite = confirmed
          changed(updated)
        }
      }
      while isCurrent(), let desired = target {
        do {
          let saved = try await service.setFavorite(
            library: library, item: item, value: desired,
            isCurrent: { self.isCurrent() })
          guard isCurrent() else { break }
          guard saved == desired else { throw ClientError.invalidResponse }
          confirmed = saved
          revision += 1
          if target == saved { break }
        } catch {
          guard isCurrent() else { break }
          if let reason = error as? ClientError, reason == .unauthorized || reason == .forbidden {
            rejected(reason)
            break
          }
          if target != desired { continue }
          phase = .failed
          return
        }
      }
    }
  }
}
