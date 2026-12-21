import Foundation

struct ListeningDay: Codable, Sendable, Equatable {
  let date: String
  let listenedMs: Int
  static let maximum = 90_000_000

  static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = 2
    return calendar
  }

  static func key(_ date: Date, in calendar: Calendar = calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }
}

struct ListeningDevice: Codable, Sendable, Equatable, Identifiable {
  enum Kind: String, Codable { case desktop, phone }
  let deviceId: String
  let name: String
  let kind: Kind
  let days: [ListeningDay]
  var id: String { deviceId }
}

struct ListeningLedger: Codable, Sendable {
  private var device = UUID()
  private var seconds: [String: Double] = [:]

  mutating func update(_ additions: [String: Double], now: Date) -> ListeningDevice {
    let calendar = ListeningDay.calendar
    let first = ListeningDay.key(ListeningPeriod.year.start(at: now, calendar: calendar), in: calendar)
    let today = ListeningDay.key(now, in: calendar)
    let tomorrow = ListeningDay.key(calendar.date(byAdding: .day, value: 1, to: now) ?? now, in: calendar)
    seconds.merge(additions, uniquingKeysWith: +)
    seconds = seconds.filter { $0.key >= first && $0.key <= tomorrow && $0.value.isFinite && $0.value > 0 }
    let days = seconds.keys.sorted().compactMap { date -> ListeningDay? in
      guard date <= today, let value = seconds[date] else { return nil }
      let time = Int(min(value * 1000, Double(ListeningDay.maximum)).rounded())
      return time == 0 ? nil : ListeningDay(date: date, listenedMs: time)
    }
    return ListeningDevice(
      deviceId: device.uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
      name: "This iPhone", kind: .phone, days: days)
  }
}

@MainActor final class ListeningMeter {
  private(set) var revision: UInt64 = 0
  private var pending: [String: Double] = [:]
  private var unflushed = 0.0
  private var write: Task<Void, Never>?
  private var day: (range: DateInterval, key: String)?

  func advance(_ seconds: Double, at now: Date, access: CatalogSnapshotAccess) {
    guard seconds > 0, seconds <= 10 else { return }
    let start = now.addingTimeInterval(-seconds)
    if day.map({ start >= $0.range.start && start < $0.range.end }) != true {
      let calendar = ListeningDay.calendar
      guard let range = calendar.dateInterval(of: .day, for: start) else { return }
      day = (range, ListeningDay.key(start, in: calendar))
    }
    guard let day else { return }
    revision &+= 1
    pending[day.key, default: 0] += seconds
    unflushed += seconds
    if unflushed >= 30 { flush(at: now, access: access) }
  }

  func flush(at now: Date, access: CatalogSnapshotAccess) {
    guard !pending.isEmpty else { return }
    let previous = write
    let delta = pending
    pending = [:]
    unflushed = 0
    write = Task {
      await previous?.value
      do {
        _ = try await access.storage.listeningTime(access, adding: delta, now: now)
      } catch {
        pending.merge(delta, uniquingKeysWith: +)
      }
    }
  }

  func snapshot(at now: Date, access: CatalogSnapshotAccess) async throws -> ListeningDevice {
    flush(at: now, access: access)
    await write?.value
    try Task.checkCancellation()
    return try await access.storage.listeningTime(access, now: now)
  }
}
