import Foundation

enum ListeningPeriod: Int, CaseIterable, Sendable {
  case week = 7, month = 30, year = 365
  var days: Int { rawValue }

  func start(at now: Date, calendar: Calendar) -> Date {
    calendar.date(byAdding: .day, value: 1 - days, to: calendar.startOfDay(for: now)) ?? now
  }
}

struct ListeningRank: Identifiable, Equatable, Sendable {
  let id: String
  var plays: Int
  var lastPlayed: Date

  private static func precedes(_ a: Self, _ b: Self) -> Bool {
    if a.plays != b.plays { return a.plays > b.plays }
    if a.lastPlayed != b.lastPlayed { return a.lastPlayed > b.lastPlayed }
    return a.id < b.id
  }

  static func leaders(_ entries: [String: Self], limit: Int) -> [Self] {
    var top: [Self] = []
    for entry in entries.values {
      if top.count == limit, let last = top.last, !precedes(entry, last) { continue }
      let index = top.firstIndex { precedes(entry, $0) } ?? top.endIndex
      top.insert(entry, at: index)
      if top.count > limit { top.removeLast() }
    }
    return top
  }
}

struct ListeningSummary: Equatable, Sendable {
  let plays: Int
  let activeDays: Int
  let songCount: Int
  let albumCount: Int
  let topSongs: [ListeningRank]
  let topAlbums: [ListeningRank]
  let isPartial: Bool
}

struct ListeningHistory: Codable, Sendable {
  struct Play: Codable, Sendable {
    let song: String
    let album: String?
    let date: Date
  }

  static let monthLimit = 4_096
  static let monthByteLimit = 1_536 * 1_024
  private(set) var plays: [Play]
  var elapsed: [String: [String: Double]] = [:]
  private enum CodingKeys: CodingKey { case plays, lastOccurrence, truncatedThrough }
  var isPartial: Bool { truncatedThrough != nil }
  private(set) var lastOccurrence: UUID?
  private var truncatedThrough: Date?

  init(plays: [Play] = []) {
    self.plays = plays
  }

  mutating func include(_ month: ListeningHistory) {
    guard !month.plays.isEmpty else { return }
    plays.append(contentsOf: month.plays)
    lastOccurrence = month.lastOccurrence
    if let truncated = month.truncatedThrough { truncatedThrough = truncated }
  }

  var lastPlayedByAlbum: [String: Date] {
    var result: [String: Date] = [:]
    for play in plays {
      if let id = play.album { result[id] = max(result[id] ?? play.date, play.date) }
    }
    return result
  }

  func summaries(now: Date = .now, calendar: Calendar = .current) async throws
    -> [ListeningPeriod: ListeningSummary]
  {
    var results: [ListeningPeriod: ListeningSummary] = [:]
    for period in ListeningPeriod.allCases {
      try Task.checkCancellation()
      results[period] = summary(for: period, now: now, calendar: calendar)
    }
    return results
  }

  func summary(for period: ListeningPeriod, now: Date = .now, calendar: Calendar = .current)
    -> ListeningSummary
  {
    summary(start: period.start(at: now, calendar: calendar), calendar: calendar) { $0 <= now }
  }

  private func summary(start: Date, calendar: Calendar, includes: (Date) -> Bool) -> ListeningSummary {
    var songs: [String: ListeningRank] = [:]
    var albums: [String: ListeningRank] = [:]
    var dates = Set<Date>()
    var count = 0
    func countPlay(_ id: String, at date: Date, in ranks: inout [String: ListeningRank]) {
      var entry = ranks[id] ?? ListeningRank(id: id, plays: 0, lastPlayed: date)
      entry.plays += 1
      entry.lastPlayed = max(entry.lastPlayed, date)
      ranks[id] = entry
    }
    for play in plays where play.date >= start && includes(play.date) {
      count += 1
      dates.insert(calendar.startOfDay(for: play.date))
      countPlay(play.song, at: play.date, in: &songs)
      if let album = play.album { countPlay(album, at: play.date, in: &albums) }
    }
    return ListeningSummary(
      plays: count, activeDays: dates.count, songCount: songs.count, albumCount: albums.count,
      topSongs: ListeningRank.leaders(songs, limit: 8), topAlbums: ListeningRank.leaders(albums, limit: 6),
      isPartial: truncatedThrough.map { $0 >= start } ?? false)
  }

  mutating func retainYear(at date: Date, calendar: Calendar = .current) {
    let start = ListeningPeriod.year.start(at: date, calendar: calendar)
    plays.removeAll {
      !$0.date.timeIntervalSinceReferenceDate.isFinite || $0.date < start || $0.date > date
        || !JellyfinID.valid($0.song)
        || ($0.album.map { !JellyfinID.valid($0) } ?? false)
    }
    if plays.isEmpty { lastOccurrence = nil }
    if let truncatedThrough, truncatedThrough < start { self.truncatedThrough = nil }
  }

  mutating func record(_ play: Play, occurrence: UUID, start: ListeningProgress.Start) -> Bool {
    guard start == .new || occurrence != lastOccurrence else { return false }
    lastOccurrence = occurrence
    plays.append(play)
    if plays.count > Self.monthLimit {
      let extra = plays.count - Self.monthLimit
      truncatedThrough = plays[extra - 1].date
      plays.removeFirst(extra)
    }
    return true
  }
}

enum ListeningProgress {
  enum Start: Sendable { case new, restored }
  case counting(seconds: Double, start: Start)
  case earned

  mutating func advance(by seconds: Double, duration: Double?) -> Start? {
    guard case .counting(let heard, let start) = self, seconds.isFinite, seconds > 0
    else { return nil }
    let threshold = duration.flatMap { $0.isFinite && $0 > 0 ? min(30, $0 / 2) : nil } ?? 30
    if heard + seconds < threshold {
      self = .counting(seconds: heard + seconds, start: start)
      return nil
    }
    self = .earned
    return start
  }
}
