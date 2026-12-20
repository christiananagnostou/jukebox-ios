import Foundation

extension LinkedDesktop {
  func handle(_ request: PhoneRequest, player: PlayerStore, access: TransferAccess) async -> Bool {
    guard request.matches(access, state: player.phoneState), !busy,
      !Task.isCancelled, self.access == access else { return false }
    switch request.direction {
    case .toPhone, .toDesktop:
      let pull = request.direction == .toPhone
      guard pull == player.macSelected else { return false }
      return await performMove(pull ? .toPhone : .toDesktop, player: player, requestID: request.requestId)
    case .pausePhone:
      if player.playbackRequested { player.pause() }
      return !player.playbackRequested
    case .command:
      guard !player.macSelected, !remote.playing else { return false }
      activity = .command
      defer { if activity == .command { activity = .idle } }
      do {
        try await player.handlePhoneCommand(request, access: access)
        return true
      } catch { return false }
    }
  }

  func send(
    _ action: PlaybackAction, player: PlayerStore,
    completion: (@MainActor (Bool) -> Void)? = nil
  ) {
    guard player.desktop === self, player.macSelected, !busy,
      let pairing, let access, let catalog = player.transferCatalog else {
      if access == nil { player.playbackDeviceError("Mac unavailable. Check Playback devices.") }
      completion?(false)
      return
    }
    let current = remote.queue?.current.id
    activity = .command
    launch { [self] in
      var accepted = false
      defer {
        if activity == .command { activity = .idle }
        completion?(accepted)
      }
      do {
        try Task.checkCancellation()
        let result = try await client.command(action, access: access, current: current, pairing: pairing)
        try Task.checkCancellation()
        try accept(result, player: player, catalog: catalog)
        accepted = true
      } catch {
        guard !Task.isCancelled else { return }
        if let issue = error as? TransferError, issue == .changed || issue == .unavailable {
          player.playbackDeviceError(issue.localizedDescription)
          await read(pairing, player: player)
        } else {
          await failed(error)
          if player.desktop === self { player.playbackDeviceError(message ?? "Couldn’t confirm playback on the Mac.") }
        }
      }
    }
  }

  func page(after offset: Int, version: DesktopPlayback.Queue.ID) async throws -> DesktopPlayback.Queue {
    guard let pairing, let access, remote.output == .desktop,
      remote.queue?.id == version else { throw TransferError.permission }
    let page = try await client.queue(pairing, version: version, offset: offset)
    try Task.checkCancellation()
    guard self.pairing == pairing, remote.output == .desktop, remote.queue?.id == version,
      self.access?.serverId == access.serverId, self.access?.userId == access.userId,
      page.upNext.allSatisfy({ access.song($0) != nil }) else { throw TransferError.changed }
    return page
  }

  func select(_ output: PlaybackOutput, player: PlayerStore) async {
    guard let pairing, !busy, !Task.isCancelled, player.desktop === self, output != remote.output else { return }
    if feed == .offline, output == .phone {
      remote.clear()
      return
    }
    guard access != nil else { return }
    if output == .phone ? remote.current != nil : player.current != nil {
      await transfer(output == .phone ? .toPhone : .toDesktop, player: player)
      return
    }
    activity = .selecting(output)
    await run { [self] in
      do {
        try Task.checkCancellation()
        try await heartbeat(player, pairing: pairing, selection: output)
        activity = remote.output == output ? .idle : .failed(TransferError.changed.localizedDescription)
      } catch {
        guard self.pairing == pairing else { return }
        activity = .idle
        if !Task.isCancelled { await failed(error) }
      }
    }
  }
}
