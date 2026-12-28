import XCTest

@testable import JukeboxCore

@MainActor final class DesktopConnectionTests: XCTestCase, StoreTestSupport {
  private func phone(_ link: LinkedDesktop) async -> PlayerStore {
    let (store, _) = memoryPlayer()
    await store.enterFixture(service: FixtureCatalog(source: temporaryFixtureURL()), desktop: link)
    return store
  }

  private func fixture() throws -> [String: Any] {
    let url = try XCTUnwrap(Bundle.module.url(
      forResource: "companion-v1", withExtension: "json", subdirectory: "Fixtures"))
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
  }

  private func reply(_ key: String) throws -> HTTPReply {
    let part = try XCTUnwrap(fixture()[key])
    return try HTTPReply(data: JSONSerialization.data(withJSONObject: part), status: 200)
  }

  private var invitation: DesktopInvitation {
    get throws {
      let link = try XCTUnwrap(fixture()["invitation"] as? String)
      return try XCTUnwrap(DesktopInvitation(link))
    }
  }

  func testOnlyConfirmedOriginsAndSingleUseCodeShapeAreAccepted() throws {
    let link = try XCTUnwrap(fixture()["invitation"] as? String)
    XCTAssertEqual(try invitation.origin.absoluteString, "https://example.test")
    for (key, alternate) in [
      ("https", "http"), ("example.test", "user%40example.test"),
      ("example.test", "example.test%2Fsecret"), ("example.test", "example.test%3Fx"),
      ("example.test", "example.test%23other"), ("example.test", "example.test:0"),
      ("example.test", "example.test:65536"), ("pair?", "pair/path?"),
      ("pair?", "user@pair?"), ("pair?", "pair:22?"),
      ("v=1", "v=2"), ("v=1", "v=1&v=1"), ("v=1", "v=1&origin=https://second.test"),
      ("#a", "#"), ("#a", "#A"), ("#a", "#%61"), ("#a", "?token=a"),
    ] {
      XCTAssertNil(DesktopInvitation(link.replacingOccurrences(of: key, with: alternate)))
    }
  }

  func testRestoringAnUnboundOrDifferentAccountForgetsTheTokenBeforeContactingTheMac() async throws {
    let vault = MemoryVault()
    let key = LinkedDesktop.vaultKey("first")
    let transport = ScriptedHTTP(replies: [])
    let catalog = FixtureCatalog(source: temporaryFixtureURL())
    for account in [nil, ["serverId": "invented-server", "userId": "other"],
                    ["serverId": "other", "userId": "invented-listener"]] {
      var fields = try XCTUnwrap(fixture()["pairResponse"] as? [String: Any])
      fields["origin"] = "https://example.test"
      fields["account"] = account
      let json = try JSONSerialization.data(withJSONObject: fields)
      await vault.write(String(decoding: json, as: UTF8.self), account: key)
      let desktop = LinkedDesktop(account: "first", vault: vault, transport: transport)
      await desktop.restore(catalog: catalog)
      await desktop.refresh(player: phone(desktop))
      XCTAssertEqual(desktop.phase, .unpaired)
      let saved = await vault.read(account: key)
      XCTAssertNil(saved)
    }
    let requests = await transport.requests
    XCTAssertTrue(requests.isEmpty)
  }

