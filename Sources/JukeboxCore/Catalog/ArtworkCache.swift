import Foundation
import Observation

@MainActor @Observable final class ArtworkCache {
  struct Key: Hashable {
    let library: String?
    let image: String
    let tag: String?
  }

  struct Artwork: Equatable {
    let data: Data
    let tone: ArtworkTone?
  }

  @ObservationIgnored private var values: [Key: Artwork] = [:]
  @ObservationIgnored private var order: [Key] = []
  @ObservationIgnored private(set) var byteCount = 0
  private let countLimit: Int
  private let byteLimit: Int

  init(countLimit: Int = 64, byteLimit: Int = 12_000_000) {
    self.countLimit = countLimit
    self.byteLimit = byteLimit
  }

  private(set) subscript(key: Key) -> Artwork? {
    get {
      access(keyPath: \.[key])
      return values[key]
    }
    set {
      withMutation(keyPath: \.[key]) {
        if let previous = values[key] {
          byteCount -= previous.data.count
          order.removeAll { $0 == key }
        }
        values[key] = newValue
        if let newValue {
          byteCount += newValue.data.count
          order.append(key)
        }
      }
    }
  }

  func insert(_ value: Artwork, for key: Key, keeping current: Key?) {
    guard value.data.count <= byteLimit, countLimit > 0 else { return }
    self[key] = value
    while order.count > countLimit || byteCount > byteLimit {
      guard let oldest = order.first(where: { $0 != current }) else { break }
      self[oldest] = nil
    }
  }

  func removeAll(where shouldRemove: (Key) -> Bool = { _ in true }) {
    for key in order where shouldRemove(key) { self[key] = nil }
  }
}
