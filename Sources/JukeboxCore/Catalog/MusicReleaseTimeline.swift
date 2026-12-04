import Foundation

final class MusicReleaseTimeline: Sendable {
  enum Period: Hashable, Sendable {
    case year(Int)
    case undated

    var year: Int? { if case .year(let value) = self { value } else { nil } }
    var title: String { year.map(String.init) ?? "Undated" }
  }

  enum Stop: Hashable, Sendable {
    case period(Period)
    case album(String)
  }

  private let groups: [Period: [MusicItem]]
  private let locations: [String: (period: Period, index: Int)]
  let range: ClosedRange<Int>?
  let populated: [Period]
  let artistSpans: [String: ClosedRange<Int>]

  init(_ graph: MusicWebGraph) throws {
    var groups: [Period: [MusicItem]] = [:]
    var spans: [String: ClosedRange<Int>] = [:]
    for id in graph.order {
      try Task.checkCancellation()
      guard let album = graph.items[id], album.kind == "MusicAlbum" else { continue }
      let year = album.details?.releaseYear(for: album.kind)
      groups[year.map(Period.year) ?? .undated, default: []].append(album)
      if let year {
        for artist in album.albumArtistIDs ?? [] {
          let span = spans[artist] ?? year...year
          spans[artist] = min(span.lowerBound, year)...max(span.upperBound, year)
        }
      }
    }
    var locations: [String: (Period, Int)] = [:]
    for period in Array(groups.keys) {
      try Task.checkCancellation()
      groups[period]!.sort { a, b in
        let order = a.title.localizedStandardCompare(b.title)
        return order == .orderedSame ? a.id < b.id : order == .orderedAscending
      }
      for (offset, album) in groups[period]!.enumerated() { locations[album.id] = (period, offset) }
    }
    let years = groups.keys.compactMap(\.year).sorted()
    range = years.first.flatMap { first in years.last.map { first...$0 } }
    populated = years.map(Period.year) + (groups[.undated] == nil ? [] : [.undated])
    self.groups = groups
    self.locations = locations
    artistSpans = spans
  }

  func albums(in period: Period) -> [MusicItem] { groups[period] ?? [] }

  func period(of stop: Stop) -> Period? {
    switch stop {
    case .period(let period): period
    case .album(let id): locations[id]?.period
    }
  }

  func album(at stop: Stop) -> MusicItem? {
    switch stop {
    case .period(let period):
      guard let albums = groups[period], albums.count == 1 else { return nil }
      return albums[0]
    case .album(let id):
      guard let location = locations[id] else { return nil }
      return groups[location.period]?[location.index]
    }
  }

  var initial: Stop? {
    (range.map { Period.year($0.upperBound) } ?? populated.first).map(Stop.period)
  }

  private func calendarIndex(_ period: Period) -> Int? {
    switch period {
    case .year(let year):
      guard let range, range.contains(year) else { return nil }
      return year - range.lowerBound
    case .undated:
      return groups[.undated] == nil ? nil : (range?.count ?? 0)
    }
  }

  func count(expanding open: Period?) -> Int {
    (range?.count ?? 0) + (groups[.undated] == nil ? 0 : 1)
      + (open.flatMap { groups[$0]?.count } ?? 0)
  }

  func stop(at index: Int, expanding open: Period?) -> Stop? {
    guard index >= 0, index < count(expanding: open) else { return nil }
    var calendar = index
    if let open, let start = calendarIndex(open), index > start, let albums = groups[open] {
      let offset = index - start - 1
      if offset < albums.count { return .album(albums[offset].id) }
      calendar -= albums.count
    }
    if let range, calendar < range.count { return .period(.year(range.lowerBound + calendar)) }
    return .period(.undated)
  }

  func index(of stop: Stop, expanding open: Period?) -> Int? {
    guard let period = period(of: stop), let base = calendarIndex(period) else { return nil }
    if case .album(let id) = stop, open == period, let location = locations[id] {
      return base + 1 + location.index
    }
    guard let open, let start = calendarIndex(open), base > start else { return base }
    return base + albums(in: open).count
  }

  func year(at position: Double, expanding open: Period?) -> Double? {
    guard let range else { return nil }
    var progress = position
    if case .year(let year) = open {
      let start = Double(year - range.lowerBound)
      progress -= min(Double(albums(in: .year(year)).count), max(0, position - start))
    }
    return min(Double(range.upperBound), Double(range.lowerBound) + max(0, progress))
  }

  func adjacentRelease(to period: Period, forward: Bool) -> Period? {
    let year = period.year ?? Int.max
    let i = populated.partitioningIndex { (($0.year ?? Int.max) >= year) }
    if forward {
      let next = i < populated.count && populated[i] == period ? i + 1 : i
      return next < populated.count ? populated[next] : nil
    }
    return i > 0 ? populated[i - 1] : nil
  }
}

extension Array where Element == MusicReleaseTimeline.Period {
  fileprivate func partitioningIndex(_ meets: (Element) -> Bool) -> Int {
    var low = 0
    var high = count
    while low < high {
      let mid = (low + high) / 2
      if meets(self[mid]) { high = mid } else { low = mid + 1 }
    }
    return low
  }
}

struct MusicTimelinePosition: Sendable {
  var stop: MusicReleaseTimeline.Stop?
  var fraction = 0.0
  var expanded: MusicReleaseTimeline.Period?
  var spacing = 84.0

  static func spacing(_ proposed: Double) -> Double { min(180, max(12, proposed)) }

  static func offset(anchoring index: Double, at x: Double, width: Double, spacing: Double)
    -> Double
  {
    index * spacing - x + width / 2
  }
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