  func testExchangePreviewAndUnpairUseOnlyCompanionAuthorization() async throws {
    let transport = try ScriptedHTTP(replies: [
      reply("pairResponse"), reply("playback"), reply("stopped"),
      HTTPReply(data: Data(), status: 204)
    ])
    let vault = MemoryVault()
    await vault.write("untouched", account: "first")
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await link.restore()
    let player = await phone(link)
    await link.refresh(player: player)
    let initial = await transport.requests
    XCTAssertTrue(initial.isEmpty)
    await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()))
    XCTAssertNotNil(link.pairing)
    let other = LinkedDesktop(account: "second", vault: vault, transport: transport)
    await other.restore()
    XCTAssertEqual(other.phase, .unpaired)
    link.retire()
    let restored = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await restored.restore(catalog: FixtureCatalog(source: temporaryFixtureURL()))
    let client = DesktopClient(transport: transport)
    let peer = try XCTUnwrap(restored.pairing)
    guard case .active(let session) = try await client.snapshot(peer).playback else { return XCTFail() }
    XCTAssertEqual(session.status, .playing)
    XCTAssertEqual(session.positionMs, 102000)
    XCTAssertTrue(session.hasMore)
    XCTAssertEqual(session.upNext.map(\.title), ["Pale Blue", "Night Ferry"])
    XCTAssertEqual(session.upNext.first?.source, .local)
    XCTAssertEqual(session.current.source, session.upNext.last?.source)
    XCTAssertNotEqual(session.current.id, session.upNext.last?.id)
    guard case .stopped = try await client.snapshot(peer).playback else { return XCTFail() }
    await restored.disconnect()
    XCTAssertEqual(restored.phase, .unpaired)
    let account = await vault.read(account: "first")
    let pairing = await vault.read(account: LinkedDesktop.vaultKey("first"))
    XCTAssertEqual(account, "untouched")
    XCTAssertNil(pairing)
    let requests = await transport.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["POST", "GET", "GET", "DELETE"])
    XCTAssertEqual(requests.map { $0.url?.lastPathComponent }, ["pair", "playback", "playback", "pair"])
    for (index, request) in requests.enumerated() {
      let secret = String(repeating: index == 0 ? "a" : "b", count: 64)
      XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + secret)
      XCTAssertNil(request.value(forHTTPHeaderField: "X-Emby-Token"))
      XCTAssertEqual(request.value(forHTTPHeaderField: "X-Jukebox-Share-Rankings"), index == 0 ? "false" : nil)
      let url = try XCTUnwrap(request.url)
      XCTAssertTrue(url.absoluteString.hasPrefix("https://example.test/api/v1/"))
      XCTAssertNil(url.query)
      XCTAssertNil(url.fragment)
      if index == 0 {
        let data = try XCTUnwrap(request.httpBody)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(fields["controls"] as? Bool, true)
        XCTAssertEqual(fields["deviceName"] as? String, "iPhone")
        XCTAssertEqual(fields["serverId"] as? String, "invented-server")
        XCTAssertEqual(fields["userId"] as? String, "invented-listener")
        XCTAssertEqual((fields["proof"] as? String)?.count, 64)
      } else {
        XCTAssertNil(request.httpBody)
      }
    }
  }

  func testTemporaryFailureHidesStaleActivityAndRevocationForgetsOnlyDesktop() async throws {
    let transport = try ScriptedHTTP(replies: [
      reply("pairResponse"), reply("playback"), HTTPReply(data: Data(), status: 503),
      reply("playback"), HTTPReply(data: Data(), status: 401)
    ])
    let vault = MemoryVault()
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await link.restore()
    await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()))
    let player = await phone(link)
    await link.refresh(player: player)
    await link.refresh(player: player)
    guard case .offline = link.feed else { return XCTFail() }
    XCTAssertNotNil(link.pairing)
    await link.refresh(player: player)
    XCTAssertEqual(link.feed, .unavailable)
    await link.refresh(player: player)
    XCTAssertEqual(link.phase, .unpaired)
    let saved = await vault.read(account: LinkedDesktop.vaultKey("first"))
    XCTAssertNil(saved)
    XCTAssertNotNil(link.message)
  }

  func testAccountChangeDuringExchangeRevokesLateTokenAndNeverPublishesIt() async throws {
    let transport = try ScriptedHTTP(replies: [
      reply("pairResponse"), HTTPReply(data: Data(), status: 204)
    ])
    let vault = MemoryVault()
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await link.restore()
    await transport.holdNext("pair")
    let code = try invitation
    let request = Task { await link.pair(code, catalog: FixtureCatalog(source: temporaryFixtureURL())) }
    try await wait { await transport.waiting }
    link.retire()
    await transport.release()
    await request.value
    let requests = await transport.requests
    XCTAssertEqual(requests.map(\.httpMethod), ["POST", "DELETE"])
    let saved = await vault.read(account: LinkedDesktop.vaultKey("first"))
    XCTAssertNil(saved)
    XCTAssertNil(link.deviceName)
  }

  func testLatePreviewCannotReappearAfterDisconnect() async throws {
    let transport = try ScriptedHTTP(replies: [
      reply("pairResponse"), reply("playback"), HTTPReply(data: Data(), status: 204)
    ])
    let link = LinkedDesktop(account: "first", vault: MemoryVault(), transport: transport)
    await link.restore()
    await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()))
    await transport.holdNext("playback")
    let player = await phone(link)
    let request = Task { await link.refresh(player: player) }
    try await wait { await transport.waiting }
    await link.disconnect()
    await transport.release()
    await request.value
    XCTAssertEqual(link.phase, .unpaired)
    guard case .waiting = link.feed else { return XCTFail() }
  }

  func testListeningSyncSendsOnlyLocalDurationsAndDropsLateReportsOnDisconnect() async throws {
    let pairing = try reply("pairResponse")
    let mac = ListeningDevice(deviceId: String(repeating: "a", count: 32), name: "Mac", kind: .desktop,
      days: [.init(date: ListeningDay.key(.now), listenedMs: 125_000)])
    let transport = ScriptedHTTP { request in
      if request.httpMethod == "DELETE" { return HTTPReply(data: Data(), status: 204) }
      guard let body = request.httpBody, let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
        let id = object["deviceId"] as? String else { return pairing }
      let local = ListeningDevice(deviceId: id, name: "iPhone", kind: .phone, days: [])
      return HTTPReply(data: try! JSONEncoder().encode(["devices": [mac, local]]), status: 200)
    }
    let link = LinkedDesktop(account: "first", vault: MemoryVault(), transport: transport)
    let player = await phone(link)
    await link.restore()
    XCTAssertNil(link.syncListening(player))
    await link.pair(try invitation, catalog: player.transferCatalog)
    await link.syncListening(player)?.value
    XCTAssertEqual(link.listening, .available([mac]))
    XCTAssertNil(link.syncListening(player))
    let requests = await transport.requests
    let request = try XCTUnwrap(requests.last)
    XCTAssertEqual(request.url?.path, "/api/v1/listening/sync")
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    XCTAssertEqual(Set(body.keys), ["serverId", "userId", "days", "deviceId"])
    XCTAssertEqual(body["serverId"] as? String, "invented-server")
    XCTAssertEqual(body["userId"] as? String, "invented-listener")
    XCTAssertEqual((body["days"] as? [Any])?.count, 0)
    XCTAssertEqual((body["deviceId"] as? String)?.count, 32)
    await transport.holdNext("sync")
    let pending = link.syncListening(player, interval: .zero)
    try await wait { await transport.waiting }
    XCTAssertEqual(link.syncListening(player), pending)
    await link.disconnect()
    await transport.release()
    await pending?.value
    XCTAssertEqual(link.listening, .waiting)
    XCTAssertEqual(link.phase, .unpaired)
    XCTAssertNil(link.syncListening(player))
  }

  func testMalformedListeningRepliesAreRejectedWithoutAffectingPlayback() async throws {
    let phone = ListeningDevice(deviceId: String(repeating: "b", count: 32), name: "Phone", kind: .phone, days: [])
    let day = ListeningDay(date: "2026-02-25", listenedMs: 1)
    func mac(_ days: [ListeningDay]) -> ListeningDevice {
      .init(deviceId: String(repeating: "a", count: 32), name: "Studio", kind: .desktop, days: days)
    }
    let invalid = [
      [mac([day])], [mac([day]), phone, phone], [mac([day, day]), phone],
      [mac([.init(date: "2026-02-30", listenedMs: 1)]), phone],
      [mac([.init(date: day.date, listenedMs: -1)]), phone],
      [mac([.init(date: day.date, listenedMs: 90_000_001)]), phone],
    ]
    let responses = try invalid.map { HTTPReply(data: try JSONEncoder().encode(["devices": $0]), status: 200) }
    let transport = try ScriptedHTTP(replies: [reply("pairResponse")] + responses + [responses[0], reply("stopped")])
    let link = LinkedDesktop(account: "first", vault: MemoryVault(), transport: transport)
    let player = await self.phone(link)
    await link.restore()
    await link.pair(try invitation, catalog: player.transferCatalog)
    let pairing = try XCTUnwrap(link.pairing)
    for _ in invalid {
      do {
        _ = try await link.client.listening(phone, pairing: pairing)
        XCTFail("Invalid device totals were accepted")
      } catch ClientError.invalidResponse {}
    }
    await player.browser?.loadLibraries()
    player.playItems([MusicItem.fixtureTracks[0]], library: "fixture-music")
    defer { player.pause() }
    try await wait { player.playing }
    let current = try XCTUnwrap(player.outputEntry?.id)
    let sync = try XCTUnwrap(link.syncListening(player, interval: .zero))
    await sync.value
    XCTAssertEqual(link.listening, .unavailable)
    XCTAssertEqual(link.pairing, pairing)
    XCTAssertEqual(player.outputEntry?.id, current)
    XCTAssertTrue(player.playing)
    _ = try await link.client.snapshot(pairing)
  }

  func testInvalidEntryIDsOverlongQueuesAndNegativePositionsAreRejected() throws {
    let sample = try XCTUnwrap(fixture()["playback"] as? [String: Any])
    let entry = try XCTUnwrap(sample["current"] as? [String: Any])
    for change in [
      ["upNext": [entry]] as [String: Any], ["positionMs": -1], ["revision": -1],
      ["status": "buffering"], ["upNext": (0...3).map { ["entryId": "\($0)"].merging(entry) { a, _ in a } }]
    ] {
      let value = sample.merging(change) { _, updated in updated }
      let data = try JSONSerialization.data(withJSONObject: value)
      XCTAssertThrowsError(try JSONDecoder().decode(DesktopPlayback.self, from: data))
    }
    let hidden = try JSONDecoder().decode(DesktopPlayback.Source.self, from: Data(#"{"kind":"unavailable"}"#.utf8))
    XCTAssertEqual(hidden, .unavailable)
  }

  func testFailedPairingAndLocalDisconnectWhileOffline() async throws {
    let transport = try ScriptedHTTP(replies: [
      HTTPReply(data: Data(), status: 401),
      HTTPReply(data: Data(#"{"deviceName":"Desk","token":"bad"}"#.utf8), status: 200),
      reply("pairResponse")
    ])
    let vault = MemoryVault()
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await link.restore()
    for _ in 0..<2 {
      await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()))
      XCTAssertEqual(link.phase, .unpaired)
      XCTAssertNotNil(link.message)
    }
    await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()))
    XCTAssertNotNil(link.pairing)
    await link.disconnect()
    XCTAssertEqual(link.phase, .unpaired)
    XCTAssertNotNil(link.message)
    let saved = await vault.read(account: LinkedDesktop.vaultKey("first"))
    XCTAssertNil(saved)
  }
}

