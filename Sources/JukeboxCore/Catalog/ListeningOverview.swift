import Foundation

struct ListeningOverview: Sendable {
  struct Day: Identifiable, Sendable {
    let id: String
    let date: Date
    let time: Int
  }

  let visible: [ListeningSeries]
  let bins: [Int]
  let total: Int
  let previous: Int
  let average: Int
  let peak: Int?
  let scale: Int
  let topDays: [Day]
  let record: Day?
  let activeDays: Int
  let longestStreak: Int
  let endingStreak: Int

  init(_ devices: [ListeningSeries], selecting id: String?, window: ListeningWindow) {
    let rows = devices.first(where: { $0.id == id }).map { [$0] } ?? devices
    visible = rows
    var times: [String: Int] = [:]
    var sums = Array(repeating: 0, count: window.buckets.count)
    for row in rows {
      for index in sums.indices { sums[index] += row.bins[index] }
      for day in row.device.days where day.listenedMs > 0 && window.availableDays.contains(day.date) {
        times[day.date, default: 0] += day.listenedMs
      }
    }
    bins = sums
    total = sums.reduce(0, +)
    previous = rows.reduce(0) { $0 + $1.previous }
    average = total / max(1, window.elapsed.count)
    let maximum = sums.max() ?? 0
    peak = maximum > 0 ? sums.firstIndex(of: maximum) : nil
    scale = Self.axisLimit(maximum)

    let days = times.keys.sorted().compactMap { key -> Day? in
      guard let date = ListeningDay.parse(key, in: window.calendar), let time = times[key] else { return nil }
      return Day(id: key, date: date, time: time)
    }
    record = days.max { $0.time < $1.time }
    let active = days.filter { window.days.contains($0.id) }
    topDays = Array(active.sorted { $0.time > $1.time }.prefix(3))
    activeDays = active.count
    var longest = 0
    var streak = 0
    var nextDay: Date?
    for day in active {
      streak = day.date == nextDay ? streak + 1 : 1
      longest = max(streak, longest)
      nextDay = window.calendar.date(byAdding: .day, value: 1, to: day.date)
    }
    longestStreak = longest
    if let nextDay {
      let key = ListeningDay.key(nextDay, in: window.calendar)
      endingStreak = key >= min(window.days.upperBound, window.availableDays.upperBound) ? streak : 0
    } else {
      endingStreak = 0
    }
  }

  private static func axisLimit(_ peak: Int) -> Int {
    let minutes = [1, 2, 4, 10, 15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 720, 960, 1440]
    if let step = minutes.first(where: { $0 * 60_000 >= peak }) { return step * 60_000 }
    let hours = (peak + 3_599_999) / 3_600_000
    let step = hours < 100 ? 10 : 100
    return (hours + step - 1) / step * step * 3_600_000
  }
}
