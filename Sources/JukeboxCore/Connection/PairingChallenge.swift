import Foundation

struct PairingProof: Sendable {
  let sessionId: String
  let nonce: String
}

private final class ChallengeDelegate: NSObject, URLSessionWebSocketDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

extension JellyfinClient {
  func pairingChallenge(account: SharingAccount, binding: String,
    requestChallenge: @Sendable (String) async throws -> Void) async throws -> PairingProof {
    var request = try authorizedRequest("socket")
    guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { throw ClientError.invalidServer }
    parts.scheme = url.scheme == "https" ? "wss" : "ws"
    guard let socketURL = parts.url else { throw ClientError.invalidServer }
    request.url = socketURL
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 6
    let session = URLSession(configuration: config, delegate: ChallengeDelegate(), delegateQueue: nil)
    let socket = session.webSocketTask(with: request)
    socket.maximumMessageSize = 65_536
    socket.resume()
    let timeout = Task {
      try await Task.sleep(for: .seconds(18))
      socket.cancel(with: .goingAway, reason: nil)
    }
    defer {
      timeout.cancel()
      socket.cancel(with: .normalClosure, reason: nil)
      session.invalidateAndCancel()
    }
    return try await withTaskCancellationHandler {
      _ = try await socket.receive()
      let data = try await self.request("Sessions", query: [.init(name: "DeviceId", value: deviceID)])
      let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]]
      let mine = rows?.filter { row in
        row["DeviceId"] as? String == deviceID && row["Client"] as? String == "Jukebox iOS"
          && playlistTrackKey(row["UserId"] as? String ?? "") == playlistTrackKey(account.userId)
      }
      guard mine?.count == 1, let id = mine?.first?["Id"] as? String, JellyfinID.valid(id)
      else { throw TransferError.account }
      let sessionId = playlistTrackKey(id)
      try Task.checkCancellation()
      try await requestChallenge(sessionId)
      while !Task.isCancelled {
        let payload: Data
        switch try await socket.receive() {
        case .data(let data): payload = data
        case .string(let text): payload = Data(text.utf8)
        @unknown default: continue
        }
        if let nonce = Self.pairingNonce(payload, account: account, binding: binding) {
          return PairingProof(sessionId: sessionId, nonce: nonce)
        }
      }
      throw CancellationError()
    } onCancel: {
      socket.cancel(with: .goingAway, reason: nil)
    }
  }

  nonisolated static func pairingNonce(_ payload: Data, account: SharingAccount, binding: String) -> String? {
    guard let message = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
      message["MessageType"] as? String == "GeneralCommand",
      let command = message["Data"] as? [String: Any], command["Name"] as? String == "DisplayMessage",
      let user = command["ControllingUserId"] as? String,
      playlistTrackKey(user) == playlistTrackKey(account.userId),
      let arguments = command["Arguments"] as? [String: Any],
      arguments["JukeboxInvite"] as? String == binding,
      let challenge = arguments["JukeboxPair"] as? String, DesktopInvitation.validSecret(challenge)
    else { return nil }
    return challenge
  }
}
