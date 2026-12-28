import Foundation
import Observation

@MainActor @Observable final class LinkedDesktop {
  enum Phase: Equatable {
    case initial, locked, unpaired, pairing, paired(DesktopPairing), removing(DesktopPairing), retired

    var showsDevices: Bool {
      switch self {
      case .paired, .removing: true
      case .initial, .locked, .unpaired, .pairing, .retired: false
      }
    }
  }

  enum Feed: Equatable {
    case waiting, offline, unavailable, ready(TransferAccess)
  }

  enum Activity: Equatable {
    case idle, command, selecting(PlaybackOutput)
    case preparing(TransferDirection), committing(TransferDirection)
    case limited(Review), failed(String)

    var moving: Bool {
      switch self {
      case .preparing, .committing: true
      default: false
      }
    }

    var busy: Bool {
      switch self {
      case .command, .selecting, .preparing, .committing: true
      case .idle, .limited, .failed: false
      }
    }
  }

  enum Listening: Equatable {
    case waiting, available([ListeningDevice]), cached([ListeningDevice]), unavailable

    var peers: [ListeningDevice]? {
      switch self {
      case .available(let devices), .cached(let devices): devices
      case .waiting, .unavailable: nil
      }
    }
  }

  private(set) var listening = Listening.waiting
  private(set) var lastListenedSync: Date?
  let rankingSync: RankingSync
  @ObservationIgnored var listeningStorage: CatalogSnapshotAccess?
  @ObservationIgnored private var listeningLibraries: Set<String>?
  @ObservationIgnored private var restoringListening: Task<Void, Never>?
  @ObservationIgnored private var listeningTask: Task<Void, Never>?
  @ObservationIgnored private var sentListeningRevision: UInt64?
  @ObservationIgnored private var lastSync: ContinuousClock.Instant?
  private let listeningClock: () -> ContinuousClock.Instant
  private let vault: any TokenVault
  private let key: String
  let client: DesktopClient
  let remote = DesktopPlayer()
  private(set) var phase = Phase.initial
  private(set) var feed = Feed.waiting
  private(set) var message: String?
  var activity = Activity.idle
  @ObservationIgnored private(set) var work: Task<Void, Never>?
  @ObservationIgnored private var acknowledgments: [(id: UUID, success: Bool)] = []

  var pairing: DesktopPairing? {
    guard case .paired(let peer) = phase else { return nil }
    return peer
  }

  var deviceName: String? {
    if case .removing(let peer) = phase { return peer.deviceName }
    return pairing?.deviceName
  }

  var access: TransferAccess? {
    guard case .ready(let grant) = feed else { return nil }
    return grant
  }

  var busy: Bool { activity.busy }
  var canSelect: Bool { pairing != nil && !busy }

  nonisolated static func vaultKey(_ account: String) -> String {
    storageKey(["jukebox-desktop-v1", account])
  }

  init(account: String, vault: any TokenVault, transport: (any HTTPTransport)? = nil,
    listeningClock: @escaping () -> ContinuousClock.Instant = { .now }) {
    key = Self.vaultKey(account)
    self.vault = vault
    self.listeningClock = listeningClock
    rankingSync = RankingSync(vault: vault, account: account)
    client = DesktopClient(transport: transport ?? LiveHTTP(maximumBytes: DesktopClient.rankingLimit))
  }

  @discardableResult
  func launch(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    work?.cancel()
    let task = Task {
      defer { if !Task.isCancelled { work = nil } }
      await operation()
    }
    work = task
    return task
  }

  func run(_ operation: @escaping @MainActor () async -> Void) async {
    let task = launch(operation)
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    if work == task { work = nil }
  }

  private func reset(_ next: Phase) {
    work?.cancel()
    work = nil
    phase = next
    rankingSync.clear()
    resetListening()
    remote.clear()
    acknowledgments.removeAll()
    feed = .waiting
    activity = .idle
    message = nil
  }

  func retire() { reset(.retired) }

  func restore(catalog: (any TransferCatalog)? = nil) async {
    guard phase == .initial || phase == .locked, work == nil else { return }
    await launch { await self.readPairing(catalog) }.value
  }