extension DesktopConnectionTests {
  func testPairingChoicePersistsPerGrantAndOnlySendsSongsWithConsent() async throws {
    let header = "X-Jukebox-Share-Rankings"
    for share in [true, false] {
      let transport = try historyTransport(managed: true)
      let vault = MemoryVault()
      let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
      await link.restore()
      let catalog = FixtureCatalog(source: temporaryFixtureURL())
      await link.pair(try invitation, catalog: catalog, shareRankings: share)
      XCTAssertEqual(link.rankingSync.enabled, share)
      link.retire()
      let restored = LinkedDesktop(account: "first", vault: vault, transport: transport)
      let player = await phone(restored)
      await player.browser?.loadLibraries()
      await restored.restore(catalog: player.transferCatalog)
      XCTAssertEqual(restored.pairing?.rankingsManagedByPhone, true)
      XCTAssertEqual(restored.rankingSync.enabled, share)
      await restored.syncListening(player)?.value
      let requests = await transport.requests
      XCTAssertEqual(requests.compactMap { $0.value(forHTTPHeaderField: header) }, [String(share)])
      XCTAssertEqual(requests.compactMap { $0.url?.lastPathComponent }, share ? ["pair", "sync", "rankings"] : ["pair", "sync"])
      XCTAssertEqual(restored.rankingSync.state.results != nil, share)
    }
  }

