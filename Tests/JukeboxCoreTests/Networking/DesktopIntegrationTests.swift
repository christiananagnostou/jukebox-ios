#if DESKTOP_COMPANION_TEST && os(macOS)
  import XCTest

  @testable import JukeboxCore

  private struct SyntheticLoopback: HTTPTransport {
    let port: UInt16
    let live = LiveHTTP(maximumBytes: 65_536, resourceTimeout: 5)

    func send(_ request: URLRequest) async throws -> HTTPReply {
      guard port >= 1024, let url = request.url,
        ["https://example.test/api/v1/pair", "https://example.test/api/v1/playback"]
          .contains(url.absoluteString) else { throw ClientError.invalidServer }
      var local = request
      local.url = URL(string: "http://127.0.0.1:\(port)" + url.path)
      return try await live.send(local)
    }
  }

  @MainActor final class DesktopIntegrationTests: XCTestCase {
    struct Handshake: Decodable {
      var port: UInt16
      var invitation: String
    }

    func testLivePairingRepeatedEntryAndRevocation() async throws {
      let path = try XCTUnwrap(ProcessInfo.processInfo.environment["JUKEBOX_COMPANION_HANDSHAKE"])
      let data = try Data(contentsOf: URL(filePath: path))
      let handshake = try JSONDecoder().decode(Handshake.self, from: data)
      let invitation = try XCTUnwrap(DesktopInvitation(handshake.invitation))
      let client = DesktopClient(transport: SyntheticLoopback(port: handshake.port))
      let pairing = try await client.pair(invitation)
      do {
        let snapshot = try await client.playback(pairing)
        guard case .active(let session) = snapshot else { throw ClientError.invalidResponse }
        XCTAssertEqual(session.current.title, "Night Ferry")
        XCTAssertEqual(session.upNext.map(\.title), ["Pale Blue", "Night Ferry"])
        XCTAssertNotEqual(session.current.id, session.upNext.last?.id)
        XCTAssertEqual(session.current.source, session.upNext.last?.source)
        XCTAssertEqual(session.upNext.first?.source, .local)
        XCTAssertFalse(session.hasMore)
      } catch {
        try? await client.unpair(pairing)
        throw error
      }
      try await client.unpair(pairing)
      do {
        _ = try await client.playback(pairing)
        XCTFail("The removed device still has access")
      } catch ClientError.unauthorized {}
    }
  }
#endif