  private func readPairing(_ catalog: (any TransferCatalog)?) async {
    do {
      let value = try await vault.read(account: key)
      try Task.checkCancellation()
      guard let value else {
        await removeListeningSnapshot()
        try Task.checkCancellation()
        phase = .unpaired
        message = nil
        return
      }
      let saved = try JSONDecoder().decode(DesktopPairing.self, from: Data(value.utf8))
      try saved.validate()
      if let account = saved.account {
        var identity: SharingAccount?
        var denied = false
        do {
          guard let catalog else { throw ClientError.invalidResponse }
          identity = try await catalog.transferIdentity()
        } catch {
          try Task.checkCancellation()
          denied = error as? ClientError == .unauthorized || error as? ClientError == .forbidden
            || error as? TransferError == .account
          if !denied, !OfflineCatalog.allowsFallback(error) {
            phase = .locked
            message = "Couldn’t verify your Jellyfin account. Try again."
            return
          }
        }
        try Task.checkCancellation()
        if !denied, identity == nil || identity == account {
          feed = identity == nil ? .offline : .waiting
          await rankingSync.restore(saved)
          try Task.checkCancellation()
          phase = .paired(saved)
          message = nil
          await restoreListening()?.value
          return
        }
      }
      await removeListeningSnapshot()
      try await vault.erase(account: key)
      await rankingSync.forget()
      try Task.checkCancellation()
      phase = .unpaired
      message = "Pair this account again in Playback devices."
    } catch {
      guard !Task.isCancelled else { return }
      phase = .locked
      message = "Couldn’t read the saved Desktop connection. Unlock this device and try again."
    }
  }

  func pair(_ invitation: DesktopInvitation, catalog: (any TransferCatalog)?, shareRankings: Bool = false) async {
    guard phase == .unpaired, !Task.isCancelled else { return }
    phase = .pairing
    message = nil
    await launch { await self.exchange(invitation, catalog: catalog, shareRankings: shareRankings) }.value
  }

  private func exchange(_ invitation: DesktopInvitation, catalog: (any TransferCatalog)?, shareRankings: Bool) async {
    do {
      guard let catalog else { throw TransferError.account }
      let identity = try await catalog.transferIdentity()
      try Task.checkCancellation()
      let proof = try await catalog.pairingChallenge(account: identity, binding: invitation.binding) { [client] id in
        try await client.challenge(invitation, account: identity, sessionId: id)
      }
      try Task.checkCancellation()
      let saved = try await client.pair(invitation, account: identity, challenge: proof, shareRankings: shareRankings)
      do {
        try Task.checkCancellation()
        await rankingSync.save(shareRankings, pairing: saved)
        try Task.checkCancellation()
        guard !rankingSync.storageError else { throw ClientError.secureStorage }
        let data = try JSONEncoder().encode(saved)
        try await vault.write(String(decoding: data, as: UTF8.self), account: key)
        try Task.checkCancellation()
      } catch {
        rankingSync.clear()
        try? await client.unpair(saved)
        guard !Task.isCancelled else { return }
        phase = .unpaired
        message = "Couldn’t save this pairing in Keychain. Check linked devices on Desktop."
        return
      }
      phase = .paired(saved)
    } catch {
      guard !Task.isCancelled else { return }
      phase = .unpaired
      switch error {
      case TransferError.account: message = TransferError.account.localizedDescription
      case ClientError.unauthorized: message = "That invitation expired or was already used. Get a new one on Desktop."
      default: message = "Check that both devices use the same Jellyfin account and private network, then get a new code."
      }
    }
  }

  func disconnect(revoked: Bool = false) async {
    guard let pairing, !busy || revoked else { return }
    reset(.removing(pairing))
    await removeListeningSnapshot()
    do {
      try await vault.erase(account: key)
    } catch {
      guard phase != .retired else { return }
      feed = .offline
      await rankingSync.restore(pairing)
      guard phase != .retired else { return }
      phase = .paired(pairing)
      message = "Couldn’t remove the saved pairing. Unlock this device and try again."
      return
    }
    await rankingSync.forget()
    guard phase != .retired else { return }
    if revoked {
      message = TransferError.revoked.localizedDescription
    } else {
      do { try await client.unpair(pairing) }
      catch ClientError.unauthorized {}
      catch { message = "Removed here. To finish, remove this device on Desktop too." }
    }
    if phase != .retired { phase = .unpaired }
  }

  func monitor(_ player: PlayerStore) async {
    if phase == .initial { return await restore(catalog: player.transferCatalog) }
    while pairing != nil && !Task.isCancelled {
      await refresh(player: player)
      syncPendingListening(player)
      do { try await Task.sleep(for: .seconds(feed == .offline ? 12 : 2)) }
      catch { return }
    }
  }