  func testManagedPairDoesNotUploadToDesktopMissingThePermissionFlag() async throws {
    let vault = MemoryVault()
    let desktop = LinkedDesktop(account: "first", vault: vault, transport: try historyTransport(managed: true))
    await desktop.restore()
    let catalog = FixtureCatalog(source: temporaryFixtureURL())
    await desktop.pair(try invitation, catalog: catalog, shareRankings: true)
    desktop.retire()

    let older = try historyTransport(managed: false)
    let restored = LinkedDesktop(account: "first", vault: vault, transport: older)
    let player = await phone(restored)
    await player.browser?.loadLibraries()
    await restored.restore(catalog: player.transferCatalog)
    await restored.syncListening(player)?.value
    let paths = await older.paths
    XCTAssertEqual(paths, ["/api/v1/listening/sync"])
    XCTAssertEqual(restored.rankingSync.state, .unsupported)
  }

  func testPausedListeningRetriesOnlyTheLastThrottledRankingRevision() async throws {
    let start = ContinuousClock.now
    var now = start
    let transport = try historyTransport(managed: true, shared: true)
    let link = LinkedDesktop(
      account: "first", vault: MemoryVault(), transport: transport, listeningClock: { now })
    let noon = ListeningDay.calendar.startOfDay(for: .now).addingTimeInterval(43_200)
    let (player, driver) = memoryPlayer(clock: PlaybackClock(now: { noon }))
    await player.enterFixture(service: ControlledCatalog(), desktop: link)
    await player.browser?.loadLibraries()
    await link.restore()
    await link.pair(try invitation, catalog: FixtureCatalog(source: temporaryFixtureURL()), shareRankings: true)
    await link.syncPendingListening(player)?.value
    let track = MusicItem(id: String(repeating: "c", count: 32), title: "Dusk", artist: "North Window",
      album: "Sunset", duration: 18, number: 1, kind: "Audio", imageID: nil, imageTag: nil)
    player.playItems([track], library: "fixture-music")
    try await wait { player.playing }
    driver.onEvent?(.position(try XCTUnwrap(player.current?.id), 9))
    player.pause()
    now = start + .seconds(15)
    await link.syncListening(player)?.value
    let paths = await transport.requests.compactMap { $0.url?.lastPathComponent }
    XCTAssertEqual(paths, ["pair", "sync", "rankings", "sync"])
    now = start + .seconds(74)
    XCTAssertNil(link.syncPendingListening(player))
    now = start + .seconds(75)
    await link.syncPendingListening(player)?.value
    let sent = await transport.requests.filter { $0.url?.lastPathComponent == "rankings" }
    XCTAssertEqual(sent.count, 2)
    let body = try XCTUnwrap(sent.last?.httpBody)
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    let items = try XCTUnwrap(object["items"] as? [[String: Any]])
    XCTAssertEqual(items.first?["itemId"] as? String, track.id)
    XCTAssertEqual(items.first?["listenedMs"] as? Int, 9_000)
    XCTAssertEqual(items.first?["plays"] as? Int, 1)
    now = start + .seconds(135)
    XCTAssertNil(link.syncPendingListening(player))
    await link.shareRankings(false, player: player)
    now = start + .seconds(195)
    XCTAssertNil(link.syncPendingListening(player))
  }

