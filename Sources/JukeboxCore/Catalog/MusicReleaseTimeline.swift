import Foundation

final class MusicReleaseTimeline: Sendable {
  enum Period: Hashable, Sendable {
    case year(Int)
    case undated

    var year: Int? { if case .year(let value) = self { value } else { nil } }
    var title: String { year.map(String.init) ?? "Undated" }
  }

  private let groups: [Period: [MusicItem]]
  private let locations: [String: (period: Period, index: Int)]
  let range: ClosedRange<Int>?
  let populated: [Period]
  let histogram: [Double]
  private let stops: [Int]
  let artistSpans: [String: ClosedRange<Int>]

  init(_ records: some Sequence<MusicItem>) throws {
    var groups: [Period: [MusicItem]] = [:]
    var spans: [String: ClosedRange<Int>] = [:]
    for album in records {
      try Task.checkCancellation()
      guard album.kind == "MusicAlbum" else { continue }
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
    let firstYear = years.first ?? 0
    let yearCount = range?.count ?? 0
    let total = yearCount + (groups[.undated] == nil ? 0 : 1)
    stops = populated.map { $0.year.map { $0 - firstYear } ?? yearCount }
    var bins = Array(repeating: 0, count: min(total, 80))
    for (period, stop) in zip(populated, stops) {
      bins[stop * bins.count / total] += groups[period]?.count ?? 0
    }
    let maximum = Double(bins.max() ?? 1)
    histogram = bins.map { (Double($0) / maximum).squareRoot() }
    self.groups = groups
    self.locations = locations
    artistSpans = spans
  }

  func albums(in period: Period) -> [MusicItem] { groups[period] ?? [] }

  func albumIndex(_ id: String, in period: Period) -> Int? {
    guard let location = locations[id], location.period == period else { return nil }
    return location.index
  }

  var initial: Period? {
    range.map { .year($0.upperBound) } ?? populated.first
  }

  func index(of period: Period) -> Int? {
    switch period {
    case .year(let year):
      guard let range, range.contains(year) else { return nil }
      return year - range.lowerBound
    case .undated:
      return groups[.undated] == nil ? nil : (range?.count ?? 0)
    }
  }

  var count: Int { (range?.count ?? 0) + (groups[.undated] == nil ? 0 : 1) }

  func period(at index: Int) -> Period? {
    guard index >= 0, index < count else { return nil }
    if let range, index < range.count { return .year(range.lowerBound + index) }
    return .undated
  }

  func year(at position: Double) -> Double? {
    range.map { min(Double($0.upperBound), Double($0.lowerBound) + max(0, position)) }
  }

  func nearestRelease(at fraction: Double) -> Period? {
    guard !stops.isEmpty, fraction.isFinite else { return nil }
    let position = max(0, min(1, fraction)) * Double(count - 1)
    var low = 0
    var high = stops.count
    while low < high {
      let middle = (low + high) / 2
      if Double(stops[middle]) < position { low = middle + 1 } else { high = middle }
    }
    if low == 0 { return populated.first }
    if low == stops.count { return populated.last }
    return populated[position - Double(stops[low - 1]) < Double(stops[low]) - position ? low - 1 : low]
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

struct MusicTimelineCollage: Equatable, Sendable {
  let period: MusicReleaseTimeline.Period
  var albumID: String
}
