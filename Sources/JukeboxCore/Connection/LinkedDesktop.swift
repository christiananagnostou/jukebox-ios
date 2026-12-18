import Foundation
import Observation

@MainActor @Observable final class LinkedDesktop {
  enum Phase { case initial, unpaired, pairing, paired, removing, locked }
  enum Feed: Equatable { case waiting, offline, playback(DesktopPlayback) }

  private let vault: any TokenVault
  private let key: String
  private let client: DesktopClient
  private var pairing: DesktopPairing?
  let remote = DesktopPlayer()
  private(set) var commandBusy = false
  private var verified: SharingAccount?
  private var acknowledgments: [(UUID, Bool)] = []
  @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
  private var retired = false
  private var revision = 0
  private(set) var phase = Phase.initial
  private(set) var feed = Feed.waiting
  private(set) var message: String?
  private(set) var access: TransferAccess?
  private(set) var move = Move.idle

  enum Move: Equatable {
    case idle
    case preparing(TransferDirection)
    case limited(Review)
    case committing(TransferDirection)
    case failed(String)
    case sent
    case received

    var busy: Bool {
      switch self {
      case .preparing, .committing: true
      default: false
      }
    }
  }

  struct Review: Equatable {
    let access: TransferAccess
    let direction: TransferDirection
    let source: TransferSong
    let entry: String
    let next: [String]
  }

  var deviceName: String? { pairing?.deviceName }
  var origin: URL? { pairing?.origin }

  nonisolated static func vaultKey(_ account: String) -> String {
    storageKey(["jukebox-desktop-v1", account])
  }

  init(account: String, vault: any TokenVault, transport: (any HTTPTransport)? = nil) {
    self.key = Self.vaultKey(account)
    self.vault = vault
    client = DesktopClient(transport: transport ?? LiveHTTP(maximumBytes: 524_288))
  }

  private func owned(_ operation: @escaping @MainActor () async -> Void) async {
    guard !retired, !Task.isCancelled else { return }
    let id = UUID()
    let task = Task { if !Task.isCancelled { await operation() } }
    tasks[id] = task
    defer { tasks[id] = nil }
    await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
  }