  private func historyTransport(managed: Bool, shared: Bool = false, empty: Bool = false) throws -> ScriptedHTTP {
    let date = ListeningDay.key(.now)
    var fields = try XCTUnwrap(fixture()["pairResponse"] as? [String: Any])
    if managed { fields["rankingsManagedByPhone"] = true }
    let paired = try HTTPReply(data: JSONSerialization.data(withJSONObject: fields), status: 200)
    let id = String(repeating: "a", count: 32)
    return ScriptedHTTP { request in
      if request.httpMethod == "DELETE" { return HTTPReply(data: Data(), status: 204) }
      guard let body = request.httpBody,
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
        let phone = object["deviceId"] as? String else { return paired }
      func response(_ json: [String: Any]) -> HTTPReply {
        HTTPReply(data: try! JSONSerialization.data(withJSONObject: json), status: 200)
      }
      if request.url?.lastPathComponent == "rankings" {
        let enabled = object["enabled"] as? Bool == true
        let songs: [[String: Any]] = empty ? [] : [["itemId": id, "date": date, "listenedMs": 125_000, "plays": 1]]
        let devices: [[String: Any]] = enabled ? [["deviceId": id, "items": songs]] : []
        return response(["enabled": enabled, "devices": devices])
      }
      let days: [[String: Any]] = empty ? [] : [["date": date, "listenedMs": 125_000]]
      var report: [String: Any] = ["devices": [
        ["deviceId": id, "name": "Mac", "kind": "desktop", "days": days],
        ["deviceId": phone, "name": "iPhone", "kind": "phone", "days": []]],
        "rankingsEnabled": true, "rankingsShared": shared]
      if managed { report["rankingsManagedByPhone"] = true }
      return response(report)
    }
  }

  func testRankingConsentIsPerGrantAndDisablingDropsAnInflightReply() async throws {
    let transport = try historyTransport(managed: false)
    let vault = MemoryVault()
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    let player = await phone(link)
    await player.browser?.loadLibraries()
    await link.restore()
    await link.pair(try invitation, catalog: player.transferCatalog)
    await link.syncListening(player)?.value
    XCTAssertEqual(link.rankingSync.state, .off)
    let paths = await transport.paths
    XCTAssertFalse(paths.contains("/api/v1/listening/rankings"))
    await link.shareRankings(true, player: player)
    XCTAssertTrue(link.rankingSync.enabled)
    XCTAssertEqual(link.rankingSync.state.results?.devices.first?.items.first?.listenedMs, 125_000)
    let restored = LinkedDesktop(account: "first", vault: vault, transport: transport)
    await restored.restore(catalog: player.transferCatalog)
    XCTAssertTrue(restored.rankingSync.enabled)
    let other = RankingSync(vault: vault, account: "another")
    await other.restore(try XCTUnwrap(link.pairing))
    XCTAssertFalse(other.enabled)
    await transport.holdNext("rankings")
    let pending = link.syncListening(player, interval: .zero)
    try await wait { await transport.waiting }
    let disable = Task { await link.shareRankings(false, player: player) }
    try await wait { !link.rankingSync.enabled }
    XCTAssertNil(link.rankingSync.state.results)
    let posted = await transport.paths.filter { $0.hasSuffix("/rankings") }
    XCTAssertEqual(posted.count, 2, "Removal must wait for the older upload to finish")
    await transport.release()
    await pending?.value
    await disable.value
    XCTAssertEqual(link.rankingSync.state, .off)
    XCTAssertFalse(link.rankingSync.enabled)
    let requests = await transport.requests.filter { $0.url?.lastPathComponent == "rankings" }
    let body = try XCTUnwrap(requests.last?.httpBody)
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(json["enabled"] as? Bool, false)
    XCTAssertEqual((json["items"] as? [Any])?.count, 0)
    XCTAssertEqual(Set(json.keys), ["serverId", "userId", "deviceId", "enabled", "items", "partial"])
    await link.shareRankings(true, player: player)
    await transport.holdNext("rankings")
    let purge = Task { await link.shareRankings(false, player: player) }
    try await wait { await transport.waiting }
    await transport.release(error: URLError(.timedOut))
    await purge.value
    XCTAssertFalse(link.rankingSync.enabled)
    XCTAssertTrue(link.rankingSync.needsRetry(for: player.listeningTimeRevision))
    XCTAssertNil(link.rankingSync.state.results)
    link.retire()
    let retry = LinkedDesktop(account: "first", vault: vault, transport: transport)
    let relaunched = await phone(retry)
    await retry.restore(catalog: relaunched.transferCatalog)
    XCTAssertEqual(retry.rankingSync.state, .removing)
    let before = await transport.paths.count
    await retry.syncListening(relaunched, interval: .zero)?.value
    let retried = await transport.requests.dropFirst(before)
    XCTAssertEqual(retried.map { $0.url?.lastPathComponent }, ["sync", "rankings"])
    let retryBody = try XCTUnwrap(retried.last?.httpBody)
    let removal = try XCTUnwrap(JSONSerialization.jsonObject(with: retryBody) as? [String: Any])
    XCTAssertEqual(removal["enabled"] as? Bool, false)
    XCTAssertEqual((removal["items"] as? [Any])?.count, 0)
    XCTAssertEqual(retry.rankingSync.state, .off)
    XCTAssertFalse(retry.rankingSync.needsRetry(for: relaunched.listeningTimeRevision))
    let cleared = await vault.read(account: RankingSync.vaultKey("first"))
    XCTAssertNil(cleared)
    await retry.disconnect()
    XCTAssertNil(retry.lastListenedSync)
    XCTAssertEqual(retry.rankingSync.state, .waiting)
  }
}

