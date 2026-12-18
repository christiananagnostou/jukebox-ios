#if DESKTOP_COMPANION_TEST && os(macOS)
  import XCTest

  @testable import JukeboxCore

  private struct SyntheticLoopback: HTTPTransport {
    let port: UInt16
    let live = LiveHTTP(maximumBytes: 65_536, resourceTimeout: 5)

    func send(_ request: URLRequest) async throws -> HTTPReply {
      guard port >= 1024, let url = request.url,
        url.absoluteString == "https://example.test" + url.path,
        ["/api/v1/pair", "/api/v1/playback", "/api/v1/transfer/prepare", "/api/v1/transfer/commit"]
          .contains(url.path) || (url.path == "/api/v1/transfer/" + url.lastPathComponent
            && UUID(uuidString: url.lastPathComponent) != nil) else { throw ClientError.invalidServer }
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

    private func connect() async throws -> (DesktopClient, DesktopPairing) {
      let path = try XCTUnwrap(ProcessInfo.processInfo.environment["JUKEBOX_COMPANION_HANDSHAKE"])
      let data = try Data(contentsOf: URL(filePath: path))
      let handshake = try JSONDecoder().decode(Handshake.self, from: data)
      let invitation = try XCTUnwrap(DesktopInvitation(handshake.invitation))
      let client = DesktopClient(transport: SyntheticLoopback(port: handshake.port))
      return (client, try await client.pair(invitation))
    }

    func testLiveTransfersPreserveRepeatedEntriesAndPauseClock() async throws {
      let (client, pairing) = try await connect()
      let initial = try await client.snapshot(pairing)
      guard case .active(let first) = initial.playback else { return XCTFail() }
      let access = try XCTUnwrap(initial.transfer)
      let song = try XCTUnwrap(access.song(first.current))
      let pull = DesktopTransfer(client: client, pairing: pairing, request: TransferRequest(
        access: access, song: song, entry: first.current.entryId))
      let prepared = try await pull.prepare()
      XCTAssertEqual(prepared.positionMs, 102_000)
      let received = try await pull.commit(prepared, positionMs: nil)
      XCTAssertEqual(received.positionMs, 103_271)
      XCTAssertEqual(received.nextItemIds.count, 2)
      XCTAssertEqual(received.nextItemIds.last, song.itemId)
      let paused = try await client.snapshot(pairing)
      let target = try XCTUnwrap(paused.transfer)
      XCTAssertNotEqual(target, access)
      let push = DesktopTransfer(client: client, pairing: pairing, request: TransferRequest(
        access: target, item: song.itemId, position: received.positionMs, next: received.nextItemIds))
      let ready = try await push.prepare()
      let result = try await push.commit(ready, positionMs: 104_500)
      XCTAssertEqual(result.positionMs, 104_500)
      let status = try await client.send("GET", "transfer/" + push.request.requestId, pairing: pairing)
      XCTAssertEqual(try JSONDecoder().decode(TransferReceipt.self, from: status), result)
      let final = try await client.snapshot(pairing)
      guard case .active(let session) = final.playback else { return XCTFail() }
      XCTAssertEqual(session.current.source, first.current.source)
      XCTAssertEqual(session.upNext.map(\.source), first.upNext.map(\.source))
      XCTAssertNotEqual(session.current.entryId, session.upNext.last?.entryId)
      try await client.unpair(pairing)
    }

    func testLivePairingRepeatedEntryAndRevocation() async throws {
      let (client, pairing) = try await connect()
      do {
        let snapshot = try await client.snapshot(pairing).playback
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
        _ = try await client.snapshot(pairing)
        XCTFail("The removed device still has access")
      } catch ClientError.unauthorized {}
    }
  }
#endif
