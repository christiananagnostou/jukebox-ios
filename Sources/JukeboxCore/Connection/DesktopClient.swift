import CryptoKit
import Foundation

struct DesktopInvitation: Sendable {
  let origin: URL
  fileprivate let code: String

  init?(_ text: String) {
    let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard input.utf8.count <= 1024,
      let link = URLComponents(string: input, encodingInvalidCharacters: false),
      link.scheme == "jukebox", link.percentEncodedHost == "pair", link.port == nil,
      link.user == nil, link.password == nil, link.path.isEmpty,
      let fields = link.queryItems, fields.count == 2,
      fields.contains(URLQueryItem(name: "v", value: "1")),
      let value = fields.first(where: { $0.name == "origin" })?.value,
      let origin = Self.validate(value), let code = link.percentEncodedFragment,
      Self.validSecret(code) else { return nil }
    self.origin = origin
    self.code = code
  }

  static func validSecret(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  fileprivate static func validate(_ text: String) -> URL? {
    guard let parts = URLComponents(string: text, encodingInvalidCharacters: false),
      parts.scheme == "https", parts.user == nil, parts.password == nil,
      let host = parts.percentEncodedHost, !host.isEmpty, !host.contains("%"),
      parts.path.isEmpty || parts.percentEncodedPath == "/",
      parts.query == nil, parts.fragment == nil, (1...65535).contains(parts.port ?? 443),
      !text.hasSuffix(":"), let origin = try? ServerAddress(text).url,
      text == origin.absoluteString || text == origin.absoluteString + "/"
    else { return nil }
    return origin
  }
}

extension DesktopInvitation {
  private func digest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  var binding: String { String(digest("jukebox-pair-v1:" + code).prefix(32)) }

  func proof(nonce: String) -> String {
    digest("jukebox-proof-v1:" + code + ":" + nonce)
  }
}

enum DesktopPlayback: Decodable, Equatable, Sendable {
  case stopped
  case active(Session)

  struct Session: Decodable, Equatable, Sendable {
    enum Status: String, Decodable, Sendable { case playing, paused }
    let status: Status
    let sessionId: String
    let revision: Int
    let positionMs: Int
    let current: Entry
    let upNext: [Entry]
    let hasMore: Bool

    var queue: Queue {
      Queue(id: .init(session: sessionId, revision: revision, current: current.id),
        current: current, upNext: upNext, hasMore: hasMore)
    }
  }

  struct Queue: Equatable, Identifiable, Sendable {
    struct ID: Hashable, Sendable {
      let session: String
      let revision: Int
      let current: String
    }
    let id: ID
    let current: Entry
    let upNext: [Entry]
    let hasMore: Bool
  }

  struct Entry: Decodable, Equatable, Sendable, Identifiable {
    let entryId: String
    let title: String
    let artist: String?
    let durationMs: Int?
    let source: Source
    var id: String { entryId }
  }

  enum Source: Decodable, Equatable, Sendable {
    case jellyfin(serverId: String, userId: String, itemId: String)
    case local, unavailable

    private enum Keys: CodingKey { case kind, serverId, userId, itemId }
    init(from decoder: Decoder) throws {
      let fields = try decoder.container(keyedBy: Keys.self)
      switch try fields.decode(String.self, forKey: .kind) {
      case "local": self = .local
      case "unavailable": self = .unavailable
      case "jellyfin":
        let server = try fields.decode(String.self, forKey: .serverId)
        let user = try fields.decode(String.self, forKey: .userId)
        let item = try fields.decode(String.self, forKey: .itemId)
        guard [server, user, item].allSatisfy(JellyfinID.valid) else { throw ClientError.invalidResponse }
        self = .jellyfin(serverId: server, userId: user, itemId: item)
      default: throw ClientError.invalidResponse
      }
    }
  }

  private enum Keys: CodingKey { case status }
  init(from decoder: Decoder) throws {
    try self.init(from: decoder, maximumEntries: 4)
  }
  init(from decoder: Decoder, maximumEntries: Int) throws {
    let fields = try decoder.container(keyedBy: Keys.self)
    if try fields.decode(String.self, forKey: .status) == "stopped" {
      self = .stopped
      return
    }
    let session = try Session(from: decoder)
    let entries = [session.current] + session.upNext
    guard session.revision >= 0, session.positionMs >= 0,
      (1...256).contains(session.sessionId.utf8.count), entries.count <= maximumEntries,
      Set(entries.map(\.id)).count == entries.count,
      entries.allSatisfy({
        (1...256).contains($0.id.utf8.count) && (1...2048).contains($0.title.utf8.count)
          && ($0.artist?.utf8.count ?? 0) <= 2048 && ($0.durationMs ?? 0) >= 0
      })
    else { throw ClientError.invalidResponse }
    self = .active(session)
  }
}

struct DesktopPairing: Codable, Equatable, Sendable {
  let origin: URL
  let deviceName: String
  let account: SharingAccount?
  fileprivate let token: String
  let rankingsManagedByPhone: Bool?
  var rankingGrant: String { storageKey(["listening-rankings", token, origin.absoluteString]) }
  var pendingRankingRemoval: String { "remove-" + rankingGrant }