private actor UnreadableRankingGrant: TokenVault {
  private let vault = MemoryVault()
  private var failOnce = true
  func read(account: String) async throws -> String? {
    if account == RankingSync.vaultKey("first"), failOnce {
      failOnce = false
      throw ClientError.secureStorage
    }
    return await vault.read(account: account)
  }
  func write(_ token: String, account: String) async { await vault.write(token, account: account) }
  func erase(account: String) async { await vault.erase(account: account) }
}

extension DesktopConnectionTests {
  private func reopenPhone(_ directory: URL, vault: any TokenVault, transport: ScriptedHTTP,
    singleLibrary: Bool = false, startInBooks: Bool = false, identity: (any TransferCatalog)? = nil
  ) async throws -> (PlayerStore, LinkedDesktop)
  {
    let storage = try LibraryStorage(directory: directory)
    let link = LinkedDesktop(account: "first", vault: vault, transport: transport)
    let player = PlayerStore(storage: storage, vault: vault, driver: DriverSpy(), deviceID: "test")
    let catalog = FixtureCatalog(source: temporaryFixtureURL(), singleLibrary: singleLibrary)
    await player.enterFixture(service: catalog, desktop: link)
    if startInBooks { player.browser?.mediaMode = .collection(.books) }
    await player.browser?.start()
    await link.restore(catalog: identity ?? player.transferCatalog)
    return (player, link)
  }

