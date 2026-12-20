import Foundation

struct SharingAccount: Codable, Equatable, Sendable {
  let serverId: String
  let userId: String

  func matches(_ access: TransferAccess) -> Bool {
    access.matches(server: serverId, user: userId)
  }
}

enum PlaybackOutput: String, Codable, Sendable { case phone, desktop }

enum PlaybackAction: Sendable {
  enum Transport: String, Sendable { case play, pause, next, previous }
  enum QueueEdit: String, Sendable { case playItems, playNext, append }

  case transport(Transport)
  case seek(Int)
  case playEntry(String)
  case items(QueueEdit, [String])

  static func validate(_ ids: [String]) throws {
    guard (1...10_000).contains(ids.count), ids.allSatisfy(JellyfinID.valid)
    else { throw TransferError.unavailable }
  }
}

struct DesktopCommand: Encodable, Sendable {
  let requestId: String
  let sessionId: String
  let revision: Int
  let generation: Int
  let action: String
  private var entryId: String?
  private var positionMs: Int?
  private var itemIds: [String]?

  init(_ intent: PlaybackAction, access: TransferAccess, id: UUID = UUID(), current: String? = nil) throws {
    requestId = id.uuidString.lowercased()
    sessionId = access.sessionId
    revision = access.revision
    generation = access.generation
    switch intent {
    case .transport(let operation):
      action = operation.rawValue
      entryId = current
    case .seek(let position):
      guard position >= 0 else { throw TransferError.changed }
      action = "seek"
      positionMs = position
    case .playEntry(let entry):
      guard !entry.isEmpty else { throw TransferError.changed }
      action = "playEntry"
      entryId = entry
    case .items(let edit, let ids):
      try PlaybackAction.validate(ids)
      action = edit.rawValue
      itemIds = ids.map(playlistTrackKey)
    }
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
  let action: String?
  let positionMs: Int?
  let itemIds: [String]?

  func command() throws -> PlaybackAction {
    guard direction == .command, let action else { throw TransferError.changed }
    if let transport = PlaybackAction.Transport(rawValue: action), positionMs == nil, itemIds == nil {
      return .transport(transport)
    }
    if action == "seek", let positionMs, positionMs >= 0, itemIds == nil { return .seek(positionMs) }
    if let edit = PlaybackAction.QueueEdit(rawValue: action), let itemIds, positionMs == nil {
      return .items(edit, itemIds)
    }
    throw TransferError.unavailable
  }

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

  func command(_ action: PlaybackAction, access: TransferAccess, current: String?,
    pairing: DesktopPairing) async throws -> DesktopSnapshot {
    let command = try DesktopCommand(action, access: access, current: current)
    try Task.checkCancellation()
    return try await self.command(command, pairing: pairing)
  }

  func command(_ intent: DesktopCommand, pairing: DesktopPairing) async throws -> DesktopSnapshot {
    let data = try await send("POST", "playback/command", pairing: pairing, body: JSONEncoder().encode(intent))
    return try JSONDecoder().decode(DesktopSnapshot.self, from: data)
  }

  func queue(_ pairing: DesktopPairing, version: DesktopPlayback.Queue.ID, offset: Int) async throws -> DesktopPlayback.Queue {
    struct Page: Decodable {
      let playback: DesktopPlayback
      init(from decoder: Decoder) throws {
        playback = try DesktopPlayback(from: decoder, maximumEntries: 1 + TransferRequest.nextLimit)
      }
    }
    let data = try await send("GET", "playback/queue", pairing: pairing, query: [
      .init(name: "offset", value: String(offset)), .init(name: "limit", value: String(TransferRequest.nextLimit)),
      .init(name: "revision", value: String(version.revision))
    ])
    guard case .active(let page) = try JSONDecoder().decode(Page.self, from: data).playback,
      page.queue.id == version, !page.hasMore || !page.upNext.isEmpty
    else { throw TransferError.changed }
    return page.queue
  }
}