  func validate() throws {
    guard DesktopInvitation.validate(origin.absoluteString) == origin,
      DesktopInvitation.validSecret(token), (1...128).contains(deviceName.utf8.count),
      !deviceName.contains(where: \.isNewline)
    else { throw ClientError.invalidResponse }
  }
}

struct DesktopClient: Sendable {
  static let rankingLimit = 2 * 1024 * 1024
  let transport: any HTTPTransport

  func challenge(_ invitation: DesktopInvitation, account: SharingAccount, sessionId: String) async throws {
    let fields = ["serverId": playlistTrackKey(account.serverId), "userId": playlistTrackKey(account.userId),
      "sessionId": sessionId]
    _ = try await send("POST", "pair/challenge", origin: invitation.origin, secret: invitation.code,
      body: JSONEncoder().encode(fields))
  }

  func pair(_ invitation: DesktopInvitation, account: SharingAccount, challenge: PairingProof,
    shareRankings: Bool) async throws -> DesktopPairing {
    struct Request: Encodable {
      let deviceName = "iPhone"
      let controls = true
      let serverId: String
      let userId: String
      let sessionId: String
      let proof: String
    }
    struct Response: Decodable {
      let token: String
      let deviceName: String
      let rankingsManagedByPhone: Bool?
    }
    guard JellyfinID.valid(account.serverId), JellyfinID.valid(account.userId) else { throw TransferError.account }
    guard JellyfinID.valid(challenge.sessionId), DesktopInvitation.validSecret(challenge.nonce) else {
      throw TransferError.account
    }
    let payload = Request(serverId: playlistTrackKey(account.serverId), userId: playlistTrackKey(account.userId),
      sessionId: challenge.sessionId, proof: invitation.proof(nonce: challenge.nonce))
    let data = try await send("POST", "pair", origin: invitation.origin, secret: invitation.code,
      body: JSONEncoder().encode(payload), shareRankings: shareRankings)
    let response = try JSONDecoder().decode(Response.self, from: data)
    let pairing = DesktopPairing(
      origin: invitation.origin, deviceName: response.deviceName, account: account, token: response.token,
      rankingsManagedByPhone: response.rankingsManagedByPhone)
    try pairing.validate()
    return pairing
  }

  func snapshot(_ pairing: DesktopPairing) async throws -> DesktopSnapshot {
    let data = try await send("GET", "playback", pairing: pairing)
    return try JSONDecoder().decode(DesktopSnapshot.self, from: data)
  }

  func unpair(_ pairing: DesktopPairing) async throws {
    _ = try await send("DELETE", "pair", pairing: pairing)
  }

  func send(_ method: String, _ path: String, pairing: DesktopPairing, body: Data? = nil,
    query: [URLQueryItem] = []) async throws -> Data {
    try pairing.validate()
    return try await send(method, path, origin: pairing.origin, secret: pairing.token, body: body, query: query)
  }

  private func send(_ method: String, _ path: String, origin: URL, secret: String, body: Data?,
    shareRankings: Bool? = nil, query: [URLQueryItem] = []) async throws -> Data {
    let url = origin.appending(path: "api/v1/" + path)
    var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query))
    request.httpMethod = method
    switch path {
    case "transfer/prepare", "playback/command": request.timeoutInterval = 22
    case "transfer/commit": request.timeoutInterval = 14
    default: request.timeoutInterval = 5
    }
    request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    if let shareRankings, method == "POST", path == "pair" {
      request.setValue(String(shareRankings), forHTTPHeaderField: "X-Jukebox-Share-Rankings")
    }
    if let body {
      guard body.count <= (path == "listening/rankings" ? Self.rankingLimit : 524_288) else { throw TransferError.unavailable }
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = body
    }
    let result = try await transport.send(request)
    if path.hasPrefix("transfer/") || path.hasPrefix("playback/") || path.hasPrefix("listening/") {
      switch result.status {
      case 401: throw TransferError.revoked
      case 403: throw TransferError.permission
      case 409, 410: throw TransferError.changed
      case 422: throw TransferError.unavailable
      default: break
      }
    }
    if path == "playback" && result.status == 403 { throw TransferError.permission }
    if (path == "pair/challenge" || path == "pair") && result.status == 403 { throw TransferError.account }
    guard result.status != 401 else { throw ClientError.unauthorized }
    let limit = switch path {
    case "listening/rankings": Self.rankingLimit
    case "playback/queue", "playback/presence", "listening/sync": 524_288
    default: 65_536
    }
    guard result.status == (method == "DELETE" || path == "pair/challenge" ? 204 : 200), result.data.count <= limit
    else { throw ClientError.invalidResponse }
    return result.data
  }
}
