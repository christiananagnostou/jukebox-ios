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

  fileprivate static func validSecret(_ value: String) -> Bool {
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
    let fields = try decoder.container(keyedBy: Keys.self)
    if try fields.decode(String.self, forKey: .status) == "stopped" {
      self = .stopped
      return
    }
    let session = try Session(from: decoder)
    let entries = [session.current] + session.upNext
    guard session.revision >= 0, session.positionMs >= 0,
      (1...256).contains(session.sessionId.utf8.count), entries.count <= 4,
      Set(entries.map(\.id)).count == entries.count,
      entries.allSatisfy({
        (1...256).contains($0.id.utf8.count) && (1...2048).contains($0.title.utf8.count)
          && ($0.artist?.utf8.count ?? 0) <= 2048 && ($0.durationMs ?? 0) >= 0
      })
    else { throw ClientError.invalidResponse }
    self = .active(session)
  }
}

struct DesktopPairing: Codable, Sendable {
  let origin: URL
  let deviceName: String
  fileprivate let token: String

  func validate() throws {
    guard DesktopInvitation.validate(origin.absoluteString) == origin,
      DesktopInvitation.validSecret(token), (1...128).contains(deviceName.utf8.count),
      !deviceName.contains(where: \.isNewline)
    else { throw ClientError.invalidResponse }
  }
}

struct DesktopClient: Sendable {
  let transport: any HTTPTransport

  func pair(_ invitation: DesktopInvitation) async throws -> DesktopPairing {
    struct Response: Decodable { let token: String; let deviceName: String }
    let data = try await send("POST", origin: invitation.origin, secret: invitation.code)
    let response = try JSONDecoder().decode(Response.self, from: data)
    let pairing = DesktopPairing(
      origin: invitation.origin, deviceName: response.deviceName, token: response.token)
    try pairing.validate()
    return pairing
  }

  func playback(_ pairing: DesktopPairing) async throws -> DesktopPlayback {
    try pairing.validate()
    let data = try await send("GET", origin: pairing.origin, secret: pairing.token)
    return try JSONDecoder().decode(DesktopPlayback.self, from: data)
  }

  func unpair(_ pairing: DesktopPairing) async throws {
    try pairing.validate()
    _ = try await send("DELETE", origin: pairing.origin, secret: pairing.token)
  }

  private func send(_ method: String, origin: URL, secret: String) async throws -> Data {
    let path = method == "GET" ? "api/v1/playback" : "api/v1/pair"
    var request = URLRequest(url: origin.appending(path: path))
    request.httpMethod = method
    request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    if method == "POST" {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data(#"{"deviceName":"iPhone"}"#.utf8)
    }
    let result = try await transport.send(request)
    guard result.status != 401 else { throw ClientError.unauthorized }
    guard result.status == (method == "DELETE" ? 204 : 200), result.data.count <= 65_536
    else { throw ClientError.invalidResponse }
    return result.data
  }
}
