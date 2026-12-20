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
