import Observation
import Synchronization
import XCTest

@testable import JukeboxCore

@MainActor extension StoreTestSupport {
  var link: DesktopInvitation {
    DesktopInvitation("jukebox://pair?v=1&origin=https%3A%2F%2Fexample.test#" + String(repeating: "a", count: 64))!
  }

  func pairedPhone(_ http: ScriptedHTTP) async -> (PlayerStore, DriverSpy, LinkedDesktop) {
    let desktop = LinkedDesktop(account: "invented", vault: MemoryVault(), transport: http)
    let (phone, driver) = memoryPlayer()
    await phone.enterFixture(service: FixtureCatalog(source: temporaryFixtureURL()), desktop: desktop)
    await phone.browser?.loadLibraries()
    await desktop.restore()
    await desktop.pair(link, catalog: phone.transferCatalog)
    return (phone, driver, desktop)
  }
}

@MainActor final class ConnectedPlayerTests: XCTestCase, StoreTestSupport {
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
    let (phone, driver, desktop) = await pairedPhone(http)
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
      DesktopCommand(.transport(.next), access: access, id: id, current: "context-7-1"),
      DesktopCommand(.seek(74000), access: access, id: id),
      DesktopCommand(.playEntry("context-7-2"), access: access, id: id),
      DesktopCommand(.items(.playItems, items), access: access, id: id)
    ]
    for command in commands {
      let body = try fields(JSONEncoder().encode(command))
      XCTAssertEqual(body as NSDictionary, fixture[command.action] as? NSDictionary)
    }
    for key in ["presenceReply", "phoneCommand"] {
      let reply = try decoder.decode(PresenceReply.self, from: data(fixture[key]))
      let request = try XCTUnwrap(reply.request)
      XCTAssertTrue(request.matches(access, state: "phone-2"))
      XCTAssertFalse(request.matches(access, state: "stale"))
    }
    XCTAssertThrowsError(try DesktopCommand(.items(.playItems, Array(repeating: first, count: 10001)), access: access))
    XCTAssertThrowsError(try DesktopCommand(.seek(-1), access: access))
    XCTAssertThrowsError(try DesktopCommand(.playEntry(""), access: access))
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
    try await wait { !desktop.busy }
    XCTAssertFalse(phone.outputRequested)
    XCTAssertEqual(phone.outputEntry?.id, occurrence)
    phone.seekOutput(3.25, occurrence: occurrence)
    try await wait { !desktop.busy }
    phone.playItems((0..<7790).map { tracks[$0 % 2] }, library: "fixture-music")
    try await wait { !desktop.busy }
    phone.enqueue(tracks[1], next: true)
    try await wait { !desktop.busy }
    let requests = await http.requests.filter { $0.url?.lastPathComponent == "command" }
    let commands = try requests.map { try fields($0.httpBody) }
    guard commands.count == 4 else { return XCTFail("Expected four commands, got \(commands.count)") }
    XCTAssertEqual(try commands.map { try XCTUnwrap($0["action"] as? String) },
      ["pause", "seek", "playItems", "playNext"])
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

  func testPreviewFromAnotherAccountCannotAppearInAPairedQueue() async throws {
    var state = try snapshot()
    let foreign = try XCTUnwrap(contract()["playback"] as? [String: Any])
    state["upNext"] = try XCTUnwrap(foreign["upNext"])
    let (phone, _, desktop, http) = try await setup([(200, state)])
    await desktop.refresh(player: phone)
    XCTAssertNil(desktop.access)
    XCTAssertNil(desktop.remote.queue)
    let paths = await http.paths
    XCTAssertEqual(paths, ["/api/v1/pair", "/api/v1/playback"])
  }

  func testPositionOnlyUpdatesLeaveRemoteQueueObserversAlone() async throws {
    let (phone, _, desktop, _) = try await setup([])
    let catalog = try XCTUnwrap(phone.transferCatalog)
    let remote = desktop.remote
    var payload = try snapshot()
    func update() throws {
      let decoded = try JSONDecoder().decode(DesktopSnapshot.self, from: data(payload))
      try remote.accept(decoded.playback, access: XCTUnwrap(decoded.transfer), catalog: catalog)
    }
    try update()
    let invalidations = Mutex(0)
    _ = withObservationTracking { remote.queue } onChange: { invalidations.withLock { $0 += 1 } }
    for tick in 1...100 {
      payload["positionMs"] = 2100 + tick
      try update()
    }
    XCTAssertEqual(invalidations.withLock { $0 }, 0)
    XCTAssertGreaterThanOrEqual(remote.position, 2.2)
    payload["upNext"] = []
    try update()
    XCTAssertEqual(invalidations.withLock { $0 }, 1)
  }

  func testOverlappingRefreshesUseOnlyOneSnapshotAndPresence() async throws {
    let (phone, _, desktop, http) = try await setup([(200, snapshot()), (200, ["output": "desktop"])])
    await http.holdNext("playback")
    let refresh = Task { await desktop.refresh(player: phone) }
    try await wait { await http.waiting }
    for _ in 0..<8 { await desktop.refresh(player: phone) }
    await http.release()
    await refresh.value
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/playback") }.count, 1)
    XCTAssertEqual(paths.filter { $0.hasSuffix("/presence") }.count, 1)
    XCTAssertTrue(phone.macSelected)
  }

  func testPauseWinsOverAnOlderPlayingSnapshotEvenIfTransportIgnoresCancellation() async throws {
    let playing = try snapshot()
    let (phone, driver, desktop, http) = try await setup([
      (200, playing), (200, ["output": "desktop"]), (200, playing), (200, snapshot(playing: false))
    ])
    await desktop.refresh(player: phone)
    await http.holdNext("playback")
    let late = Task { await desktop.refresh(player: phone) }
    try await wait { await http.waiting }
    phone.toggleOutput()
    try await wait { !desktop.busy }
    await http.release()
    await late.value
    XCTAssertTrue(phone.macSelected)
    XCTAssertFalse(phone.outputRequested)
    XCTAssertEqual(driver.starts, 0)
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/command") }.count, 1)
    XCTAssertEqual(paths.filter { $0.hasSuffix("/presence") }.count, 1)
  }

  func testHideWaitsForOneConfirmedPauseAndNeverTogglesPausedOutput() async throws {
    let (phone, _, desktop, http) = try await setup([
      (200, snapshot()), (200, ["output": "desktop"]), (200, snapshot(playing: false))
    ])
    await desktop.refresh(player: phone)
    let occurrence = try XCTUnwrap(phone.outputEntry?.id)
    await http.holdNext("command")
    var results: [UUID?] = []
    phone.pauseOutputForHiding { results.append($0) }
    try await wait { await http.waiting }
    XCTAssertTrue(results.isEmpty)
    phone.pauseOutputForHiding { results.append($0) }
    XCTAssertEqual(results, [nil], "A second gesture cannot take over a pending pause")
    await http.release()
    try await wait { !desktop.busy }
    XCTAssertEqual(results, [nil, occurrence])
    XCTAssertFalse(phone.outputRequested)
    phone.pauseOutputForHiding { results.append($0) }
    XCTAssertEqual(results, [nil, occurrence, occurrence])
    let commands = await http.requests.filter { $0.url?.lastPathComponent == "command" }
    XCTAssertEqual(try commands.map { try fields($0.httpBody)["action"] as? String }, ["pause"])
  }

  func testHideRefusesFailedUnpausedOrReplacedMacPlayback() async throws {
    var replaced = try snapshot(playing: false)
    var current = try XCTUnwrap(replaced["current"] as? [String: Any])
    current["entryId"] = "another-occurrence"
    replaced["current"] = current
    let replies: [(Int, [String: Any])] = [(503, [:]), (200, try snapshot()), (200, replaced)]
    for reply in replies {
      let (phone, _, desktop, _) = try await setup([
        (200, snapshot()), (200, ["output": "desktop"]), reply
      ])
      await desktop.refresh(player: phone)
      var results: [UUID?] = []
      phone.pauseOutputForHiding { results.append($0) }
      try await wait { !desktop.busy }
      XCTAssertEqual(results, [nil])
    }
  }

  func testMacSeekBackNearStartSendsZeroForTheCurrentOccurrenceOnly() async throws {
    let paused = try snapshot(playing: false)
    let (phone, _, desktop, http) = try await setup([
      (200, paused), (200, ["output": "desktop"]), (200, paused)
    ])
    await desktop.refresh(player: phone)
    let occurrence = try XCTUnwrap(phone.outputEntry?.id)
    phone.seekOutput(1, occurrence: UUID())
    phone.seekOutput(phone.outputPosition - 10, occurrence: occurrence)
    try await wait { !desktop.busy }
    let commands = await http.requests.filter { $0.url?.lastPathComponent == "command" }
    XCTAssertEqual(try commands.map { try fields($0.httpBody)["positionMs"] as? Int }, [0])
  }

  func testQueuePageRetryRejectsRepeatedOccurrencesButKeepsRepeatedSongs() async throws {
    var state = try snapshot()
    state["hasMore"] = true
    let preview = try XCTUnwrap(state["upNext"] as? [[String: Any]])
    var last = state
    var song = preview[1]
    song["entryId"] = "context-7-3"
    last["upNext"] = [song]
    last["hasMore"] = false
    let (phone, _, desktop, http) = try await setup([
      (200, state), (200, ["output": "desktop"]), (200, state), (200, state), (200, last)
    ])
    await desktop.refresh(player: phone)
    let queue = try XCTUnwrap(desktop.remote.queue)
    let pages = DesktopQueuePages()
    await pages.load(queue, from: desktop)
    XCTAssertEqual(pages.phase, .more)
    await pages.load(queue, from: desktop)
    XCTAssertEqual(pages.phase, .failed)
    XCTAssertEqual(pages.entries, queue.upNext)
    pages.retry()
    await pages.load(queue, from: desktop)
    XCTAssertEqual(pages.phase, .complete)
    XCTAssertEqual(pages.entries.map(\.id), ["manual-1", "context-7-2", "context-7-3"])
    XCTAssertEqual(pages.entries.last?.source, queue.current.source)
    let requests = await http.requests.filter { $0.url?.lastPathComponent == "queue" }
    XCTAssertEqual(requests.compactMap { request in
      request.url?.query?.split(separator: "&").first { $0.hasPrefix("offset=") }.map(String.init)
    }, ["offset=0", "offset=2", "offset=2"])
  }

  private func deliver(_ reply: [String: Any], snapshot: [String: Any], to phone: PlayerStore,
    over http: ScriptedHTTP) async throws {
    let desktop = try XCTUnwrap(phone.desktop)
    await http.enqueueDeviceReplies(try [snapshot, reply, ["output": "phone"]].map {
      HTTPReply(data: try data($0), status: 200)
    })
    await desktop.refresh(player: phone)
  }

  func testRequestsOnThePhoneAreBoundToOneOccurrenceAndAcknowledgedOnce() async throws {
    let state = try snapshot("phone", playing: false)
    let (phone, _, _, http) = try await setup([])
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
      try await deliver(reply, snapshot: state, to: phone, over: http)
      try await wait { phone.playing && phone.queue.index == 1 }
    }
    let reports = await http.requests.filter { $0.url?.lastPathComponent == "presence" }
    let fields = try reports.map { try self.fields($0.httpBody) }
    XCTAssertEqual(fields.compactMap { $0["ackSucceeded"] as? Bool }, [true, true, false])
    XCTAssertEqual(fields.first?["nextItemIds"] as? [String], [tracks[1].id, tracks[0].id])
    XCTAssertNotEqual(phone.phoneState, initialState)
    XCTAssertEqual(phone.queue.index, 1)
  }

  func testMacCanPauseAndResumePhoneAndMalformedCommandsDoNothing() async throws {
    let state = try snapshot("phone", playing: false)
    let (phone, driver, desktop, http) = try await setup([])
    phone.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
    try await wait { phone.playing }
    let current = try XCTUnwrap(phone.current?.id)

    func send(_ action: String, position: Int? = nil) async throws {
      var command: [String: Any] = ["sessionId": "session-1", "revision": 7, "generation": 9,
        "direction": "command", "action": action, "requestId": UUID().uuidString, "phoneState": phone.phoneState]
      if let position { command["positionMs"] = position }
      try await deliver(["output": "phone", "request": command], snapshot: state, to: phone, over: http)
      XCTAssertEqual(phone.current?.id, current)
      XCTAssertFalse(desktop.busy)
    }
    try await send("pause")
    XCTAssertEqual(phone.phase, .paused)
    try await send("play", position: 1000)
    XCTAssertEqual(phone.phase, .paused)
    try await send("play")
    XCTAssertEqual(phone.phase, .waiting)
    driver.onEvent?(.state(current, .playing))
    XCTAssertTrue(phone.playing)
    XCTAssertEqual(driver.starts, 1)
    let reports = await http.requests.filter { $0.url?.lastPathComponent == "presence" }
    XCTAssertEqual(try reports.compactMap { try fields($0.httpBody)["ackSucceeded"] as? Bool }, [true, false, true])
  }

  func testAppendAndPlayNextRespectQueueOrderAndLeaveAudioRunning() async throws {
    let state = try snapshot("phone", playing: false)
    let (phone, driver, desktop, _) = try await setup([(200, state), (200, ["output": "phone"])])
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    phone.playItems([tracks[0], tracks[1]], library: "fixture-music")
    try await wait { phone.playing && driver.prepared.count == 2 }
    let prepared = driver.prepared
    await desktop.refresh(player: phone)
    let access = try XCTUnwrap(desktop.access)
    for (action, items) in [(PlaybackAction.QueueEdit.append, [tracks[0], tracks[1]]), (.playNext, [tracks[2]])] {
      let request = PhoneRequest(requestId: UUID(), direction: .command, sessionId: access.sessionId,
        revision: access.revision, generation: access.generation, phoneState: phone.phoneState, action: action.rawValue,
        positionMs: nil, itemIds: items.map(\.id))
      try await phone.handlePhoneCommand(request, access: access)
      if action == .append {
        XCTAssertEqual(driver.prepared, prepared)
      } else {
        XCTAssertFalse(driver.hasPrepared(prepared[1]))
      }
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
    let pending = try XCTUnwrap(desktop.work)
    await phone.logout()
    await http.release()
    await pending.value
    XCTAssertNil(phone.outputEntry)
    XCTAssertNil(desktop.remote.current)
    XCTAssertNil(desktop.access)
    XCTAssertEqual(desktop.phase, .retired)
  }

  func testUnsharedMacTrackDoesNotEndPairingOrLeakPhoneMetadata() async throws {
    let (phone, _, desktop, http) = try await setup([
      (200, ["status": "stopped"]), (200, snapshot()), (200, ["output": "desktop"])
    ])
    await desktop.refresh(player: phone)
    XCTAssertNil(desktop.access)
    XCTAssertNotNil(desktop.pairing)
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
