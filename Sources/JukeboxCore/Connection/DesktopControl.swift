import Foundation

struct SharingAccount: Codable, Equatable, Sendable {
  let serverId: String
  let userId: String

  func matches(_ access: TransferAccess) -> Bool {
    access.matches(server: serverId, user: userId)
  }
}

enum PlaybackOutput: String, Codable, Sendable { case phone, desktop }

enum PlaybackAction: String, Codable, Sendable {
  case play, pause, next, previous, seek, playEntry, playItems, playNext, append

  var takesItems: Bool { self == .playItems || self == .playNext || self == .append }
}

struct DesktopCommand: Encodable, Sendable {
  let requestId: String
  let sessionId: String
  let revision: Int
  let generation: Int
  let action: PlaybackAction
  let entryId: String?
  let positionMs: Int?
  let itemIds: [String]?

  init(_ action: PlaybackAction, access: TransferAccess, id: UUID = UUID(),
    entryId: String? = nil, positionMs: Int? = nil, itemIds: [String]? = nil) throws {
    guard action.takesItems == (itemIds != nil),
      (action == .seek) == (positionMs != nil), (positionMs ?? 0) >= 0,
      action != .playEntry || entryId?.isEmpty == false else { throw TransferError.changed }
    if let itemIds {
      guard (1...10_000).contains(itemIds.count), itemIds.allSatisfy(JellyfinID.valid)
      else { throw TransferError.unavailable }
    }
    requestId = id.uuidString.lowercased()
    sessionId = access.sessionId
    revision = access.revision
    generation = access.generation
    self.action = action
    self.entryId = entryId
    self.positionMs = positionMs
    self.itemIds = itemIds?.map(playlistTrackKey)
  }
}

struct PhonePresence: Encodable, Sendable {
  enum Status: String, Encodable { case stopped, playing, paused }
  let serverId: String
  let userId: String
  let status: Status
  let phoneState: String
  let output: PlaybackOutput
  var selectOutput: PlaybackOutput?
  var itemId: String?
  var positionMs: Int?
  var title: String?
  var artist: String?
  var durationMs: Int?
  var nextItemIds: [String]?
  var hasMore: Bool?
  var ackRequestId: String?
  var ackSucceeded: Bool?

  static func label(_ value: String) -> String {
    var result = ""
    for scalar in value.unicodeScalars.prefix(512) {
      result.unicodeScalars.append(scalar.properties.generalCategory == .control ? " " : scalar)
    }
    return result
  }
}

struct PresenceReply: Decodable, Sendable {
  let output: PlaybackOutput
  let request: PhoneRequest?
}

struct PhoneRequest: Decodable, Sendable {
  enum Direction: String, Decodable { case toPhone, toDesktop, pausePhone, command }
  let requestId: UUID
  let direction: Direction
  let sessionId: String
  let revision: Int
  let generation: Int
  let phoneState: String
  let action: PlaybackAction?
  let positionMs: Int?
  let itemIds: [String]?

  func matches(_ access: TransferAccess, state: String) -> Bool {
    phoneState == state && sessionId == access.sessionId && revision == access.revision
      && generation == access.generation
  }
}

extension DesktopClient {
  func presence(_ report: PhonePresence, pairing: DesktopPairing) async throws -> PresenceReply {
    let data = try await send("POST", "playback/presence", pairing: pairing, body: JSONEncoder().encode(report))
    return try JSONDecoder().decode(PresenceReply.self, from: data)
  }

  func command(_ intent: DesktopCommand, pairing: DesktopPairing) async throws -> DesktopSnapshot {
    let data = try await send("POST", "playback/command", pairing: pairing, body: JSONEncoder().encode(intent))
    return try JSONDecoder().decode(DesktopSnapshot.self, from: data)
  }

  func queue(_ pairing: DesktopPairing, session: DesktopPlayback.Session, offset: Int) async throws -> DesktopPlayback.Session {
    struct Page: Decodable {
      let playback: DesktopPlayback
      init(from decoder: Decoder) throws {
        playback = try DesktopPlayback(from: decoder, maximumEntries: 100)
      }
    }
    let data = try await send("GET", "playback/queue", pairing: pairing, query: [
      .init(name: "offset", value: String(offset)), .init(name: "limit", value: "99"),
      .init(name: "revision", value: String(session.revision))
    ])
    guard case .active(let page) = try JSONDecoder().decode(Page.self, from: data).playback,
      page.sessionId == session.sessionId, page.revision == session.revision,
      page.current.id == session.current.id, !page.hasMore || !page.upNext.isEmpty
    else { throw TransferError.changed }
    return page
  }
}
