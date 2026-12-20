import Foundation

extension LinkedDesktop {
  struct Review: Equatable {
    let access: TransferAccess
    let direction: TransferDirection
    let source: TransferSong
    let entry: String
    let next: [String]
  }

  private struct Plan {
    let request: TransferRequest
    let entry: String
    let paused: Bool
    let limited: Bool
  }

  private enum PreparedMove {
    case review(Review)
    case receive(TransferReceipt, IncomingQueue)
    case send(TransferReceipt, position: Int)
  }

  private func plan(_ direction: TransferDirection, id: UUID, access: TransferAccess, player: PlayerStore) throws -> Plan {
    switch direction {
    case .toPhone:
      guard let current = remote.queue?.current, let song = access.song(current) else {
        throw TransferError.unavailable
      }
      return Plan(request: TransferRequest(access: access, id: id, song: song, entry: current.id),
        entry: current.id, paused: !remote.playing, limited: false)
    case .toDesktop:
      guard let current = player.current, let position = player.transferPosition,
        player.phase == .playing || player.phase == .paused else { throw TransferError.changed }
      let future = player.queue.entries.dropFirst(player.queue.index + 1)
      let next = future.prefix(TransferRequest.nextLimit).map(\.track.id)
      guard JellyfinID.valid(current.track.id), next.allSatisfy(JellyfinID.valid) else {
        throw TransferError.unavailable
      }
      let request = TransferRequest(access: access, id: id, item: current.track.id, position: position,
        next: next, paused: !player.playbackRequested)
      return Plan(request: request, entry: current.id.uuidString, paused: !player.playbackRequested,
        limited: future.count > next.count)
    }
  }

  func transfer(_ direction: TransferDirection, player: PlayerStore, accepting review: Review? = nil) async {
    guard !busy, !Task.isCancelled, player.desktop === self, access != nil else { return }
    activity = .preparing(direction)
    await run { [self] in
      _ = await performMove(direction, player: player, requestID: UUID(), accepting: review)
    }
  }

  func performMove(_ direction: TransferDirection, player: PlayerStore, requestID: UUID,
    accepting review: Review? = nil) async -> Bool {
    guard let pairing, let access, player.desktop === self else { return false }
    activity = .preparing(direction)
    do {
      try Task.checkCancellation()
      let anchor = try player.transferAnchor()
      let plan = try plan(direction, id: requestID, access: access, player: player)
      try await anchor.catalog.verifyTransfer(access)
      guard anchor.current() else { throw TransferError.changed }
      let operation = DesktopTransfer(client: client, pairing: pairing, request: plan.request)
      let staged = try await stage(operation, plan: plan, anchor: anchor, access: access, review: review, player: player)
      switch staged {
      case .review(let proposal):
        try Task.checkCancellation()
        activity = .limited(proposal)
        return false
      case .receive(let prepared, let queue):
        activity = .committing(.toPhone)
        let receipt = try await operation.commit(prepared, positionMs: nil)
        try await player.receiveIncoming(queue, positionMs: receipt.positionMs, paused: plan.paused)
      case .send(let prepared, let position):
        activity = .committing(.toDesktop)
        _ = try await operation.commit(prepared, positionMs: position)
        guard !Task.isCancelled, player.current?.id.uuidString == plan.entry, !player.playbackRequested else {
          throw TransferError.interrupted
        }
        player.yieldToMedia()
      }
      try Task.checkCancellation()
      remote.output = direction == .toPhone ? .phone : .desktop
      await read(pairing, player: player)
      if self.pairing == pairing { activity = .idle }
      return true
    } catch {
      guard self.pairing == pairing else { return false }
      if Task.isCancelled {
        activity = .idle
      } else if error as? TransferError == .revoked {
        await disconnect(revoked: true)
      } else {
        activity = .failed((error as? TransferError)?.localizedDescription
          ?? "Couldn’t move playback. Check both devices and try again.")
      }
      return false
    }
  }

  private func stage(_ operation: DesktopTransfer, plan: Plan, anchor: TransferAnchor,
    access: TransferAccess, review: Review?, player: PlayerStore) async throws -> PreparedMove {
    let direction = plan.request.direction
    do {
      let prepared = try await operation.prepare()
      guard anchor.current() else { throw TransferError.changed }
      let proposal = Review(access: access, direction: direction, source: plan.request.source,
        entry: plan.entry, next: prepared.nextItemIds)
      if let review {
        guard review == proposal else { throw TransferError.changed }
      } else if plan.limited || prepared.hasMore {
        await operation.cancel()
        return .review(proposal)
      }
      switch direction {
      case .toPhone:
        let queue = try await player.prepareIncoming(prepared, anchor: anchor)
        guard queue.current(), queue.audio.ready() else { throw TransferError.changed }
        return .receive(prepared, queue)
      case .toDesktop:
        return .send(prepared, position: try player.pauseForTransfer(anchor))
      }
    } catch {
      await operation.cancel()
      throw error
    }
  }
}