  func testTotalsSyncBeforeMusicStartsSavesTheFirstReportWithoutSelectingALibrary() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport, startInBooks: true)
    XCTAssertEqual(player.browser?.libraries.count, 0)
    await link.pair(try invitation, catalog: player.transferCatalog)
    await link.syncPendingListening(player)?.value
    XCTAssertEqual(player.browser?.mediaMode, .collection(.books))
    XCTAssertNil(player.browser?.libraryID)
    let synced = try XCTUnwrap(link.lastListenedSync)
    let peers = try XCTUnwrap(link.listening.peers)
    XCTAssertEqual(peers.first?.days.first?.listenedMs, 125_000)
    let paths = await transport.paths
    XCTAssertEqual(paths, ["/api/v1/pair", "/api/v1/listening/sync"])
    link.retire()

    let offline = ScriptedHTTP(replies: [HTTPReply(data: Data(), status: 503)])
    let (next, restored) = try await reopenPhone(directory, vault: vault, transport: offline, startInBooks: true)
    await restored.refresh(player: next)
    XCTAssertNil(restored.listening.peers)
    next.browser?.mediaMode = .music
    await next.browser?.start()
    try await wait { restored.listening == .cached(peers) }
    XCTAssertEqual(restored.lastListenedSync, synced)
    XCTAssertNil(restored.rankingSync.state.results)
  }

  func testOptOutAndReenableBeforeLibraryAdmissionCannotRestoreOldSongs() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let peers = try XCTUnwrap(link.listening.peers)
    XCTAssertNotNil(link.rankingSync.state.results)
    link.retire()

    let offline = ScriptedHTTP(replies: [HTTPReply(data: Data(), status: 503)])
    let (next, restored) = try await reopenPhone(directory, vault: vault, transport: offline, startInBooks: true)
    await restored.refresh(player: next)
    XCTAssertTrue(restored.rankingSync.enabled)
    XCTAssertNil(restored.listening.peers)
    await restored.shareRankings(false, player: next)
    let account = try XCTUnwrap(next.mediaStorage).account
    let file = directory.appendingPathComponent(account + ".playlists/desktop-listening")
    let saved = try JSONDecoder().decode(DesktopListeningSnapshot.self, from: Data(contentsOf: file))
    XCTAssertNil(saved.rankings)
    XCTAssertEqual(saved.peers, peers)
    await restored.shareRankings(true, player: next)
    XCTAssertTrue(restored.rankingSync.enabled)
    next.browser?.mediaMode = .music
    await next.browser?.start()
    try await wait { restored.listening == .cached(peers) }
    XCTAssertNil(restored.rankingSync.state.results)
  }

  func testMalformedIdentityHidesHistoryWithoutForgettingPairing() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let peers = try XCTUnwrap(link.listening.peers)
    let songs = try XCTUnwrap(link.rankingSync.state.results)
    link.retire()

    let account = try XCTUnwrap(player.active)
    let http = ScriptedHTTP(replies: [
      HTTPReply(data: Data("{}".utf8), status: 200),
      HTTPReply(data: try JSONSerialization.data(withJSONObject: ["Id": account.userID]), status: 200),
      HTTPReply(data: Data("invalid JSON".utf8), status: 200),
      HTTPReply(data: Data(), status: 503),
    ])
    let client = try JellyfinClient(connection: account, token: "invented", deviceID: "test", transport: http)
    let mac = ScriptedHTTP(replies: [])
    let (_, restored) = try await reopenPhone(directory, vault: vault, transport: mac, identity: client)
    XCTAssertEqual(restored.phase, .locked)
    XCTAssertNil(restored.listening.peers)
    XCTAssertNil(restored.rankingSync.state.results)
    await restored.restore(catalog: client)
    XCTAssertEqual(restored.phase, .locked)
    XCTAssertNil(restored.listening.peers)
    XCTAssertNil(restored.rankingSync.state.results)
    await restored.restore(catalog: client)
    XCTAssertEqual(restored.feed, .offline)
    XCTAssertEqual(restored.listening, .cached(peers))
    XCTAssertEqual(restored.rankingSync.state, .cached(songs))
    let paths = await mac.paths
    XCTAssertTrue(paths.isEmpty)
  }

  func testUnreadableGrantHidesSongsAndPreservesThemAcrossTotalsSync() async throws {
    let directory = temporaryFixtureURL()
    let vault = UnreadableRankingGrant()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let peers = try XCTUnwrap(link.listening.peers)
    let songs = try XCTUnwrap(link.rankingSync.state.results)
    link.retire()

    let mac = try historyTransport(managed: true, shared: true)
    let (next, locked) = try await reopenPhone(directory, vault: vault, transport: mac)
    XCTAssertTrue(locked.rankingSync.storageError)
    XCTAssertEqual(locked.listening, .cached(peers))
    XCTAssertNil(locked.rankingSync.state.results)
    await locked.syncListening(next)?.value
    XCTAssertEqual(locked.listening, .available(peers))
    XCTAssertNil(locked.rankingSync.state.results)
    let paths = await mac.paths
    XCTAssertEqual(paths, ["/api/v1/listening/sync"])
    locked.retire()

    let (_, restored) = try await reopenPhone(directory, vault: vault, transport: ScriptedHTTP(replies: []))
    XCTAssertEqual(restored.rankingSync.state, .cached(songs))
  }

  func testInvalidJellyfinServerIdentityCannotRestorePairingOrHistory() async throws {
    let vault = MemoryVault()
    let link = LinkedDesktop(account: "first", vault: vault, transport: try historyTransport(managed: true))
    let player = await phone(link)
    await link.restore()
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    XCTAssertNotNil(link.pairing)
    link.retire()
    let account = try XCTUnwrap(player.active)
    let http = ScriptedHTTP([(200, ["Id": account.userID, "ServerId": "invalid/server"])])
    let client = try JellyfinClient(connection: account, token: "invented", deviceID: "test", transport: http)
    let restored = LinkedDesktop(account: "first", vault: vault, transport: ScriptedHTTP(replies: []))
    await restored.restore(catalog: client)
    XCTAssertEqual(restored.phase, .unpaired)
    XCTAssertFalse(restored.rankingSync.enabled)
    let saved = await vault.read(account: LinkedDesktop.vaultKey("first"))
    XCTAssertNil(saved)
  }

  func testOfflineRelaunchRestoresOnlyPeersAndAValidEmptySyncReplacesThem() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true, shared: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    let access = try XCTUnwrap(player.mediaStorage)
    let local = try await access.storage.listeningTime(access, adding: [ListeningDay.key(.now): 18], now: .now)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    await link.syncListening(player, interval: .zero)?.value
    let synced = try XCTUnwrap(link.lastListenedSync)
    let peers = try XCTUnwrap(link.listening.peers)
    let rankings = try XCTUnwrap(link.rankingSync.state.results)
    XCTAssertEqual(peers.map(\.kind), [.desktop])
    XCTAssertEqual(rankings.devices.flatMap(\.items).map(\.plays), [1])

    await transport.holdNext("sync")
    let attempt = link.syncListening(player, interval: .zero)
    try await wait { await transport.waiting }
    await transport.release(error: URLError(.timedOut))
    await attempt?.value
    XCTAssertEqual(link.listening, .cached(peers))
    XCTAssertEqual(link.rankingSync.state, .cached(rankings))
    XCTAssertEqual(link.lastListenedSync, synced)
    link.retire()

    let offline = ScriptedHTTP(replies: [HTTPReply(data: Data(), status: 503)])
    let (restored, saved) = try await reopenPhone(directory, vault: vault, transport: offline)
    XCTAssertEqual(saved.listening, .cached(peers))
    await saved.refresh(player: restored)
    XCTAssertEqual(saved.feed, .offline)
    XCTAssertEqual(saved.rankingSync.state, .cached(rankings))
    XCTAssertEqual(saved.lastListenedSync, synced)
    XCTAssertNil(saved.syncPendingListening(restored))
    let requests = await offline.paths
    XCTAssertEqual(requests, ["/api/v1/playback"])
    let phone = try await restored.listeningTime()
    XCTAssertEqual(phone, local)
    let week = ListeningWindow(.week)
    let devices = ListeningSeries.devices(phone: phone, peers: saved.listening.peers ?? [], window: week)
    XCTAssertEqual(ListeningOverview(devices, selecting: nil, window: week).total, 143_000)
    let localItems = try await restored.listeningItems()
    XCTAssertTrue(localItems.items.isEmpty)
    saved.retire()

    let cleared = try historyTransport(managed: true, empty: true)
    let (next, active) = try await reopenPhone(directory, vault: vault, transport: cleared)
    await active.syncListening(next, interval: .zero)?.value
    XCTAssertEqual(active.listening.peers?.first?.days, [])
    XCTAssertEqual(active.rankingSync.state.results?.devices.first?.items, [])
    active.retire()
    let (_, empty) = try await reopenPhone(directory, vault: vault, transport: offline)
    XCTAssertEqual(empty.listening.peers?.first?.days, [])
    XCTAssertEqual(empty.rankingSync.state.results?.devices.first?.items, [])
  }

  func testOfflineOptOutPurgesSongsAndUnpairRemovesTheSnapshot() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let access = try XCTUnwrap(player.mediaStorage)
    let file = directory.appendingPathComponent(access.account + ".playlists/desktop-listening")
    let saved = try Data(contentsOf: file)
    XCTAssertNil(saved.range(of: Data(String(repeating: "b", count: 64).utf8)))
    XCTAssertNil(saved.range(of: Data("example.test".utf8)))
    XCTAssertNotNil(link.rankingSync.state.results)
    await link.failed(URLError(.notConnectedToInternet))
    await link.shareRankings(false, player: player)
    XCTAssertNil(link.rankingSync.state.results)
    let snapshot = try JSONDecoder().decode(DesktopListeningSnapshot.self, from: Data(contentsOf: file))
    XCTAssertNil(snapshot.rankings)
    XCTAssertEqual(snapshot.peers.first?.days.first?.listenedMs, 125_000)
    link.retire()

    let (_, restored) = try await reopenPhone(directory, vault: vault, transport: ScriptedHTTP(replies: []))
    XCTAssertEqual(restored.rankingSync.state, .removing)
    XCTAssertEqual(restored.listening, .cached(snapshot.peers))
    await restored.disconnect()
    XCTAssertEqual(restored.phase, .unpaired)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  func testRankingsFailureKeepsSavedSongsButRevocationRejectsALateSync() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let rankings = try XCTUnwrap(link.rankingSync.state.results)
    let access = try XCTUnwrap(player.mediaStorage)
    let file = directory.appendingPathComponent(access.account + ".playlists/desktop-listening")
    await transport.holdNext("rankings")
    let interrupted = link.syncListening(player, interval: .zero)
    try await wait { await transport.waiting }
    await transport.release(error: URLError(.networkConnectionLost))
    await interrupted?.value
    XCTAssertEqual(link.rankingSync.state, .cached(rankings))
    XCTAssertTrue(link.rankingSync.needsRetry(for: player.listeningTimeRevision))
    let snapshot = try JSONDecoder().decode(DesktopListeningSnapshot.self, from: Data(contentsOf: file))
    XCTAssertEqual(snapshot.rankings, rankings)

    await transport.holdNext("rankings")
    let late = link.syncListening(player, interval: .zero)
    try await wait { await transport.waiting }
    await link.failed(TransferError.revoked)
    await transport.release()
    await late?.value
    XCTAssertEqual(link.phase, .unpaired)
    XCTAssertNil(link.listening.peers)
    XCTAssertNil(link.rankingSync.state.results)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
  }

  func testChangedLibrariesPairingAndRevokedAccessDiscardSavedHistory() async throws {
    let directory = temporaryFixtureURL()
    let vault = MemoryVault()
    let transport = try historyTransport(managed: true)
    let (player, link) = try await reopenPhone(directory, vault: vault, transport: transport)
    await link.pair(try invitation, catalog: player.transferCatalog, shareRankings: true)
    await link.syncListening(player)?.value
    let access = try XCTUnwrap(player.mediaStorage)
    let file = directory.appendingPathComponent(access.account + ".playlists/desktop-listening")
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    link.retire()

    let (other, changed) = try await reopenPhone(directory, vault: vault, transport: transport, singleLibrary: true)
    XCTAssertEqual(changed.listening, .waiting)
    XCTAssertNil(changed.rankingSync.state.results)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    await changed.syncListening(other)?.value
    XCTAssertNotNil(changed.rankingSync.state.results)
    changed.retire()

    let key = LinkedDesktop.vaultKey("first")
    let previous = await vault.read(account: key)
    let newPairing = try XCTUnwrap(previous).replacingOccurrences(
      of: String(repeating: "b", count: 64), with: String(repeating: "c", count: 64))
    await vault.write(newPairing, account: key)
    let (current, paired) = try await reopenPhone(directory, vault: vault, transport: transport, singleLibrary: true)
    XCTAssertNotNil(paired.pairing)
    XCTAssertEqual(paired.listening, .waiting)
    XCTAssertFalse(paired.rankingSync.enabled)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    await paired.syncListening(current)?.value
    XCTAssertNotNil(paired.listening.peers)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    paired.retire()
    let responses = ScriptedHTTP(replies: [503, 403].map { HTTPReply(data: Data(), status: $0) })
    let (phone, probe) = try await reopenPhone(directory, vault: vault, transport: responses, singleLibrary: true)
    await probe.refresh(player: phone)
    XCTAssertNotNil(probe.listening.peers)
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    await probe.refresh(player: phone)
    XCTAssertNil(probe.listening.peers)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    let paths = await responses.paths
    XCTAssertEqual(paths, ["/api/v1/playback", "/api/v1/playback"])
  }
}