  func shareRankings(_ enabled: Bool, player: PlayerStore) async {
    guard let pairing, player.desktop === self, !rankingSync.saving else { return }
    let previous = listeningTask
    sentListeningRevision = nil
    await rankingSync.save(enabled, pairing: pairing, access: listeningStorage)
    await previous?.value
    guard self.pairing == pairing, player.desktop === self, !rankingSync.storageError,
      rankingSync.enabled == enabled else { return }
    await syncListening(player, interval: .zero)?.value
  }

  func admitListeningLibraries(_ libraries: Set<String>) {
    guard libraries != listeningLibraries else { return }
    let first = listeningLibraries == nil
    listeningLibraries = libraries
    if first && !libraries.isEmpty {
      restoreListening()
    } else {
      resetListening()
      restoringListening = Task { await removeListeningSnapshot() }
    }
  }

  private var listeningScope: String? {
    guard let pairing, let access = listeningStorage, let libraries = listeningLibraries else { return nil }
    return DesktopListeningSnapshot.scope(pairing: pairing, access: access, libraries: libraries)
  }

  @discardableResult private func restoreListening() -> Task<Void, Never>? {
    guard let scope = listeningScope, let access = listeningStorage, lastListenedSync == nil else { return nil }
    restoringListening?.cancel()
    let task = Task {
      let sharing = rankingSync.storageError || rankingSync.saving ? nil : rankingSync.enabled
      let saved = try? await access.storage.desktopListening(access, scope: scope, sharing: sharing, now: .now)
      guard let saved, !Task.isCancelled, listeningScope == scope, lastListenedSync == nil else { return }
      listening = .cached(saved.peers)
      lastListenedSync = saved.synced
      if let rankings = saved.rankings { rankingSync.useCached(rankings) }
    }
    restoringListening = task
    return task
  }

  private func saveListening() async {
    guard !rankingSync.storageError, !rankingSync.saving, let scope = listeningScope, let access = listeningStorage,
      let peers = listening.peers, let synced = lastListenedSync else { return }
    let snapshot = DesktopListeningSnapshot(scope: scope, synced: synced,
      peers: peers, rankings: rankingSync.enabled ? rankingSync.state.results : nil)
    try? await access.storage.saveDesktopListening(snapshot, access: access)
  }

  private func removeListeningSnapshot() async {
    guard let access = listeningStorage else { return }
    try? await access.storage.saveDesktopListening(nil, access: access)
  }

  private func resetListening() {
    restoringListening?.cancel()
    restoringListening = nil
    lastListenedSync = nil
    rankingSync.resetExchange()
    listeningTask?.cancel()
    listeningTask = nil
    listening = .waiting
    lastSync = nil
    sentListeningRevision = nil
  }

  @discardableResult
  func syncPendingListening(_ player: PlayerStore) -> Task<Void, Never>? {
    let revision = player.listeningTimeRevision
    guard sentListeningRevision != revision || rankingSync.needsRetry(for: revision) else { return nil }
    return syncListening(player, interval: .seconds(60))
  }

  @discardableResult
  func syncListening(_ player: PlayerStore, interval: Duration = .seconds(10)) -> Task<Void, Never>? {
    guard let pairing, pairing.account != nil, player.desktop === self, !Task.isCancelled,
      feed != .offline, listeningLibraries?.isEmpty != true, !rankingSync.saving else { return nil }
    if let listeningTask { return listeningTask }
    let now = listeningClock()
    if let lastSync, lastSync.duration(to: now) < interval { return nil }
    lastSync = now
    let task = Task {
      defer { if !Task.isCancelled { listeningTask = nil } }
      if listeningLibraries == nil { try? await player.browser?.prepareSavedQueueLibraries() }
      await restoringListening?.value
      guard !Task.isCancelled, player.desktop === self, self.pairing == pairing,
        listeningScope != nil, feed != .offline else { return }
      do {
        let revision = player.listeningTimeRevision
        let phone = try await player.listeningTime()
        try Task.checkCancellation()
        let exchange = try await client.listening(phone, pairing: pairing)
        guard !Task.isCancelled, player.desktop === self, self.pairing == pairing else { return }
        sentListeningRevision = revision
        lastListenedSync = .now
        let peers = exchange.devices.filter { $0.id != phone.id }
        if listening != .available(peers) { listening = .available(peers) }
        await rankingSync.exchange(
          exchange, phone: phone, player: player, pairing: pairing, client: client, clock: listeningClock)
        guard !Task.isCancelled, player.desktop === self, self.pairing == pairing else { return }
        await saveListening()
      } catch {
        guard !Task.isCancelled, player.desktop === self, self.pairing == pairing else { return }
        if error as? TransferError == .revoked || error as? TransferError == .permission
          || error as? TransferError == .account || error as? ClientError == .unauthorized
          || error as? ClientError == .forbidden {
          return await failed(error)
        }
        sentListeningRevision = nil
        rankingSync.pause()
        listening = listening.peers.map(Listening.cached) ?? .unavailable
      }
    }
    listeningTask = task
    return task
  }

