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
  let overviewCount: Int
  private let positions: [Period: Int]
  let artistSpans: [String: ClosedRange<Int>]

  init(_ records: some Sequence<MusicItem>, years selection: CatalogYearRange = .all) throws {
    var groups: [Period: [MusicItem]] = [:]
    var spans: [String: ClosedRange<Int>] = [:]
    for album in records {
      try Task.checkCancellation()
      guard album.kind == "MusicAlbum" else { continue }
      let year = album.details?.releaseYear(for: album.kind)
      guard selection.contains(year) else { continue }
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
    let total = years.isEmpty ? populated.count : years.count
    overviewCount = total
    positions = Dictionary(uniqueKeysWithValues: populated.enumerated().map { ($1, $0) })
    var bins = Array(repeating: 0, count: min(total, 80))
    for (stop, period) in populated.prefix(total).enumerated() {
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

  func index(of period: Period) -> Int? { positions[period] }

  var count: Int { populated.count }

  func period(at index: Int) -> Period? {
    populated.indices.contains(index) ? populated[index] : nil
  }

  func year(at position: Double) -> Double? {
    guard let range, position.isFinite else { return nil }
    let stop = Int(min(max(position.rounded(), 0), Double(count - 1)))
    return Double(populated[stop].year ?? range.upperBound)
  }

  func nearestRelease(at fraction: Double) -> Period? {
    guard !populated.isEmpty, fraction.isFinite else { return nil }
    return populated[Int((max(0, min(1, fraction)) * Double(overviewCount - 1)).rounded())]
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
