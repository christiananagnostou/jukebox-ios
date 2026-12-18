import Foundation
import Observation

@MainActor @Observable final class LinkedDesktop {
  enum Phase { case initial, unpaired, pairing, paired, removing, locked }
  enum Feed { case waiting, offline, playback(DesktopPlayback) }

  private let vault: any TokenVault
  private let key: String
  private let client: DesktopClient
  private var pairing: DesktopPairing?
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
    client = DesktopClient(transport: transport ?? LiveHTTP(maximumBytes: 65_536))
  }

  func retire() {
    retired = true
    revision += 1
    pairing = nil
    phase = .unpaired
    feed = .waiting
    access = nil
    move = .idle
  }

  func restore() async {
    guard !retired, phase == .initial || phase == .locked else { return }
    let owner = revision
    do {
      let value = try await vault.read(account: key)
      guard owner == revision, phase == .initial || phase == .locked else { return }
      if let value {
        let saved = try JSONDecoder().decode(DesktopPairing.self, from: Data(value.utf8))
        try saved.validate()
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

  func pair(_ invitation: DesktopInvitation) async {
    guard !retired, phase == .unpaired else { return }
    phase = .pairing
    message = nil
    revision += 1
    let owner = revision
    do {
      let saved = try await client.pair(invitation)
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
      pairing = saved
      phase = .paired
      feed = .waiting
    } catch {
      guard owner == revision else { return }
      phase = .unpaired
      message = error as? ClientError == .unauthorized
        ? "That invitation expired or was already used. Get a new one on Desktop."
        : "Couldn’t connect. Check that Desktop is sharing and reachable, then try a new code."
    }
  }

  func refresh() async {
    guard let pairing, phase == .paired, !Task.isCancelled, !move.busy else { return }
    revision += 1
    let owner = revision
    do {
      let snapshot = try await client.snapshot(pairing)
      guard owner == revision, !Task.isCancelled else { return }
      if case .limited(let review) = move, snapshot.transfer != review.access {
        move = .failed(TransferError.changed.localizedDescription)
      }
      access = snapshot.transfer
      feed = .playback(snapshot.playback)
    } catch {
      guard owner == revision, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized {
        await disconnect(revoked: true)
      } else {
        if case .limited = move { move = .idle }
        access = nil
        feed = .offline
      }
    }
  }

  func disconnect(revoked: Bool = false) async {
    guard let pairing, phase == .paired, !move.busy else { return }
    phase = .removing
    revision += 1
    feed = .waiting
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

  func transfer(_ direction: TransferDirection, player: PlayerStore, accepting review: Review? = nil) async {
    guard phase == .paired, !move.busy, let access, let pairing,
      player.desktop === self, case .playback(let playback) = feed else { return }
    revision += 1
    let owner = revision
    move = .preparing(direction)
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
        request = TransferRequest(access: access, song: song, entry: entry)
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
        request = TransferRequest(access: access, item: current.track.id, position: position, next: next)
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
        try await player.receiveIncoming(queue, positionMs: receipt.positionMs)
        guard revision == owner else { return }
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
    await refresh()
  }
}
