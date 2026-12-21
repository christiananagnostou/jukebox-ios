import Synchronization
import XCTest

@testable import JukeboxCore

@MainActor final class PlaybackTransferTests: XCTestCase, StoreTestSupport {
  private var link: DesktopInvitation {
    DesktopInvitation("jukebox://pair?v=1&origin=https%3A%2F%2Fexample.test#" + String(repeating: "a", count: 64))!
  }

  private func json(_ data: Data?) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
  }

  private func response(_ object: Any) throws -> HTTPReply {
    try HTTPReply(data: JSONSerialization.data(withJSONObject: object), status: 200)
  }

  private func contract() throws -> [String: Any] {
    let path = try XCTUnwrap(Bundle.module.url(
      forResource: "companion-transfer", withExtension: "json", subdirectory: "Fixtures"))
    return try json(Data(contentsOf: path))
  }

  private var paired: HTTPReply {
    try! response(["deviceName": "Studio", "token": String(repeating: "b", count: 64)])
  }

  func testSharedContractIncludesStoppedTargetAndReconcilesLostCommitWithoutReplaying() async throws {
    let data = try contract()
    for direction in [TransferDirection.toPhone, .toDesktop] {
      let pull = direction == .toPhone
      let fixture = try XCTUnwrap(data[direction.rawValue] as? [String: Any])
      let http = try ScriptedHTTP(replies: [
        paired, response(XCTUnwrap(data[pull ? "playback" : "stopped"])),
        response(XCTUnwrap(fixture["prepared"])), HTTPReply(data: Data(), status: 503),
        response(XCTUnwrap(fixture["committed"]))
      ])
      let client = DesktopClient(transport: http)
      let pairing = try await client.pair(link, account: SharingAccount(
        serverId: String(repeating: "1", count: 32), userId: String(repeating: "2", count: 32)),
        challenge: PairingProof(sessionId: "test", nonce: String(repeating: "d", count: 64)), shareRankings: false)
      let snapshot = try await client.snapshot(pairing)
      let access = try XCTUnwrap(snapshot.transfer)
      let fields = try XCTUnwrap(fixture["prepare"] as? [String: Any])
      let id = try XCTUnwrap(UUID(uuidString: try XCTUnwrap(fields["requestId"] as? String)))
      let request: TransferRequest
      switch snapshot.playback {
      case .active(let current):
        request = TransferRequest(access: access, id: id, song: try XCTUnwrap(access.song(current.current)),
          entry: current.current.entryId)
      case .stopped:
        let first = String(repeating: "3", count: 32)
        request = TransferRequest(access: access, id: id, item: first, position: 102000,
          next: [String(repeating: "4", count: 32), first])
      }
      let transfer = DesktopTransfer(client: client, pairing: pairing, request: request)
      let staged = try await transfer.prepare()
      let receipt = try await transfer.commit(staged, positionMs: pull ? nil : 103271)
      XCTAssertEqual(receipt.positionMs, 103271)
      XCTAssertEqual(receipt.nextItemIds.last, receipt.source.itemId)
      let requests = await http.requests
      XCTAssertEqual(requests.map(\.httpMethod), ["POST", "GET", "POST", "POST", "GET"])
      XCTAssertEqual(requests[4].url?.path, "/api/v1/transfer/" + request.requestId)
      XCTAssertGreaterThan(requests[2].timeoutInterval, 8 + 12)
      XCTAssertGreaterThan(requests[3].timeoutInterval, 12)
      XCTAssertEqual(requests[4].timeoutInterval, 5)
      XCTAssertEqual(try json(requests[2].httpBody) as NSDictionary, fields as NSDictionary)
      XCTAssertEqual(try json(requests[3].httpBody) as NSDictionary, fixture["commit"] as? NSDictionary)
      for request in requests.dropFirst() {
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + String(repeating: "b", count: 64))
        XCTAssertNil(request.url?.query)
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Emby-Token"))
      }
    }
  }

  func testTransferChecksServerAndUserAgainstJellyfinBeforeMoving() async throws {
    let grant = TransferAccess(sessionId: "s", revision: 1, generation: 1, serverId: "server", userId: "listener")
    let account = try Connection(server: ServerAddress("https://fixture.test/base"),
      userID: "listener", username: "Invented")
    let http = ScriptedHTTP([
      (200, ["Id": "listener", "ServerId": "server"]),
      (200, ["Id": "listener"]), (200, ["Id": "server"]),
      (200, ["Id": "listener", "ServerId": "elsewhere"]),
      (200, ["Id": "other", "ServerId": "server"])
    ])
    let client = try JellyfinClient(connection: account, token: "invented", deviceID: "test", transport: http)
    try await client.verifyTransfer(grant)
    try await client.verifyTransfer(grant)
    do {
      try await client.verifyTransfer(grant)
      XCTFail("Accepted another server")
    } catch TransferError.account {}
    do {
      try await client.verifyTransfer(grant)
      XCTFail("Accepted another user")
    } catch ClientError.unauthorized {}
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/System/Info/Public") }.count, 1)
  }

  func testOnlyReuseAudioWhenTheCommittedClockIsSeekable() throws {
    let url = try XCTUnwrap(URL(string: "https://example.test/stream"))
    let flac = MediaSource(url: url, quality: .original, preciseSeekingRequired: true)
    let paused = try flac.starting(at: 103.271)
    XCTAssertFalse(flac.canResumeBuffer(at: 103.271, target: paused))
    XCTAssertTrue(try flac.starting(at: 102).canResumeBuffer(at: 103.271, target: paused))
    let stream = MediaSource(url: url, quality: .high, serverTimeSeek: true, maximumTimeOrigin: 118)
    let initial = try stream.starting(at: 102)
    XCTAssertTrue(try initial.canResumeBuffer(at: 102, target: stream.starting(at: 102)))
    XCTAssertFalse(try initial.canResumeBuffer(at: 103.271, target: stream.starting(at: 103.271)))
    XCTAssertFalse(try stream.starting(at: 119).canResumeBuffer(at: 120, target: stream.starting(at: 120)))
  }

  private enum Mode { case normal, paused, denied, revoked, swapped, wrongAccount, lost, partial, wrongReceipt, missing }
  private func setup(_ mode: Mode = .normal, startsOnPhone: Bool = false) async throws -> (PlayerStore, DriverSpy, LinkedDesktop, ScriptedHTTP) {
    let account = mode == .wrongAccount ? "other" : "invented-listener"
    let grant = #""sessionId":"s","revision":4,"generation":2,"serverId":"invented-server","userId":"\#(account)""#
    let source = #"{"kind":"jellyfin","serverId":"invented-server","userId":"\#(account)","itemId":"fixture-track-0"}"#
    let status = mode == .paused || startsOnPhone ? "paused" : "playing"
    let output = startsOnPhone ? "phone" : "desktop"
    let invitation = paired
    let moved = Mutex<PlaybackOutput?>(nil)
    let http = ScriptedHTTP { request in
      let empty = HTTPReply(data: Data(), status: 503)
      switch request.url?.lastPathComponent {
      case "pair": return invitation
      case "presence": return HTTPReply(data: Data(#"{"output":"\#(output)"}"#.utf8), status: 200)
      case "playback":
        let playingHere = #"{"controls":true,"output":"phone","status":"stopped","transfer":{"sessionId":"s","revision":4,"generation":3,"serverId":"invented-server","userId":"invented-listener"}}"#
        let target = moved.withLock { $0 }
        let selected = target?.rawValue ?? output
        let snapshot = #"{"controls":true,"output":"\#(selected)","status":"\#(status)","sessionId":"s","revision":4,"positionMs":1250,"transfer":{\#(grant)},"current":{"entryId":"first","title":"Night","source":\#(source)},"upNext":[],"hasMore":true}"#
        return HTTPReply(data: Data((target == .phone ? playingHere : snapshot).utf8), status: 200)
      case "prepare", "commit":
        guard let body = request.httpBody,
          let contents = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          let id = contents["requestId"] as? String else { return empty }
        let commit = request.url?.lastPathComponent == "commit"
        if mode == .denied { return HTTPReply(data: Data(), status: 403) }
        if mode == .revoked { return HTTPReply(data: Data(), status: 401) }
        if commit, mode == .lost { return empty }
        let push = contents["positionMs"] != nil
        if commit { moved.withLock { $0 = push ? .desktop : .phone } }
        let second = mode == .missing ? "missing" : "fixture-track-1"
        var response: [String: Any] = [
          "direction": push ? "toDesktop" : "toPhone",
          "requestId": mode == .wrongReceipt ? "other" : id,
          "state": commit ? "committed" : "prepared", "positionMs": commit ? 2725 : 1625,
          "source": ["kind":"jellyfin", "serverId":"invented-server", "userId":account, "itemId":"fixture-track-0"],
          "nextItemIds": [second, "fixture-track-0"], "hasMore": mode == .partial
        ]
        if let next = contents["nextItemIds"] as? [String] {
          response["source"] = contents["source"]
          response["nextItemIds"] = next
        }
        if commit && mode == .swapped { response["nextItemIds"] = ["fixture-track-0"] }
        return HTTPReply(data: try! JSONSerialization.data(withJSONObject: response), status: 200)
      default: return request.httpMethod == "DELETE" ? HTTPReply(data: Data(), status: 204) : empty
      }
    }
    let desktop = LinkedDesktop(account: "invented", vault: MemoryVault(), transport: http)
    let (store, driver) = memoryPlayer()
    await store.enterFixture(service: FixtureCatalog(source: temporaryFixtureURL()), desktop: desktop)
    await store.browser?.loadLibraries()
    await desktop.restore()
    await desktop.pair(link, catalog: store.transferCatalog)
    await desktop.refresh(player: store)
    if mode == .wrongAccount {
      XCTAssertNil(desktop.access)
    } else {
      XCTAssertNotNil(desktop.access)
    }
    return (store, driver, desktop, http)
  }

  private func play(_ store: PlayerStore) async throws {
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    store.playItems([tracks[0], tracks[1], tracks[0]], startAt: 0, library: "fixture-music")
    try await wait { store.playing }
  }

  func testPlayHereStagesSilentlyThenUsesActualClockAndDistinctOccurrences() async throws {
    let (player, driver, desktop, http) = try await setup()
    await http.holdNext("commit")
    let move = Task { await desktop.transfer(.toPhone, player: player) }
    try await wait { await http.waiting }
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(driver.bufferedPositions, [1.625])
    XCTAssertNil(player.current)
    await desktop.transfer(.toPhone, player: player)
    await http.release()
    await move.value
    try await wait { player.playing }
    XCTAssertEqual(driver.startedPositions, [2.725])
    XCTAssertEqual(player.queue.entries.map(\.track.id), ["fixture-track-0", "fixture-track-1", "fixture-track-0"])
    XCTAssertEqual(Set(player.queue.entries.map(\.id)).count, 3)
    XCTAssertEqual(desktop.remote.output, .phone)
  }

  func testMovingWhilePausedPreservesPositionAndNeverStartsPlayback() async throws {
    let (phone, driver, link, http) = try await setup(.paused)
    await link.transfer(.toPhone, player: phone)
    XCTAssertEqual(link.remote.output, .phone)
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(phone.phase, .paused)
    XCTAssertEqual(phone.playbackPosition, 2.725, accuracy: 0.001)
    XCTAssertEqual(phone.queue.entries.map(\.track.id), ["fixture-track-0", "fixture-track-1", "fixture-track-0"])
    await link.transfer(.toDesktop, player: phone)
    XCTAssertEqual(link.remote.output, .desktop)
    let requests = await http.requests
    let prepare = try XCTUnwrap(requests.last { $0.url?.lastPathComponent == "prepare" })
    XCTAssertEqual(try json(prepare.httpBody)["paused"] as? Bool, true)
    XCTAssertEqual(try json(prepare.httpBody)["generation"] as? Int, 3)
    XCTAssertEqual(try json(prepare.httpBody)["positionMs"] as? Int, 2725)
    XCTAssertEqual(driver.starts, 0)
  }

  func testPlayOnMacSamplesClockAfterPauseAndLeavesLocalQueueIntact() async throws {
    let (player, driver, desktop, http) = try await setup(startsOnPhone: true)
    try await play(player)
    let queue = player.queue.entries
    driver.sampledPausePosition = 2.725
    await http.holdNext("prepare")
    let move = Task { await desktop.transfer(.toDesktop, player: player) }
    try await wait { await http.waiting }
    XCTAssertTrue(player.playing)
    await http.release()
    await move.value
    let requests = await http.requests
    let commit = try XCTUnwrap(requests.first { $0.url?.lastPathComponent == "commit" })
    XCTAssertEqual(try json(commit.httpBody)["positionMs"] as? Int, 2725)
    XCTAssertEqual(desktop.remote.output, .desktop)
    XCTAssertEqual(player.queue.entries, queue)
    XCTAssertFalse(player.playbackRequested)
  }

  func testFailedOrUnconfirmedReceiverDoesNotReplaceThePhoneQueue() async throws {
    for mode in [Mode.denied, .swapped, .missing, .wrongAccount, .wrongReceipt, .lost, .normal] {
      let (player, driver, desktop, http) = try await setup(mode, startsOnPhone: true)
      try await play(player)
      let queue = player.queue.entries
      driver.bufferError = mode == .normal ? PlaybackProblem.stalled : nil
      await desktop.transfer(.toPhone, player: player)
      XCTAssertTrue(player.playing)
      XCTAssertEqual(player.queue.entries, queue)
      let paths = await http.paths
      if mode == .wrongAccount { XCTAssertFalse(paths.contains("/api/v1/transfer/prepare")) }
      XCTAssertEqual(paths.filter { $0.hasSuffix("/commit") }.count, mode == .swapped || mode == .lost ? 1 : 0)
    }
  }

  func testInterruptedSendCancelsPreparationBeforeAnyCommit() async throws {
    enum Interruption: CaseIterable { case seek, skip, signOut, cancel }
    for operation in Interruption.allCases {
      let (player, _, desktop, http) = try await setup(startsOnPhone: true)
      try await play(player)
      await http.holdNext("prepare")
      let move = Task { await desktop.transfer(.toDesktop, player: player) }
      try await wait { await http.waiting }
      switch operation {
      case .seek: player.seek(3)
      case .skip: player.next()
      case .signOut: player.addConnection()
      case .cancel: move.cancel()
      }
      await http.release()
      await move.value
      let requests = await http.requests
      XCTAssertFalse(requests.contains { $0.url?.lastPathComponent == "commit" })
      XCTAssertEqual(requests.filter { $0.httpMethod == "DELETE" }.count, 1)
      XCTAssertFalse(desktop.busy)
      if operation == .cancel { XCTAssertTrue(player.playing) }
    }
  }

  func testOnlyDesktopRevocationForgetsThePairing() async throws {
    let (player, _, desktop, _) = try await setup(.revoked)
    await desktop.transfer(.toPhone, player: player)
    XCTAssertEqual(desktop.phase, .unpaired)
    let (phone, driver, mac, _) = try await setup()
    driver.bufferError = ClientError.unauthorized
    await mac.transfer(.toPhone, player: phone)
    XCTAssertNotNil(mac.pairing)
    XCTAssertNil(phone.current)
  }

  func testNativeFailureAfterCommitDoesNotClaimSuccess() async throws {
    let (phone, driver, mac, http) = try await setup()
    driver.startError = PlaybackProblem.nativeStart
    await mac.transfer(.toPhone, player: phone)
    XCTAssertEqual(phone.phase, .failed)
    XCTAssertEqual(mac.activity, .failed(TransferError.interrupted.localizedDescription))
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/commit") }.count, 1)
  }

  func testNewSelectionDuringIncomingCommitWins() async throws {
    let (phone, driver, mac, http) = try await setup(startsOnPhone: true)
    await http.holdNext("commit")
    let move = Task { await mac.transfer(.toPhone, player: phone) }
    try await wait { await http.waiting }
    try await play(phone)
    let original = phone.queue.entries
    await http.release()
    await move.value
    XCTAssertEqual(phone.queue.entries, original)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(mac.activity, .failed(TransferError.interrupted.localizedDescription))
  }

  func testPartialQueueRequiresExplicitConsentAndLostAckNeverRestartsPhone() async throws {
    let (player, driver, desktop, http) = try await setup(.partial)
    await desktop.transfer(.toPhone, player: player)
    guard case .limited(let review) = desktop.activity else { return XCTFail() }
    XCTAssertEqual(driver.starts, 0)
    let requests = await http.requests
    XCTAssertEqual(requests.last?.httpMethod, "DELETE")
    await desktop.transfer(.toPhone, player: player, accepting: review)
    try await wait { player.playing }
    let (sender, _, target, lost) = try await setup(.lost, startsOnPhone: true)
    try await play(sender)
    await target.transfer(.toDesktop, player: sender)
    XCTAssertEqual(target.activity, .failed(TransferError.unconfirmed.localizedDescription))
    XCTAssertFalse(sender.playbackRequested)
    let calls = await lost.paths
    XCTAssertEqual(calls.filter { $0.hasSuffix("/commit") }.count, 1)
  }

  func testLargeQueueOffersBoundedPrefixBeforePausingAndHonorsAChangedSelection() async throws {
    let (phone, _, mac, http) = try await setup(startsOnPhone: true)
    let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
    let songs = (0..<7_790).map { tracks[$0 % 2] }
    phone.playItems(songs, startAt: 0, library: "fixture-music")
    try await wait { phone.playing }
    await mac.transfer(.toDesktop, player: phone)
    guard case .limited(let offer) = mac.activity else { return XCTFail() }
    XCTAssertEqual(offer.next, songs[1..<100].map(\.id))
    XCTAssertTrue(phone.playing)
    XCTAssertEqual(phone.queue.entries.count, 7_790)
    phone.next()
    try await wait { phone.playing && phone.queue.index == 1 }
    await mac.transfer(.toDesktop, player: phone, accepting: offer)
    XCTAssertEqual(mac.activity, .failed(TransferError.changed.localizedDescription))
    let paths = await http.paths
    XCTAssertFalse(paths.contains("/api/v1/transfer/commit"))
    XCTAssertTrue(phone.playing)
  }
}
