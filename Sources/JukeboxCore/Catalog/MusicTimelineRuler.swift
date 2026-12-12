import Foundation

struct MusicTimelineRuler {
  let width: CGFloat
  let spacing: CGFloat

  func x(for index: Double, offset: CGFloat = 0) -> CGFloat {
    width / 2 + index * spacing - offset
  }

  func index(at x: CGFloat, offset: CGFloat = 0) -> Double {
    (x + offset - width / 2) / spacing
  }

  func visibleIndices(in rect: CGRect, count: Int) -> Range<Int> {
    guard !rect.isEmpty, count > 0 else { return 0..<0 }
    let first = min(count, max(0, Int(floor(index(at: rect.minX) + 0.5))))
    let end = min(count, max(0, Int(ceil(index(at: rect.maxX) + 0.5))))
    return first..<end
  }

  func markers(focus: Int?, artistSpan: ClosedRange<Int>?, offset: CGFloat)
    -> (cursor: CGFloat, artist: ClosedRange<CGFloat>?)
  {
    let cursor = focus.map { x(for: Double($0), offset: offset) } ?? width / 2
    guard let artistSpan else { return (cursor, nil) }
    let start = x(for: Double(artistSpan.lowerBound), offset: offset)
    let end = x(for: Double(artistSpan.upperBound), offset: offset)
    guard end >= 0, start <= width else { return (cursor, nil) }
    return (cursor, max(0, start)...min(width, max(start + 2, end)))
  }
}

struct MusicTimelinePosition: Sendable {
  var period: MusicReleaseTimeline.Period?
  var fraction = 0.0
  var spacing = 106.0

  static func spacing(_ proposed: Double) -> Double { min(180, max(12, proposed)) }
}

struct MusicTimelineHaptics {
  enum Tick { case year, decade }
  private var previous: Double?
  private var lastPulse: (time: TimeInterval, tick: Tick)?

  mutating func begin(at year: Double?) {
    previous = year
    lastPulse = nil
  }

  mutating func cross(_ year: Double?, at time: TimeInterval) -> Tick? {
    defer { previous = year }
    guard let year, let previous, year != previous else { return nil }
    let direction: FloatingPointRoundingRule = year > previous ? .down : .up
    guard year.rounded(direction) != previous.rounded(direction) else { return nil }
    let decade = (year / 10).rounded(direction) != (previous / 10).rounded(direction)
    let tick: Tick = decade ? .decade : .year
    if let lastPulse, tick == .year || lastPulse.tick == .decade,
      time - lastPulse.time < (decade ? 0.04 : 0.10)
    {
      return nil
    }
    lastPulse = (time, tick)
    return tick
  }
}
