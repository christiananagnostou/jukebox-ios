import Foundation

extension DesktopClient {
  func listening(_ phone: ListeningDevice, pairing: DesktopPairing) async throws -> [ListeningDevice] {
    struct Request: Encodable {
      let serverId: String
      let userId: String
      let deviceId: String
      let days: [ListeningDay]
    }
    struct Reply: Decodable { let devices: [ListeningDevice] }

    guard let account = pairing.account, JellyfinID.valid(account.serverId), JellyfinID.valid(account.userId),
      phone.kind == .phone else { throw TransferError.account }
    let request = Request(serverId: playlistTrackKey(account.serverId), userId: playlistTrackKey(account.userId),
      deviceId: phone.id, days: phone.days)
    let data = try await send("POST", "listening/sync", pairing: pairing, body: JSONEncoder().encode(request))
    let devices = try JSONDecoder().decode(Reply.self, from: data).devices
    guard (2...8).contains(devices.count), Set(devices.map(\.id)).count == devices.count,
      devices.count(where: { $0.kind == .desktop }) == 1,
      devices.contains(where: { $0.kind == .phone && $0.id == phone.id }),
      devices.allSatisfy(\.valid) else { throw ClientError.invalidResponse }
    return devices
  }
}

private extension ListeningDevice {
  var valid: Bool {
    guard id.utf8.count == 32, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
      (1...128).contains(name.utf8.count), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
      days.count <= 366, Set(days.map(\.date)).count == days.count else { return false }
    let calendar = ListeningDay.calendar
    return days.allSatisfy { day in
      guard (0...ListeningDay.maximum).contains(day.listenedMs), day.date.utf8.count == 10 else { return false }
      let parts = day.date.split(separator: "-").compactMap { Int($0) }
      guard parts.count == 3, let date = calendar.date(from: DateComponents(
        year: parts[0], month: parts[1], day: parts[2])) else { return false }
      return ListeningDay.key(date, in: calendar) == day.date
    }
  }
}
