import Foundation

struct MusicReleaseTimeline: Sendable {
  enum Credit: Hashable, Sendable {
    case artist(String)
    case uncredited
  }
  struct ReleaseYear: Identifiable, Sendable {
    let year: Int
    let albums: [MusicItem]
    var id: Int { year }
  }
  struct Row: Identifiable, Sendable {
    let id: Credit
    let name: String
    let artist: MusicItem?
    let years: [ReleaseYear]
    let undated: [MusicItem]
    var span: ClosedRange<Int>? {
      guard let first = years.first, let last = years.last else { return nil }
      return first.year...last.year
    }
    func visibleYears(_ range: ClosedRange<Int>) -> ArraySlice<ReleaseYear> {
      var lo = 0
      var hi = years.count
      while lo < hi {
        let mid = (lo + hi) / 2
        if years[mid].year < range.lowerBound { lo = mid + 1 } else { hi = mid }
      }
      let start = lo
      hi = years.count
      while lo < hi {
        let mid = (lo + hi) / 2
        if years[mid].year <= range.upperBound { lo = mid + 1 } else { hi = mid }
      }
      return years[start..<lo]
    }
  }
  let rows: [Row]
  let range: ClosedRange<Int>?

  init(_ graph: MusicWebGraph) throws {
    var albums: [Credit: [MusicItem]] = [:]
    var names: [Credit: String] = [:]
    var first: Int?
    var last: Int?
    for id in graph.order {
      try Task.checkCancellation()
      guard let album = graph.items[id], album.kind == "MusicAlbum" else { continue }
      let credits = (album.albumArtistIDs ?? []).map(Credit.artist)
      for credit in credits.isEmpty ? [.uncredited] : credits {
        albums[credit, default: []].append(album)
        if case .artist(let id) = credit, names[credit] == nil {
          names[credit] = graph.items[id]?.title ?? album.artistCredits?.first { $0.id == id }?.name
        }
      }
      if let year = album.details?.releaseYear(for: album.kind) {
        first = min(first ?? year, year)
        last = max(last ?? year, year)
      }
    }
    range = first.flatMap { lo in last.map { lo...$0 } }
    rows = try albums.map { credit, records in
      try Task.checkCancellation()
      let groups = Dictionary(grouping: records) { $0.details?.releaseYear(for: $0.kind) }
      let years = groups.keys.compactMap { $0 }.sorted().map {
        ReleaseYear(year: $0, albums: groups[$0]!)
      }
      let artist: MusicItem? = if case .artist(let id) = credit { graph.items[id] } else { nil }
      return Row(
        id: credit,
        name: names[credit] ?? (credit == .uncredited ? "Uncredited albums" : "Unnamed artist"),
        artist: artist, years: years, undated: groups[nil] ?? [])
    }.sorted {
      let a = $0.span?.lowerBound ?? Int.max
      let b = $1.span?.lowerBound ?? Int.max
      if a != b { return a < b }
      let order = $0.name.localizedStandardCompare($1.name)
      if order != .orderedSame { return order == .orderedAscending }
      if case .artist(let a) = $0.id, case .artist(let b) = $1.id { return a < b }
      return $0.id != .uncredited && $1.id == .uncredited
    }
  }
}

struct MusicYearAxis: Equatable, Sendable {
  var middle: Double
  var pointsPerYear: Double

  static func fit(_ years: ClosedRange<Int>, width: Double) -> Self {
    let scale = max(0.0001, (max(1, width - 44) / Double(max(1, years.count - 1))))
    return Self(
      middle: (Double(years.lowerBound) + Double(years.upperBound)) / 2,
      pointsPerYear: min(92, scale))
  }
  func x(_ year: Double, width: Double) -> Double { width / 2 + (year - middle) * pointsPerYear }
  func year(at x: Double, width: Double) -> Double { middle + (x - width / 2) / pointsPerYear }
  func transformed(
    scale: Double, from start: Double, to end: Double, width: Double, range: ClosedRange<Int>
  ) -> Self {
    let step = min(200, max(Self.fit(range, width: width).pointsPerYear, pointsPerYear * scale))
    let anchor = year(at: start, width: width)
    let center = anchor - (end - width / 2) / step
    let edge = max(0, width / 2 - 22) / step
    let low = Double(range.lowerBound) + edge
    let high = Double(range.upperBound) - edge
    let clamped =
      low < high
      ? min(high, max(low, center)) : (Double(range.lowerBound) + Double(range.upperBound)) / 2
    return Self(middle: clamped, pointsPerYear: step)
  }
  func visible(width: Double) -> ClosedRange<Int> {
    Int(floor(year(at: -16, width: width)))...Int(ceil(year(at: width + 16, width: width)))
  }
  func displayedYears(width: Double, within dates: ClosedRange<Int>) -> ClosedRange<Int> {
    let first = min(dates.upperBound, max(dates.lowerBound, Int(ceil(year(at: 0, width: width)))))
    let last = min(dates.upperBound, max(first, Int(floor(year(at: width, width: width)))))
    return first...last
  }
  var labelStride: Int {
    let raw = max(1, 48 / pointsPerYear)
    let magnitude = pow(10, floor(log10(raw)))
    return Int(([1.0, 2, 5, 10].first { $0 * magnitude >= raw } ?? 10) * magnitude)
  }
}