  private func cancelOperations() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll()
  }

  func retire() {
    cancelOperations()
    retired = true
    revision += 1
    pairing = nil
    phase = .unpaired
    feed = .waiting
    resetConnection()
    access = nil
    move = .idle
  }

  func restore(catalog: (any TransferCatalog)? = nil) async {
    guard !retired, phase == .initial || phase == .locked else { return }
    let owner = revision
    do {
      let value = try await vault.read(account: key)
      guard owner == revision, phase == .initial || phase == .locked else { return }
      if let value {
        let saved = try JSONDecoder().decode(DesktopPairing.self, from: Data(value.utf8))
        try saved.validate()
        if let catalog, saved.account != nil {
          do {
            let identity = try await catalog.transferIdentity()
            guard owner == revision, !Task.isCancelled, phase == .initial || phase == .locked else { return }
            verified = identity
          } catch {
            guard owner == revision, !Task.isCancelled else { return }
            pairing = saved
            phase = .paired
            feed = .offline
            return
          }
        }
        guard let account = saved.account, catalog == nil || account == verified else {
          try await vault.erase(account: key)
          guard owner == revision else { return }
          phase = .unpaired
          message = "Pair this account again in Playback devices."
          return
        }
        pairing = saved
      }
      phase = pairing == nil ? .unpaired : .paired
      message = nil
    } catch {
      guard owner == revision else { return }
      phase = .locked
      message = "Couldn’t read the saved Desktop connection. Unlock this device and try again."
    }
  }

  private func resetConnection() {
    remote.clear()
    verified = nil
    commandBusy = false
    acknowledgments.removeAll()
  }

  func pair(_ invitation: DesktopInvitation, catalog: (any TransferCatalog)?) async {
    await owned { await self.exchange(invitation, catalog: catalog) }
  }

  private func exchange(_ invitation: DesktopInvitation, catalog: (any TransferCatalog)?) async {
    guard !retired, phase == .unpaired else { return }
    phase = .pairing
    message = nil
    revision += 1
    let owner = revision
    do {
      guard let catalog else { throw TransferError.account }
      let identity = try await catalog.transferIdentity()
      guard owner == revision, !Task.isCancelled else { throw CancellationError() }
      let proof = try await catalog.pairingChallenge(account: identity, binding: invitation.binding) { [client] id in
        try await client.challenge(invitation, account: identity, sessionId: id)
      }
      guard owner == revision, !Task.isCancelled else { throw CancellationError() }
      let saved = try await client.pair(invitation, account: identity, challenge: proof)
      do {
        guard owner == revision else { throw CancellationError() }
        let data = try JSONEncoder().encode(saved)
        try await vault.write(String(decoding: data, as: UTF8.self), account: key)
      } catch {
        try? await client.unpair(saved)
        guard owner == revision else { return }
        phase = .unpaired
        message = "Couldn’t save this pairing in Keychain. Check linked devices on Desktop."
        return
      }
      guard owner == revision else { return }
      verified = identity
      pairing = saved
      phase = .paired
      feed = .waiting
    } catch {
      guard owner == revision else { return }
      phase = .unpaired
      message = error as? TransferError == .account ? TransferError.account.localizedDescription
        : error as? ClientError == .unauthorized
        ? "That invitation expired or was already used. Get a new one on Desktop."
        : "Check that both devices use the same Jellyfin account and private network, then get a new code."
    }
  }

  func refresh(player: PlayerStore? = nil) async {
    await owned { await self.read(player: player, poll: true) }
  }

  private func read(player: PlayerStore?, poll: Bool) async {
    guard let pairing, phase == .paired, !Task.isCancelled, !move.busy, !commandBusy else { return }
    revision += 1
    let owner = revision
    do {
      if let player {
        guard player.desktop === self, let catalog = player.transferCatalog else { return }
        if verified == nil {
          let identity = try await catalog.transferIdentity()
          guard owner == revision, !Task.isCancelled else { return }
          verified = identity
        }
        guard let saved = pairing.account, verified == saved else {
          await disconnect(revoked: true)
          return
        }
        let snapshot = try await client.snapshot(pairing)
        guard owner == revision, !Task.isCancelled else { return }
        try accept(snapshot, player: player, catalog: catalog)
        if poll { try await heartbeat(player, pairing: pairing, owner: owner) }
      } else {
        guard verified != nil, pairing.account == verified else { throw TransferError.account }
        let snapshot = try await client.snapshot(pairing)
        guard owner == revision, !Task.isCancelled else { return }
        access = snapshot.transfer
        feed = .playback(snapshot.playback)
      }
    } catch {
      guard owner == revision, !Task.isCancelled else { return }
      await failed(error)
    }
  }

  private func accept(_ snapshot: DesktopSnapshot, player: PlayerStore, catalog: any TransferCatalog) throws {
    guard let grant = snapshot.transfer, let output = snapshot.output else {
      access = nil
      remote.clear()
      feed = .playback(.stopped)
      message = "Choose a Jellyfin song on your Mac to use it for playback."
      return
    }
    guard verified?.matches(grant) == true else { throw TransferError.account }
    if case .limited(let review) = move, grant != review.access {
      move = .failed(TransferError.changed.localizedDescription)
    }
    try remote.accept(snapshot.playback, access: grant, catalog: catalog)
    if remote.playing && player.playbackRequested { player.yieldToMedia() }
    remote.output = remote.playing ? .desktop : (player.playbackRequested ? .phone : output)
    access = grant
    feed = .playback(snapshot.playback)
    message = nil
  }

  private func failed(_ error: Error) async {
    if error as? ClientError == .unauthorized || error as? TransferError == .revoked {
      await disconnect(revoked: true)
      return
    }
    if case .limited = move { move = .idle }
    access = nil
    feed = .offline
    remote.freeze()
    message = (error as? TransferError)?.localizedDescription
    if error as? TransferError == .account || error as? TransferError == .permission {
      resetConnection()
    }
  }

  private func heartbeat(_ player: PlayerStore, pairing: DesktopPairing, owner: Int,
    selection: PlaybackOutput? = nil) async throws {
    guard let access, verified?.matches(access) == true else { return }
    var report = player.presence(for: access, output: remote.output)
    report.selectOutput = selection
    let reply = try await client.presence(report, pairing: pairing)
    guard owner == revision, !Task.isCancelled, player.desktop === self else { return }
    if report.phoneState == player.phoneState && !remote.playing && !player.playbackRequested {
      remote.output = reply.output
    }
    guard let request = reply.request, selection == nil else { return }
    let success: Bool
    if let prior = acknowledgments.first(where: { $0.0 == request.requestId }) {
      success = prior.1
    } else {
      if acknowledgments.count == 64 { acknowledgments.removeFirst() }
      acknowledgments.append((request.requestId, false))
      success = await handle(request, player: player, access: access)
      guard phase == .paired, self.pairing?.origin == pairing.origin, player.desktop === self,
        let index = acknowledgments.firstIndex(where: { $0.0 == request.requestId }) else { return }
      acknowledgments[index].1 = success
    }
    guard !Task.isCancelled, let grant = self.access, verified?.matches(grant) == true else { return }
    var ack = player.presence(for: grant, output: remote.output)
    ack.ackRequestId = request.requestId.uuidString.lowercased()
    ack.ackSucceeded = success
    _ = try await client.presence(ack, pairing: pairing)
  }

  private func handle(_ request: PhoneRequest, player: PlayerStore, access: TransferAccess) async -> Bool {
    guard request.matches(access, state: player.phoneState), !move.busy, !commandBusy,
      !Task.isCancelled, self.access == access else { return false }
    switch request.direction {
    case .toPhone, .toDesktop:
      let pull = request.direction == .toPhone
      guard pull == player.macSelected else { return false }
      await transfer(pull ? .toPhone : .toDesktop, player: player, requestID: request.requestId)
      return move == (pull ? .received : .sent)
    case .pausePhone:
      if player.playbackRequested { player.pause() }
      return !player.playbackRequested
    case .command:
      guard !player.macSelected, !remote.playing else { return false }
      do {
        try await player.handlePhoneCommand(request, access: access)
        return true
      } catch { return false }
    }
  }

  func send(_ action: PlaybackAction, player: PlayerStore, entry: String? = nil,
    positionMs: Int? = nil, itemIds: [String]? = nil) {
    guard player.desktop === self, player.macSelected, !commandBusy, !move.busy,
      phase == .paired, let pairing, let access, verified?.matches(access) == true,
      let catalog = player.transferCatalog else {
      if self.access == nil { player.playbackDeviceError("Mac unavailable. Check Playback devices.") }
      return
    }
    revision += 1
    let owner = revision
    commandBusy = true
    let taskID = UUID()
    tasks[taskID] = Task {
      defer {
        tasks[taskID] = nil
        if owner == revision { commandBusy = false }
      }
      do {
        guard owner == revision else { return }
        let current = action == .seek || action.takesItems ? nil : remote.session?.current.id
        let command = try DesktopCommand(action, access: access, entryId: entry ?? current,
          positionMs: positionMs, itemIds: itemIds)
        let result = try await client.command(command, pairing: pairing)
        guard owner == revision, player.desktop === self else { return }
        try accept(result, player: player, catalog: catalog)
      } catch {
        guard owner == revision else { return }
        commandBusy = false
        if let issue = error as? TransferError, issue == .changed || issue == .unavailable {
          player.playbackDeviceError(issue.localizedDescription)
          await refresh(player: player)
        } else {
          await failed(error)
          if player.desktop === self { player.playbackDeviceError(message ?? "Couldn’t confirm playback on the Mac.") }
        }
      }
    }
  }

  func page(after offset: Int, session: DesktopPlayback.Session) async throws -> DesktopPlayback.Session {
    guard phase == .paired, let pairing, let access, remote.output == .desktop,
      verified?.matches(access) == true else { throw TransferError.permission }
    let page = try await client.queue(pairing, session: session, offset: offset)
    guard phase == .paired, remote.output == .desktop, remote.session?.sessionId == session.sessionId,
      remote.session?.revision == session.revision, remote.session?.current.id == session.current.id,
      self.access?.serverId == access.serverId, self.access?.userId == access.userId,
      page.upNext.allSatisfy({ access.song($0) != nil }) else { throw TransferError.changed }
    return page
  }

  func select(_ output: PlaybackOutput, player: PlayerStore) async {
    await owned { await self.changeOutput(output, player: player) }
  }

  private func changeOutput(_ output: PlaybackOutput, player: PlayerStore) async {
    guard phase == .paired, let pairing, !move.busy, !commandBusy,
      player.desktop === self, output != remote.output else { return }
    if case .offline = feed, output == .phone {
      remote.clear()
      return
    }
    guard access != nil else { return }
    if (output == .phone ? remote.current != nil : player.current != nil) {
      await transfer(output == .phone ? .toPhone : .toDesktop, player: player)
    } else {
      revision += 1
      let owner = revision
      commandBusy = true
      defer { if owner == revision { commandBusy = false } }
      do {
        try await heartbeat(player, pairing: pairing, owner: owner, selection: output)
        if owner == revision && remote.output != output { move = .failed(TransferError.changed.localizedDescription) }
      } catch {
        if owner == revision { await failed(error) }
      }
    }
  }

  func disconnect(revoked: Bool = false) async {
    guard let pairing, phase == .paired, !move.busy else { return }
    phase = .removing
    if !revoked { cancelOperations() }
    revision += 1
    feed = .waiting
    resetConnection()
    access = nil
    move = .idle
    do {
      try await vault.erase(account: key)
    } catch {
      guard !retired else { return }
      phase = .paired
      message = "Couldn’t remove the saved pairing. Unlock this device and try again."
      return
    }
    self.pairing = nil
    message = revoked ? TransferError.revoked.localizedDescription : nil
    if !revoked {
      do { try await client.unpair(pairing) }
      catch ClientError.unauthorized {}
      catch { message = "Removed here. To finish, remove this device on Desktop too." }
    }
    phase = .unpaired
  }

  func clearMove() {
    if !move.busy { move = .idle }
  }

  func transfer(_ direction: TransferDirection, player: PlayerStore, accepting review: Review? = nil,
    requestID: UUID = UUID()) async {
    await owned { await self.movePlayback(direction, player: player, accepting: review, requestID: requestID) }
  }

  private func movePlayback(_ direction: TransferDirection, player: PlayerStore, accepting review: Review?,
    requestID: UUID) async {
    guard phase == .paired, !move.busy, !commandBusy, let access, let pairing,
      player.desktop === self, case .playback(let playback) = feed else { return }
    revision += 1
    let owner = revision
    move = .preparing(direction)
    var paused = !player.playbackRequested
    var pending: DesktopTransfer?
    do {
      let anchor = try player.transferAnchor()
      let request: TransferRequest
      let entry: String
      let limited: Bool
      switch direction {
      case .toPhone:
        guard case .active(let session) = playback, let song = access.song(session.current) else {
          throw TransferError.unavailable
        }
        entry = session.current.entryId
        paused = session.status == .paused
        request = TransferRequest(access: access, id: requestID, song: song, entry: entry)
        limited = false
      case .toDesktop:
        guard let current = player.current, let position = player.transferPosition,
          player.phase == .playing || player.phase == .paused else { throw TransferError.changed }
        let future = player.queue.entries.dropFirst(player.queue.index + 1)
        let next = future.prefix(TransferRequest.nextLimit).map { $0.track.id }
        guard JellyfinID.valid(current.track.id), next.allSatisfy(JellyfinID.valid) else {
          throw TransferError.unavailable
        }
        entry = current.id.uuidString
        request = TransferRequest(access: access, id: requestID, item: current.track.id, position: position,
          next: next, paused: paused)
        limited = future.count > next.count
      }
      try await anchor.catalog.verifyTransfer(access)
      guard revision == owner, anchor.current() else { throw TransferError.changed }
      let operation = DesktopTransfer(client: client, pairing: pairing, request: request)
      pending = operation
      let prepared = try await operation.prepare()
      guard revision == owner, anchor.current() else { throw TransferError.changed }
      let proposal = Review(access: access, direction: direction, source: request.source, entry: entry,
        next: prepared.nextItemIds)
      if let review {
        guard review == proposal else { throw TransferError.changed }
      } else if limited || prepared.hasMore {
        await operation.cancel()
        if revision == owner { move = .limited(proposal) }
        return
      }
      switch direction {
      case .toPhone:
        let queue = try await player.prepareIncoming(prepared, anchor: anchor)
        guard revision == owner, queue.current(), queue.audio.ready() else { throw TransferError.changed }
        move = .committing(direction)
        pending = nil
        let receipt = try await operation.commit(prepared, positionMs: nil)
        guard revision == owner else { return }
        try await player.receiveIncoming(queue, positionMs: receipt.positionMs, paused: paused)
        guard revision == owner else { return }
        remote.output = .phone
        move = .received
      case .toDesktop:
        let position = try player.pauseForTransfer(anchor)
        guard revision == owner else { throw TransferError.changed }
        move = .committing(direction)
        pending = nil
        _ = try await operation.commit(prepared, positionMs: position)
        guard revision == owner else { return }
        guard player.current?.id.uuidString == entry, !player.playbackRequested else {
          throw TransferError.interrupted
        }
        player.yieldToMedia()
        remote.output = .desktop
        move = .sent
      }
    } catch {
      if let pending { await pending.cancel() }
      guard revision == owner else { return }
      move = .failed((error as? TransferError)?.localizedDescription
        ?? "Couldn’t move playback. Check both devices and try again.")
      if error as? TransferError == .revoked {
        await disconnect(revoked: true)
        return
      }
    }
    if move == .sent || move == .received { await read(player: player, poll: false) }
  }
}
