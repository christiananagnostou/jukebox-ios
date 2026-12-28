import Foundation

struct ListeningExchange: Decodable, Sendable {
  let devices: [ListeningDevice]
  let rankingsEnabled: Bool?
  let rankingsShared: Bool?
  let rankingsManagedByPhone: Bool?

  static func validate(_ devices: [ListeningDevice], phone: String) throws {
    guard (2...8).contains(devices.count), Set(devices.map(\.id)).count == devices.count,
      devices.count(where: { $0.kind == .desktop }) == 1,
      devices.contains(where: { $0.kind == .phone && $0.id == phone }),
      devices.allSatisfy(\.valid) else { throw ClientError.invalidResponse }
  }
}

struct DesktopListeningSnapshot: Codable, Sendable {
  static let byteLimit = DesktopClient.rankingLimit + 524_288
  let scope: String
  let synced: Date
  let peers: [ListeningDevice]
  let rankings: RankingExchange?

  static func scope(pairing: DesktopPairing, access: CatalogSnapshotAccess, libraries: Set<String>) -> String? {
    guard let account = pairing.account, !libraries.isEmpty else { return nil }
    return storageKey(["listening-v1", access.account, account.serverId, account.userId,
      pairing.rankingGrant] + libraries.sorted())
  }

  func retained(in days: ClosedRange<String>, sharing: Bool) -> Self {
    let devices = peers.map { peer in
      ListeningDevice(deviceId: peer.id, name: peer.name, kind: peer.kind,
        days: peer.days.filter { days.contains($0.date) })
    }
    let songs = sharing ? rankings.map { report in
      RankingExchange(enabled: true, devices: report.devices.map { device in
        .init(deviceId: device.deviceId, items: device.items.filter { days.contains($0.date) })
      }, partial: report.partial)
    } : nil
    return Self(scope: scope, synced: synced, peers: devices, rankings: songs)
  }
}

struct RankingExchange: Codable, Equatable, Sendable {
  struct Device: Codable, Equatable, Sendable {
    let deviceId: String
    let items: [ListeningItem]
  }
  let enabled: Bool
  let devices: [Device]
  let partial: Bool?

  func validate(for peers: Set<String>) throws {
    guard enabled || devices.isEmpty, devices.count <= 7,
      Set(devices.map(\.deviceId)).count == devices.count else { throw ClientError.invalidResponse }
    var dates = Set<String>()
    for device in devices {
      guard peers.contains(device.deviceId), device.items.count <= ListeningItem.limit
      else { throw ClientError.invalidResponse }
      var seen = Set<String>()
      for item in device.items {
        guard ListeningItem.validID(item.itemId), (0...ListeningDay.maximum).contains(item.listenedMs),
          (0...ListeningItem.limit).contains(item.plays), item.plays > 0 || item.listenedMs > 0,
          seen.insert(item.date + item.itemId).inserted else { throw ClientError.invalidResponse }
        if dates.insert(item.date).inserted {
          guard dates.count <= 366, ListeningDay.parse(item.date) != nil else { throw ClientError.invalidResponse }
        }
      }
    }
  }
}

extension DesktopClient {
  private func identity(_ pairing: DesktopPairing, phone: ListeningDevice) throws -> SharingAccount {
    guard let account = pairing.account, JellyfinID.valid(account.serverId), JellyfinID.valid(account.userId),
      phone.kind == .phone, ListeningItem.validID(phone.id) else { throw TransferError.account }
    return SharingAccount(serverId: playlistTrackKey(account.serverId), userId: playlistTrackKey(account.userId))
  }

  func listening(_ phone: ListeningDevice, pairing: DesktopPairing) async throws -> ListeningExchange {
    struct Request: Encodable {
      let serverId: String
      let userId: String
      let deviceId: String
      let days: [ListeningDay]
    }
    let account = try identity(pairing, phone: phone)
    let request = Request(serverId: account.serverId, userId: account.userId, deviceId: phone.id, days: phone.days)
    let data = try await send("POST", "listening/sync", pairing: pairing, body: JSONEncoder().encode(request))
    let exchange = try JSONDecoder().decode(ListeningExchange.self, from: data)
    try ListeningExchange.validate(exchange.devices, phone: phone.id)
    return exchange
  }

  func rankings(_ local: ListeningItems?, phone: ListeningDevice, peers: Set<String>, pairing: DesktopPairing)
    async throws -> RankingExchange
  {
    struct Request: Encodable {
      let serverId: String
      let userId: String
      let deviceId: String
      let enabled: Bool
      let items: [ListeningItem]
      let partial: Bool
    }
    let account = try identity(pairing, phone: phone)
    let request = Request(serverId: account.serverId, userId: account.userId, deviceId: phone.id,
      enabled: local != nil, items: local?.items ?? [], partial: local?.partial ?? false)
    try Task.checkCancellation()
    let data = try await send("POST", "listening/rankings", pairing: pairing, body: JSONEncoder().encode(request))
    let result = try JSONDecoder().decode(RankingExchange.self, from: data)
    guard !result.enabled || local != nil else { throw ClientError.invalidResponse }
    try result.validate(for: peers)
    return result
  }
}

private extension ListeningDevice {
  var valid: Bool {
    ListeningItem.validID(id) && (1...128).contains(name.utf8.count)
      && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
      && days.count <= 366 && Set(days.map(\.date)).count == days.count
      && days.allSatisfy {
        (0...ListeningDay.maximum).contains($0.listenedMs) && ListeningDay.parse($0.date) != nil
      }
  }
}