  func refresh(player: PlayerStore) async {
    guard let pairing, player.desktop === self, !Task.isCancelled,
      work == nil, !busy else { return }
    await run { await self.read(pairing, player: player, poll: true) }
  }

  func read(_ pairing: DesktopPairing, player: PlayerStore, poll: Bool = false) async {
    guard let catalog = player.transferCatalog, !Task.isCancelled else { return }
    do {
      if feed == .offline {
        let identity = try await catalog.transferIdentity()
        try Task.checkCancellation()
        guard identity == pairing.account else { return await disconnect(revoked: true) }
      }
      let snapshot = try await client.snapshot(pairing)
      try Task.checkCancellation()
      try accept(snapshot, player: player, catalog: catalog)
      if poll { try await heartbeat(player, pairing: pairing) }
    } catch {
      if !Task.isCancelled { await failed(error) }
    }
  }

  func accept(_ snapshot: DesktopSnapshot, player: PlayerStore, catalog: any TransferCatalog) throws {
    guard let grant = snapshot.transfer, let output = snapshot.output else {
      feed = .unavailable
      remote.clear()
      clearActivity()
      message = "Choose a Jellyfin song on your Mac to use it for playback."
      return
    }
    guard pairing?.account?.matches(grant) == true else { throw TransferError.account }
    if case .limited(let review) = activity, grant != review.access {
      activity = .failed(TransferError.changed.localizedDescription)
    }
    try remote.accept(snapshot.playback, access: grant, catalog: catalog)
    if remote.playing && player.playbackRequested { player.yieldToMedia() }
    remote.output = remote.playing ? .desktop : (player.playbackRequested ? .phone : output)
    feed = .ready(grant)
    message = nil
  }

  func failed(_ error: Error) async {
    if error as? ClientError == .unauthorized || error as? TransferError == .revoked {
      return await disconnect(revoked: true)
    }
    if case .limited = activity { activity = .idle }
    feed = .offline
    message = (error as? TransferError)?.localizedDescription
    if error as? TransferError == .account || error as? TransferError == .permission
      || error as? ClientError == .forbidden {
      resetListening()
      remote.clear()
      acknowledgments.removeAll()
      await removeListeningSnapshot()
    } else {
      lastSync = nil
      sentListeningRevision = nil
      rankingSync.pause()
      if case .available(let peers) = listening { listening = .cached(peers) }
      remote.freeze()
    }
  }

  func clearActivity() {
    if !busy { activity = .idle }
  }

  func heartbeat(_ player: PlayerStore, pairing: DesktopPairing, selection: PlaybackOutput? = nil) async throws {
    guard let access else { return }
    var report = player.presence(for: access, output: remote.output)
    report.selectOutput = selection
    let reply = try await client.presence(report, pairing: pairing)
    try Task.checkCancellation()
    if report.phoneState == player.phoneState && !remote.playing && !player.playbackRequested {
      remote.output = reply.output
    }
    guard let request = reply.request, selection == nil else { return }
    let success: Bool
    if let prior = acknowledgments.first(where: { $0.id == request.requestId }) {
      success = prior.success
    } else {
      success = await handle(request, player: player, access: access)
      guard self.pairing == pairing else { return }
      if acknowledgments.count == 64 { acknowledgments.removeFirst() }
      acknowledgments.append((request.requestId, success))
    }
    try Task.checkCancellation()
    guard let grant = self.access else { return }
    var ack = player.presence(for: grant, output: remote.output)
    ack.ackRequestId = request.requestId.uuidString.lowercased()
    ack.ackSucceeded = success
    _ = try await client.presence(ack, pairing: pairing)
  }
}
