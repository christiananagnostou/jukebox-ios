import Foundation

struct ListeningItem: Codable, Hashable, Sendable {
  let date: String
  let itemId: String
  var listenedMs: Int
  var plays: Int

  static let limit = 10_000

  static func validID(_ id: String) -> Bool {
    id.utf8.count == 32 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }
}

struct ListeningItems: Sendable, Equatable {
  var items: [ListeningItem] = []
  var partial = false

  @concurrent func changes(since acknowledged: Self?) async -> Self {
    guard let acknowledged else { return self }
    let previous = Set(acknowledged.items)
    return Self(items: items.filter { !previous.contains($0) }, partial: partial)
  }

  static func combining(_ histories: [ListeningHistory], forSharing: Bool, now: Date,
    calendar: Calendar = ListeningDay.calendar) -> Self {
    let today = ListeningDay.key(now, in: calendar)
    let first = ListeningDay.key(ListeningPeriod.year.start(at: now, calendar: calendar), in: calendar)
    var totals: [String: [String: ListeningItem]] = [:]
    var partial = histories.contains(where: \.isPartial)
    func add(_ song: String, day: String, time: Int, plays: Int) {
      let id = playlistTrackKey(song)
      guard day >= first, day <= today, !forSharing || ListeningItem.validID(id) else { return }
      let initial = ListeningItem(date: day, itemId: id, listenedMs: 0, plays: 0)
      totals[day, default: [:]][id, default: initial].listenedMs += time
      totals[day, default: [:]][id, default: initial].plays += plays
    }
    for history in histories {
      for play in history.plays {
        add(play.song, day: ListeningDay.key(play.date, in: calendar), time: 0, plays: 1)
      }
      for (day, songs) in history.elapsed {
        for (song, seconds) in songs where seconds > 0 && seconds.isFinite {
          add(song, day: day, time: Int(min(seconds * 1000, Double(ListeningDay.maximum)).rounded()), plays: 0)
        }
      }
    }
    var items: [ListeningItem] = []
    outer: for day in totals.keys.sorted(by: >) {
      guard let songs = totals[day] else { continue }
      for var entry in songs.values.sorted(by: { $0.itemId < $1.itemId }) where entry.plays > 0 || entry.listenedMs > 0 {
        if forSharing && items.count == ListeningItem.limit { partial = true; break outer }
        entry.listenedMs = min(entry.listenedMs, ListeningDay.maximum)
        entry.plays = min(entry.plays, ListeningItem.limit)
        items.append(entry)
      }
    }
    return Self(items: items, partial: partial)
  }
}

struct ListeningSlice: Hashable, Sendable {
  let day: String
  let library: String
}
