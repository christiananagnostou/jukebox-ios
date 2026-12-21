import Foundation

struct ListeningWindow: Equatable, Sendable {
  let period: ListeningPeriod
  private let offset: Int
  let interval: DateInterval
  let buckets: [Date]
  let canGoBack: Bool
  let canGoForward: Bool
  let firstAvailable: Date
  let availableDays: ClosedRange<String>
  let calendar: Calendar
  let elapsed: Range<Int>
  let days: Range<String>
  private let keys: [String]
  private let comparison: Range<String>?

  init(_ period: ListeningPeriod, offset: Int = 0, now: Date = .now, calendar: Calendar = ListeningDay.calendar) {
    self.period = period
    self.calendar = calendar
    self.offset = offset
    let earliest = ListeningPeriod.year.start(at: now, calendar: calendar)
    availableDays = ListeningDay.key(earliest, in: calendar)...ListeningDay.key(now, in: calendar)
    let unit: Calendar.Component = switch period {
    case .week: .weekOfYear
    case .month: .month
    case .year: .year
    }
    func shifted(_ date: Date, by value: Int) -> Date {
      calendar.date(byAdding: unit, value: value, to: date) ?? date
    }
    let current = calendar.dateInterval(of: unit, for: now)?.start ?? now
    let first = calendar.dateInterval(of: unit, for: earliest)?.start ?? earliest
    let start = max(first, shifted(current, by: min(0, offset)))
    let end = shifted(start, by: 1)
    interval = DateInterval(start: start, end: end)
    canGoBack = start > first
    canGoForward = start < current
    firstAvailable = max(start, earliest)
    let stride: Calendar.Component = period == .year ? .month : .day
    let count = calendar.dateComponents([stride], from: start, to: end).value(for: stride) ?? 0
    buckets = (0..<max(0, count)).compactMap { calendar.date(byAdding: stride, value: $0, to: start) }
    keys = (buckets + [end]).map { ListeningDay.key($0, in: calendar) }
    days = ListeningDay.key(start, in: calendar)..<ListeningDay.key(end, in: calendar)
    let lower = buckets.lastIndex(where: { $0 <= earliest }) ?? 0
    let upper = buckets.firstIndex(where: { $0 > now }) ?? buckets.count
    elapsed = lower..<max(lower, upper)
    let previous = shifted(start, by: -1)
    if previous >= earliest {
      let through = calendar.date(byAdding: .day, value: 1, to: shifted(now, by: -1)) ?? start
      let stop = start == current ? min(through, start) : start
      comparison = ListeningDay.key(previous, in: calendar)..<ListeningDay.key(stop, in: calendar)
    } else {
      comparison = nil
    }
  }

  func contains(_ key: String) -> Bool { availableDays.contains(key) && days.contains(key) }

  mutating func refreshDay() {
    if ListeningDay.key(.now) != availableDays.upperBound { self = moving(0) }
  }

  func moving(_ step: Int) -> Self {
    ListeningWindow(period, offset: offset + step)
  }

  func series(_ device: ListeningDevice) -> ListeningSeries {
    var bins = Array(repeating: 0, count: buckets.count)
    var previous = 0
    for day in device.days where availableDays.contains(day.date) {
      if comparison?.contains(day.date) == true { previous += day.listenedMs }
      guard let first = keys.first, let last = keys.last, day.date >= first, day.date < last,
        let index = keys.lastIndex(where: { $0 <= day.date }) else { continue }
      bins[index] += day.listenedMs
    }
    return ListeningSeries(device: device, bins: bins, previous: previous)
  }
}

struct ListeningSeries: Identifiable, Sendable {
  let device: ListeningDevice
  let bins: [Int]
  let previous: Int
  var id: String { device.id }
  var total: Int { bins.reduce(0, +) }

  static func devices(phone: ListeningDevice, peers: [ListeningDevice], window: ListeningWindow) -> [Self] {
    let others = peers.filter { $0.id != phone.id }
    return (others + [phone]).map(window.series)
  }
}
