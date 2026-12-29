import Foundation

struct AlbumTimeline {
  let boundary: AlbumBoundary
  let occurrence: UUID
  let trackNumber: Int
  let duration: Double
  private let starts: [Double]

  var offset: Double { starts[trackNumber - 1] }
  var ticks: ArraySlice<Double> { starts.dropFirst() }

  static func sliderTime(_ value: Float, ticks: ArraySlice<Double>) -> Double {
    ticks.first { Float($0) == value } ?? Double(value)
  }

  @MainActor init?(_ store: PlayerStore, boundary: AlbumBoundary?) {
    guard let current = store.current, let boundary, boundary.membership == store.queueContents.id,
      boundary.range.contains(store.queueIndex) else { return nil }
    let entries = store.queueContents.entries
    var elapsed = 0.0
    var offsets: [Double] = []
    for index in boundary.range {
      let hint = entries[index].track.duration
      let length = index == store.queueIndex ? store.nativeDuration ?? store.sourceDuration ?? hint : hint
      guard length.isFinite, length > 0, elapsed + length > elapsed else { return nil }
      offsets.append(elapsed)
      elapsed += length
    }
    guard elapsed < Double(Int.max) else { return nil }
    self.boundary = boundary
    occurrence = current.id
    trackNumber = store.queueIndex - boundary.range.lowerBound + 1
    duration = elapsed
    starts = offsets
  }

  func target(at seconds: Double) -> (index: Int, position: Double)? {
    guard seconds.isFinite else { return nil }
    let time = max(0, min(seconds, duration))
    let track = starts.lastIndex(where: { $0 <= time }) ?? 0
    let end = track + 1 < starts.count ? starts[track + 1] : duration
    return (boundary.range.lowerBound + track, max(0, min(time, end - 0.05) - starts[track]))
  }
}
