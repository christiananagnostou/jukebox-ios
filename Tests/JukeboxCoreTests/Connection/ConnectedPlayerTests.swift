import XCTest

@testable import JukeboxCore

@MainActor final class ConnectedPlayerTests: XCTestCase, StoreTestSupport {
  private var link: DesktopInvitation {
    DesktopInvitation("jukebox://pair?v=1&origin=https%3A%2F%2Fexample.test#" + String(repeating: "a", count: 64))!
  }

  private func fields(_ data: Data?) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
  }

  private func contract() throws -> [String: Any] {
    let file = try XCTUnwrap(Bundle.module.url(forResource: "devices-v1", withExtension: "json", subdirectory: "Fixtures"))
    return try fields(Data(contentsOf: file))
  }

  private func data(_ value: Any?) throws -> Data {
    try JSONSerialization.data(withJSONObject: XCTUnwrap(value))
  }

  private func snapshot(_ output: String = "desktop", playing: Bool = true) throws -> [String: Any] {
    let raw = try data(contract()["playback"])
    let mock = String(decoding: raw, as: UTF8.self)
      .replacingOccurrences(of: String(repeating: "1", count: 32), with: "invented-server")
      .replacingOccurrences(of: String(repeating: "2", count: 32), with: "invented-listener")
      .replacingOccurrences(of: String(repeating: "3", count: 32), with: "fixture-track-0")
      .replacingOccurrences(of: String(repeating: "4", count: 32), with: "fixture-track-1")
    var result = try fields(Data(mock.utf8))
    result["output"] = output
    result["positionMs"] = 2100
    result["status"] = playing ? "playing" : "paused"
    return result
  }

  private func setup(_ replies: [(Int, [String: Any])]) async throws -> (PlayerStore, DriverSpy, LinkedDesktop, ScriptedHTTP) {
    let values = [(200, ["deviceName": "Studio", "token": String(repeating: "b", count: 64)])] + replies
    let http = ScriptedHTTP(replies: try values.map { HTTPReply(data: try data($0.1), status: $0.0) })
    let desktop = LinkedDesktop(account: "invented", vault: MemoryVault(), transport: http)
    let (phone, driver) = memoryPlayer()
    await phone.enterFixture(service: FixtureCatalog(source: temporaryFixtureURL()), desktop: desktop)
    await phone.browser?.loadLibraries()
    await desktop.restore()
    await desktop.pair(link, catalog: phone.transferCatalog)
    return (phone, driver, desktop, http)
  }

  func testWireCommandsAndRequestsMatchBothClients() throws {
    XCTAssertEqual(PhonePresence.label("Side\nA\t•\u{0}B"), "Side A • B")
    XCTAssertLessThanOrEqual(PhonePresence.label(String(repeating: "🎶", count: 800)).utf8.count, 2048)
    let fixture = try contract()
    let decoder = JSONDecoder()
    let state = try decoder.decode(DesktopSnapshot.self, from: data(fixture["playback"]))
    XCTAssertEqual(state.output, .desktop)
    let access = try XCTUnwrap(state.transfer)
    let id = try XCTUnwrap(UUID(uuidString: "d88927be-6788-4f05-93a6-bad1f8bc1cfa"))
    let first = String(repeating: "3", count: 32)
    let items = [first, String(repeating: "4", count: 32), first]
    let commands = try [
      DesktopCommand(.next, access: access, id: id, entryId: "context-7-1"),
      DesktopCommand(.seek, access: access, id: id, positionMs: 74000),
      DesktopCommand(.playEntry, access: access, id: id, entryId: "context-7-2"),
      DesktopCommand(.playItems, access: access, id: id, itemIds: items)
    ]
    for command in commands {
      let body = try fields(JSONEncoder().encode(command))
      XCTAssertEqual(body as NSDictionary, fixture[command.action.rawValue] as? NSDictionary)
    }
    for key in ["presenceReply", "phoneCommand"] {
      let reply = try decoder.decode(PresenceReply.self, from: data(fixture[key]))
      let request = try XCTUnwrap(reply.request)
      XCTAssertTrue(request.matches(access, state: "phone-2"))
      XCTAssertFalse(request.matches(access, state: "stale"))
    }
    XCTAssertThrowsError(try DesktopCommand(.playItems, access: access, itemIds: Array(repeating: first, count: 10001)))
    XCTAssertThrowsError(try DesktopCommand(.seek, access: access, positionMs: -1))
    XCTAssertThrowsError(try DesktopCommand(.playEntry, access: access))
  }

  func testChallengeChecksSenderRecipientAndOneTimeBinding() throws {
    let me = SharingAccount(serverId: "server", userId: "listener")
    let nonce = String(repeating: "d", count: 64)
    let message = try data(["MessageType": "GeneralCommand", "Data": ["Name": "DisplayMessage",
      "ControllingUserId": me.userId, "Arguments": ["JukeboxInvite": link.binding, "JukeboxPair": nonce]]])
    XCTAssertEqual(JellyfinClient.pairingNonce(message, account: me, binding: link.binding), nonce)
    XCTAssertNil(JellyfinClient.pairingNonce(message, account: me, binding: "expired"))
    let other = SharingAccount(serverId: "server", userId: "other")
    XCTAssertNil(JellyfinClient.pairingNonce(message, account: other, binding: link.binding))
    XCTAssertFalse(link.proof(nonce: nonce).contains(nonce))
  }

  func testMacIsThePlayerWithoutReplacingTheSavedQueueOrStartingPhoneAudio() async throws {
    let active = try snapshot()
    let paused = try snapshot(playing: false)
    let (phone, driver, desktop, http) = try await setup([
      (200, active), (200, ["output": "desktop"]), (200, paused), (200, active), (200, active), (200, active)
    ])
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    phone.playItems(tracks, library: "fixture-music")
    try await wait { phone.playing }
    let queue = phone.queue.entries
    await desktop.refresh(player: phone)
    XCTAssertFalse(phone.playbackRequested)
    XCTAssertTrue(phone.macSelected)
    XCTAssertTrue(phone.outputRequested)
    let occurrence = try XCTUnwrap(phone.outputEntry?.id)
    phone.toggleOutput()
    try await wait { !desktop.commandBusy }
    XCTAssertFalse(phone.outputRequested)
    XCTAssertEqual(phone.outputEntry?.id, occurrence)
    phone.seekOutput(3.25, occurrence: occurrence)
    try await wait { !desktop.commandBusy }
    phone.playItems((0..<7790).map { tracks[$0 % 2] }, library: "fixture-music")
    try await wait { !desktop.commandBusy }
    phone.enqueue(tracks[1], next: true)
    try await wait { !desktop.commandBusy }
    let requests = await http.requests.filter { $0.url?.lastPathComponent == "command" }
    let commands = try requests.map { try fields($0.httpBody) }
    XCTAssertEqual(commands.compactMap { $0["action"] as? String }, ["pause", "seek", "playItems", "playNext"])
    guard commands.count == 4 else { return }
    XCTAssertEqual(commands[1]["positionMs"] as? Int, 3250)
    XCTAssertEqual(commands[2]["itemIds"] as? [String], (0..<7790).map { tracks[$0 % 2].id })
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(queue, phone.queue.entries)
  }

  func testPresenceRefusesWrongAccountWithoutSharingTitlesOrPausing() async throws {
    let foreign = try contract()
    let (phone, _, desktop, http) = try await setup([(200, XCTUnwrap(foreign["playback"] as? [String: Any]))])
    phone.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
    try await wait { phone.playing }
    await desktop.refresh(player: phone)
    XCTAssertNil(desktop.access)
    XCTAssertNil(desktop.remote.current)
    XCTAssertFalse(phone.macSelected)
    XCTAssertTrue(phone.playing)
    let paths = await http.paths
    XCTAssertEqual(paths, ["/api/v1/pair", "/api/v1/playback"])
  }

  func testRequestsOnThePhoneAreBoundToOneOccurrenceAndAcknowledgedOnce() async throws {
    let state = try snapshot("phone", playing: false)
    let (phone, _, desktop, http) = try await setup([])
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    phone.playItems([tracks[0], tracks[1], tracks[0]], library: "fixture-music")
    try await wait { phone.playing }
    let initialState = phone.phoneState
    let requestID = UUID().uuidString.lowercased()
    let command: [String: Any] = ["sessionId": "session-1", "revision": 7, "generation": 9,
      "direction": "command", "action": "next", "requestId": requestID, "phoneState": initialState]
    let same: [String: Any] = ["output": "phone", "request": command]
    var stale = command
    stale["requestId"] = UUID().uuidString.lowercased()
    let old: [String: Any] = ["output": "phone", "request": stale]
    for reply in [same, same, old] {
      await http.enqueueDeviceReplies(try [state, reply, ["output": "phone"]].map {
        HTTPReply(data: try data($0), status: 200)
      })
      await desktop.refresh(player: phone)
      try await wait { phone.playing && phone.queue.index == 1 }
    }
    let reports = await http.requests.filter { $0.url?.lastPathComponent == "presence" }
    let fields = try reports.map { try self.fields($0.httpBody) }
    XCTAssertEqual(fields.compactMap { $0["ackSucceeded"] as? Bool }, [true, true, false])
    XCTAssertEqual(fields.first?["nextItemIds"] as? [String], [tracks[1].id, tracks[0].id])
    XCTAssertNotEqual(phone.phoneState, initialState)
    XCTAssertEqual(phone.queue.index, 1)
  }

  func testAppendAndPlayNextRespectQueueOrderAndLeaveAudioRunning() async throws {
    let state = try snapshot("phone", playing: false)
    let (phone, driver, desktop, _) = try await setup([(200, state), (200, ["output": "phone"])])
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    phone.playItems([tracks[0], tracks[1]], library: "fixture-music")
    try await wait { phone.playing }
    await desktop.refresh(player: phone)
    let access = try XCTUnwrap(desktop.access)
    for (action, items) in [(PlaybackAction.append, [tracks[0], tracks[1]]), (.playNext, [tracks[2]])] {
      let request = PhoneRequest(requestId: UUID(), direction: .command, sessionId: access.sessionId,
        revision: access.revision, generation: access.generation, phoneState: phone.phoneState, action: action,
        positionMs: nil, itemIds: items.map(\.id))
      try await phone.handlePhoneCommand(request, access: access)
    }
    XCTAssertTrue(phone.playing)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(phone.queue.entries.map(\.track.id), [0, 2, 1, 0, 1].map { tracks[$0].id })
    XCTAssertEqual(Set(phone.queue.entries.map(\.id)).count, 5)
  }

  func testDelayedResponseAfterSignOutCannotChangePlayback() async throws {
    let (phone, _, desktop, http) = try await setup([(200, snapshot()), (200, ["output": "desktop"]), (200, snapshot())])
    await desktop.refresh(player: phone)
    await http.holdNext("command")
    phone.advanceOutput(forward: true)
    try await wait { await http.waiting }
    await phone.logout()
    await http.release()
    await Task.yield()
    XCTAssertNil(phone.outputEntry)
    XCTAssertNil(desktop.remote.current)
    XCTAssertNil(desktop.access)
    XCTAssertEqual(desktop.phase, .unpaired)
  }

  func testUnsharedMacTrackDoesNotEndPairingOrLeakPhoneMetadata() async throws {
    let (phone, _, desktop, http) = try await setup([
      (200, ["status": "stopped"]), (200, snapshot()), (200, ["output": "desktop"])
    ])
    await desktop.refresh(player: phone)
    XCTAssertNil(desktop.access)
    XCTAssertEqual(desktop.phase, .paired)
    XCTAssertNil(phone.outputEntry)
    let paths = await http.paths
    XCTAssertEqual(paths, ["/api/v1/pair", "/api/v1/playback"])
    await desktop.refresh(player: phone)
    XCTAssertTrue(phone.macSelected)
    XCTAssertNotNil(phone.outputEntry)
  }

  func testNoLocalFallbackOnDisconnectAndRevocationRemovesRemotePlayer() async throws {
    let (phone, driver, desktop, _) = try await setup([
      (200, snapshot()), (200, ["output": "desktop"]), (503, [:]), (401, [:])
    ])
    await desktop.refresh(player: phone)
    await desktop.refresh(player: phone)
    XCTAssertTrue(phone.macSelected)
    XCTAssertFalse(phone.outputRequested)
    phone.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
    XCTAssertEqual(driver.starts, 0)
    XCTAssertNil(phone.current)
    await desktop.refresh(player: phone)
    XCTAssertFalse(phone.macSelected)
    XCTAssertNil(phone.outputEntry)
    XCTAssertEqual(desktop.phase, .unpaired)
  }
}

private extension ScriptedHTTP {
  func enqueueDeviceReplies(_ values: [HTTPReply]) { replies.append(contentsOf: values) }
}
