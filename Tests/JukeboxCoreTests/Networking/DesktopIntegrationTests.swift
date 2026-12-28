#if DESKTOP_COMPANION_TEST && os(macOS)
  import XCTest

  @testable import JukeboxCore

  private struct SyntheticLoopback: HTTPTransport {
    let port: UInt16
    let live = LiveHTTP(maximumBytes: DesktopClient.rankingLimit, resourceTimeout: 5)

    func send(_ request: URLRequest) async throws -> HTTPReply {
      guard port >= 1024, let url = request.url else { throw ClientError.invalidServer }
      let query = url.query.map { "?" + $0 } ?? ""
      guard query.isEmpty || (url.path == "/api/v1/playback/queue" && query.wholeMatch(
        of: /\?offset=[0-9]+&limit=99&revision=[0-9]+/) != nil),
        url.absoluteString == "https://example.test" + url.path + query,
        ["/api/v1/listening/rankings", "/api/v1/listening/sync", "/api/v1/pair", "/api/v1/pair/challenge", "/api/v1/playback", "/api/v1/playback/queue",
          "/api/v1/playback/presence", "/api/v1/playback/command", "/api/v1/transfer/prepare", "/api/v1/transfer/commit"]
          .contains(url.path) || (url.path == "/api/v1/transfer/" + url.lastPathComponent
            && UUID(uuidString: url.lastPathComponent) != nil) else { throw ClientError.invalidServer }
      var local = request
      local.url = URL(string: "http://127.0.0.1:\(port)" + url.path + query)
      let result = try await live.send(local)
      print(request.httpMethod ?? "", url.path.hasPrefix("/api/v1/transfer/") ? "transfer" : url.path, result.status)
      return result
    }
  }

  @MainActor final class DesktopIntegrationTests: XCTestCase {
    struct Handshake: Decodable {
      var port: UInt16
      var invitation: String
    }

    private func connect(stock: JellyfinClient? = nil, shareRankings: Bool = false) async throws -> (DesktopClient, DesktopPairing) {
      let path = try XCTUnwrap(ProcessInfo.processInfo.environment["JUKEBOX_COMPANION_HANDSHAKE"])
      let data = try Data(contentsOf: URL(filePath: path))
      let handshake = try JSONDecoder().decode(Handshake.self, from: data)
      let invitation = try XCTUnwrap(DesktopInvitation(handshake.invitation))
      let client = DesktopClient(transport: SyntheticLoopback(port: handshake.port))
      let identity: SharingAccount
      let proof: PairingProof
      if let stock {
        identity = try await stock.transferIdentity()
        proof = try await stock.pairingChallenge(account: identity, binding: invitation.binding) { id in
          try await client.challenge(invitation, account: identity, sessionId: id)
        }
      } else {
        identity = SharingAccount(serverId: String(repeating: "1", count: 32), userId: String(repeating: "2", count: 32))
        let id = String(repeating: "6", count: 32)
        try await client.challenge(invitation, account: identity, sessionId: id)
        let file = URL(filePath: path).deletingLastPathComponent().appendingPathComponent("nonce")
        let nonce = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        proof = PairingProof(sessionId: id, nonce: nonce)
      }
      return (client, try await client.pair(invitation, account: identity, challenge: proof, shareRankings: shareRankings))
    }

    func testPairingThroughStockServerAndDesktop() async throws {
      let env = ProcessInfo.processInfo.environment
      let port = try XCTUnwrap(env["JUKEBOX_FIXTURE_PORT"].flatMap(UInt16.init))
      let password = try XCTUnwrap(env["JUKEBOX_FIXTURE_PASSWORD"])
      let auth = JellyfinAuthentication(server: try ServerAddress("http://127.0.0.1:\(port)"), deviceID: UUID().uuidString)
      let alternate = env["JUKEBOX_OTHER_TEST_USER"] == "1"
      let (user, token) = try await auth.password(username: alternate ? "Other" : "Listener", password: password)
      let phone = try JellyfinClient(connection: user, token: token, deviceID: auth.deviceID)
      if alternate {
        do {
          let (client, pairing) = try await connect(stock: phone)
          try await client.unpair(pairing)
          XCTFail("Desktop accepted another Jellyfin account")
        } catch TransferError.account {}
        return
      }
      let (client, pairing) = try await connect(stock: phone)
      let snapshot = try await client.snapshot(pairing)
      XCTAssertNotNil(snapshot.output)
      try await client.unpair(pairing)
    }

    func testLiveTotalsOnlyCanLaterEnableHistoryOnPhone() async throws {
      let (client, pairing) = try await connect(shareRankings: false)
      XCTAssertEqual(pairing.rankingsManagedByPhone, true)
      let phone = ListeningDevice(deviceId: playlistTrackKey(UUID().uuidString), name: "iPhone", kind: .phone,
        days: [.init(date: ListeningDay.key(.now), listenedMs: 85_000)])
      let report = try await client.listening(phone, pairing: pairing)
      XCTAssertEqual(report.rankingsManagedByPhone, true)
      XCTAssertEqual(report.rankingsShared, false)
      XCTAssertEqual(report.devices.flatMap(\.days).reduce(0) { $0 + $1.listenedMs }, 210_000)
      let peers = Set(report.devices.map(\.id)).subtracting([phone.id])
      let shared = try await client.rankings(ListeningItems(), phone: phone, peers: peers, pairing: pairing)
      XCTAssertTrue(shared.enabled)
      let later = try await client.listening(phone, pairing: pairing)
      XCTAssertEqual(later.rankingsShared, true)
      try await client.unpair(pairing)
    }

    func testLiveListeningTimeIsScopedAndIdempotent() async throws {
      let (client, pairing) = try await connect(shareRankings: true)
      XCTAssertEqual(pairing.rankingsManagedByPhone, true)
      let date = ListeningDay.key(.now)
      let id = playlistTrackKey(UUID().uuidString)
      func phone(_ time: Int) -> ListeningDevice {
        .init(deviceId: id, name: "This iPhone", kind: .phone, days: [.init(date: date, listenedMs: time)])
      }
      for value in [61_000, 61_000, 30_000, 85_000] {
        let devices = try await client.listening(phone(value), pairing: pairing).devices
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices.first(where: { $0.kind == .desktop })?.days,
          [ListeningDay(date: date, listenedMs: 125_000)])
        XCTAssertEqual(devices.first(where: { $0.id == id })?.days, phone(max(value, 61_000)).days)
      }
      let totals = try await client.listening(phone(85_000), pairing: pairing)
      XCTAssertEqual(totals.rankingsEnabled, true)
      XCTAssertEqual(totals.rankingsManagedByPhone, true)
      XCTAssertEqual(totals.rankingsShared, false)
      let peers = Set(totals.devices.map(\.id)).subtracting([id])
      let local = ListeningItem(date: date, itemId: String(repeating: "a", count: 32), listenedMs: 85_000, plays: 2)
      let history = ListeningItems(items: [local])
      let noChanges = await history.changes(since: history)
      for upload in [history, history, noChanges] {
        let shared = try await client.rankings(upload, phone: phone(85_000), peers: peers, pairing: pairing)
        XCTAssertTrue(shared.enabled)
        let device = try XCTUnwrap(shared.devices.first)
        XCTAssertEqual(shared.devices.count, 1)
        XCTAssertEqual(device.items.count, 2)
        XCTAssertEqual(device.items.first { $0.itemId == local.itemId }?.plays, 1)
        XCTAssertEqual(device.items.reduce(0) { $0 + $1.listenedMs }, 125_000)
      }
      let active = try await client.listening(phone(85_000), pairing: pairing)
      XCTAssertEqual(active.rankingsShared, true)
      let removed = try await client.rankings(nil, phone: phone(85_000), peers: peers, pairing: pairing)
      XCTAssertFalse(removed.enabled)
      XCTAssertTrue(removed.devices.isEmpty)
      let cleared = try await client.listening(phone(85_000), pairing: pairing)
      XCTAssertEqual(cleared.rankingsEnabled, true)
      XCTAssertEqual(cleared.rankingsShared, false)
      XCTAssertEqual(cleared.devices.flatMap(\.days).reduce(0) { $0 + $1.listenedMs }, 210_000)
      let wrong = ["serverId": String(repeating: "1", count: 32),
        "userId": String(repeating: "3", count: 32), "deviceId": id, "days": []] as [String: Any]
      do {
        _ = try await client.send("POST", "listening/sync", pairing: pairing,
          body: JSONSerialization.data(withJSONObject: wrong))
        XCTFail("Another account must never receive listening time")
      } catch TransferError.permission {}
      try await client.unpair(pairing)
      do {
        _ = try await client.listening(phone(90_000), pairing: pairing)
        XCTFail("Listening time remained visible after unpairing")
      } catch TransferError.revoked {}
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
      let accessAfterMove = try XCTUnwrap(final.transfer)
      let page = try await client.queue(pairing, version: session.queue.id, offset: 0)
      XCTAssertEqual(page.upNext.map(\.id), session.upNext.map(\.id))
      let report = PhonePresence(serverId: accessAfterMove.serverId, userId: accessAfterMove.userId,
        status: .stopped, phoneState: "phone-1", output: .desktop)
      let reply = try await client.presence(report, pairing: pairing)
      XCTAssertEqual(reply.output, .desktop)
      let next = try DesktopCommand(.transport(.next), access: accessAfterMove, current: session.current.id)
      let advanced = try await client.command(next, pairing: pairing)
      let duplicate = try await client.command(next, pairing: pairing)
      guard case .active(let second) = advanced.playback, case .active(let retry) = duplicate.playback
      else { return XCTFail() }
      XCTAssertEqual(second.current.title, "Pale Blue")
      XCTAssertEqual(second.current.id, retry.current.id)
      let seek = try DesktopCommand(.seek(74000), access: XCTUnwrap(duplicate.transfer))
      let moved = try await client.command(seek, pairing: pairing)
      guard case .active(let sought) = moved.playback else { return XCTFail() }
      XCTAssertEqual(sought.positionMs, 74000, accuracy: 1000)
      let pause = try DesktopCommand(.transport(.pause), access: XCTUnwrap(moved.transfer), current: sought.current.id)
      var updated = try await client.command(pause, pairing: pairing)
      guard case .active(let held) = updated.playback else { return XCTFail() }
      XCTAssertEqual(held.current.id, sought.current.id)
      XCTAssertEqual(held.status, .paused)
      var previous = held.upNext.map(\.id)
      XCTAssertFalse(previous.isEmpty)
      for (index, action) in [PlaybackAction.QueueEdit.append, .playNext].enumerated() {
        let edit = try DesktopCommand(.items(action, [song.itemId]), access: XCTUnwrap(updated.transfer))
        updated = try await client.command(edit, pairing: pairing)
        guard case .active(let edited) = updated.playback else { return XCTFail() }
        XCTAssertEqual(edited.current.id, sought.current.id)
        XCTAssertEqual(edited.status, .paused)
        XCTAssertEqual(edited.positionMs, held.positionMs)
        let queue = try await client.queue(pairing, version: edited.queue.id, offset: 0)
        XCTAssertEqual(queue.upNext.count, sought.upNext.count + index + 1)
        let ids = queue.upNext.map(\.id)
        XCTAssertEqual(Set(ids).count, queue.upNext.count)
        XCTAssertEqual(Array(action == .append ? ids.dropLast() : ids.dropFirst()), previous)
        let added = try XCTUnwrap(action == .append ? queue.upNext.last : queue.upNext.first)
        XCTAssertEqual(added.source, first.current.source)
        XCTAssertEqual(queue.upNext.first?.source, first.current.source)
        previous = ids
      }
      try await client.unpair(pairing)
      do {
        _ = try await client.snapshot(pairing)
        XCTFail("The removed device still has access")
      } catch ClientError.unauthorized {}
    }
  }
#endif
