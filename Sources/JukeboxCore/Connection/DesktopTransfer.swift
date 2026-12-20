import Foundation

struct DesktopSnapshot: Decodable, Sendable {
  let playback: DesktopPlayback
  let transfer: TransferAccess?
  let output: PlaybackOutput?

  private enum Keys: CodingKey { case transfer, controls, output }
  init(from decoder: Decoder) throws {
    playback = try DesktopPlayback(from: decoder)
    let fields = try decoder.container(keyedBy: Keys.self)
    let permission = try fields.decodeIfPresent(TransferAccess.self, forKey: .transfer)
    if let permission, !permission.valid { throw ClientError.invalidResponse }
    if case .active(let session) = playback, let permission,
      session.sessionId != permission.sessionId || session.revision != permission.revision {
      throw ClientError.invalidResponse
    }
    transfer = permission
    output = try permission != nil && fields.decodeIfPresent(Bool.self, forKey: .controls) == true
      ? fields.decode(PlaybackOutput.self, forKey: .output) : nil
  }
}

struct TransferAccess: Decodable, Equatable, Sendable {
  let sessionId: String
  let revision: Int
  let generation: Int
  let serverId: String
  let userId: String

  var valid: Bool {
    (1...256).contains(sessionId.utf8.count) && revision >= 0 && generation >= 0
      && JellyfinID.valid(serverId) && JellyfinID.valid(userId)
  }

  func matches(server: String, user: String) -> Bool {
    playlistTrackKey(server) == playlistTrackKey(serverId) && playlistTrackKey(user) == playlistTrackKey(userId)
  }

  func song(_ entry: DesktopPlayback.Entry) -> TransferSong? {
    guard case .jellyfin(let server, let user, let item) = entry.source,
      matches(server: server, user: user) else { return nil }
    return TransferSong(access: self, item: item)
  }
}

struct TransferSong: Codable, Equatable, Sendable {
  enum Kind: String, Codable { case jellyfin }
  let kind: Kind
  let serverId: String
  let userId: String
  let itemId: String

  init(access: TransferAccess, item: String) {
    kind = .jellyfin
    serverId = access.serverId
    userId = access.userId
    itemId = item
  }
}

enum TransferError: Error, LocalizedError, Equatable {
  case revoked, permission, account, changed, unavailable, unconfirmed, interrupted
  var errorDescription: String? {
    switch self {
    case .revoked: "Desktop ended this connection. Pair again to reconnect."
    case .permission: "Reconnect this iPhone in Playback devices on your Mac."
    case .account: "Sign in to the same Jellyfin server and account on both devices."
    case .changed: "Playback changed. Check the current song and try again."
    case .unavailable: "This music couldn’t be prepared on the other device."
    case .unconfirmed: "Couldn’t confirm the move. Check Desktop before pressing Play."
    case .interrupted: "The move was interrupted. Check both players before resuming."
    }
  }
}

enum TransferDirection: String, Codable, Sendable { case toPhone, toDesktop }

struct TransferRequest: Encodable, Equatable, Sendable {
  static let nextLimit = 99
  let requestId: String
  let direction: TransferDirection
  let sessionId: String
  let revision: Int
  let generation: Int
  let source: TransferSong
  let entryId: String?
  let positionMs: Int?
  let nextItemIds: [String]?
  let paused: Bool?

  init(access: TransferAccess, id: UUID = UUID(), song: TransferSong, entry: String) {
    requestId = id.uuidString.lowercased()
    direction = .toPhone
    sessionId = access.sessionId
    revision = access.revision
    generation = access.generation
    source = song
    entryId = entry
    positionMs = nil
    nextItemIds = nil
    paused = nil
  }

  init(access: TransferAccess, id: UUID = UUID(), item: String, position: Int, next: [String], paused: Bool = false) {
    requestId = id.uuidString.lowercased()
    direction = .toDesktop
    sessionId = access.sessionId
    revision = access.revision
    generation = access.generation
    source = TransferSong(access: access, item: item)
    entryId = nil
    positionMs = position
    nextItemIds = next
    self.paused = paused ? true : nil
  }
}

struct TransferReceipt: Decodable, Equatable, Sendable {
  enum State: String, Decodable { case prepared, committed, cancelled, failed }
  let requestId: String
  let direction: TransferDirection
  let state: State
  let source: TransferSong
  let positionMs: Int
  let nextItemIds: [String]
  let hasMore: Bool

  func verify(_ request: TransferRequest) throws {
    guard requestId == request.requestId, direction == request.direction,
      source == request.source, (0...Int.max / 10_000).contains(positionMs),
      nextItemIds.count <= TransferRequest.nextLimit, nextItemIds.allSatisfy(JellyfinID.valid),
      request.nextItemIds == nil || nextItemIds == request.nextItemIds
    else { throw ClientError.invalidResponse }
    if state == .failed || state == .cancelled { throw TransferError.changed }
  }
}

struct DesktopTransfer: Sendable {
  let client: DesktopClient
  let pairing: DesktopPairing
  let request: TransferRequest

  func prepare() async throws -> TransferReceipt {
    let data = try await client.send("POST", "transfer/prepare", pairing: pairing, body: JSONEncoder().encode(request))
    let receipt = try JSONDecoder().decode(TransferReceipt.self, from: data)
    try receipt.verify(request)
    guard receipt.state == .prepared else { throw ClientError.invalidResponse }
    return receipt
  }

  func cancel() async {
    _ = try? await client.send("DELETE", "transfer/" + request.requestId, pairing: pairing)
  }

  func commit(_ prepared: TransferReceipt, positionMs: Int?) async throws -> TransferReceipt {
    struct Commit: Encodable { let requestId: String; let positionMs: Int? }
    try Task.checkCancellation()
    guard (request.direction == .toDesktop) == (positionMs != nil) else { throw ClientError.invalidResponse }
    let body = try JSONEncoder().encode(Commit(requestId: request.requestId, positionMs: positionMs))
    func check(_ data: Data) throws -> TransferReceipt {
      let result = try JSONDecoder().decode(TransferReceipt.self, from: data)
      try result.verify(request)
      guard result.nextItemIds == prepared.nextItemIds, result.hasMore == prepared.hasMore
      else { throw ClientError.invalidResponse }
      return result
    }
    do {
      let receipt = try check(await client.send("POST", "transfer/commit", pairing: pairing, body: body))
      if receipt.state == .committed { return receipt }
    } catch let error as TransferError { throw error }
    catch {}
    for attempt in 0..<3 {
      try Task.checkCancellation()
      if attempt > 0 { try await Task.sleep(for: .milliseconds(250)) }
      do {
        let receipt = try check(await client.send("GET", "transfer/" + request.requestId, pairing: pairing))
        if receipt.state == .committed { return receipt }
      } catch let error as TransferError { throw error }
      catch {}
    }
    throw TransferError.unconfirmed
  }
}
