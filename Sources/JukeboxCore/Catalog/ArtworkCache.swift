import Foundation
import Observation

@MainActor @Observable final class ArtworkCache {
  struct Key: Hashable, Sendable {
    let library: String?
    let image: String
    let tag: String?
    var section: MediaSection?
  }

  struct Artwork: Equatable {
    let data: Data
    let tone: ArtworkTone?
  }

  @MainActor final class Display {
    fileprivate var artwork: Artwork?
    var data: Data? { artwork?.data }
  }

  private struct Visible {
    weak var display: Display?
  }

  @ObservationIgnored private var visible: [Key: Visible] = [:]
  @ObservationIgnored private var nextSweep = 64
  @ObservationIgnored private var values: [Key: Artwork] = [:]
  @ObservationIgnored private var order: [Key] = []
  @ObservationIgnored private(set) var byteCount = 0
  private let countLimit: Int
  private let byteLimit: Int

  init(countLimit: Int = 64, byteLimit: Int = 12_000_000) {
    self.countLimit = countLimit
    self.byteLimit = byteLimit
  }

  func display(_ key: Key) -> Display {
    if let existing = visible[key]?.display { return existing }
    if visible.count >= nextSweep {
      visible = visible.filter { $0.value.display != nil }
      nextSweep = visible.count + 64
    }
    let display = Display()
    display.artwork = values[key]
    visible[key] = Visible(display: display)
    return display
  }

  subscript(key: Key) -> Artwork? {
    access(keyPath: \.[key])
    return values[key] ?? visible[key]?.display?.artwork
  }

  func nowPlaying(_ key: Key) -> Data? {
    guard let artwork = self[key] else { return nil }
    if values[key] == nil { insert(artwork, for: key, keeping: key) }
    return artwork.data
  }

  private func discard(_ key: Key) {
    if let previous = values.removeValue(forKey: key) {
      byteCount -= previous.data.count
    }
  }

  func insert(_ value: Artwork, for key: Key, keeping current: Key?) {
    guard value.data.count <= byteLimit, countLimit > 0 else { return }
    withMutation(keyPath: \.[key]) {
      if let previous = values.updateValue(value, forKey: key) {
        byteCount -= previous.data.count
        order.removeAll { $0 == key }
      }
      visible[key]?.display?.artwork = value
      byteCount += value.data.count
      order.append(key)
    }
    while order.count > countLimit || byteCount > byteLimit {
      guard let index = order.firstIndex(where: { $0 != current }) else { break }
      let oldest = order.remove(at: index)
      if visible[oldest]?.display != nil {
        discard(oldest)
      } else {
        withMutation(keyPath: \.[oldest]) { discard(oldest) }
      }
    }
  }

  func removeAll(where shouldRemove: (Key) -> Bool = { _ in true }) {
    let retired = Set(order).union(visible.keys).filter(shouldRemove)
    order.removeAll(where: retired.contains)
    for key in retired {
      withMutation(keyPath: \.[key]) {
        discard(key)
        visible.removeValue(forKey: key)?.display?.artwork = nil
      }
    }
  }
}
