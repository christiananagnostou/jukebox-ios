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

  var deviceName: String? { pairing?.deviceName }
  var origin: URL? { pairing?.origin }

  nonisolated static func vaultKey(_ account: String) -> String {
    storageKey(["jukebox-desktop-v1", account])
  }

  init(account: String, vault: any TokenVault, transport: (any HTTPTransport)? = nil) {
    self.key = Self.vaultKey(account)
    self.vault = vault
    client = DesktopClient(transport: transport ?? LiveHTTP(maximumBytes: 65_536, resourceTimeout: 5))
  }

  func retire() {
    retired = true
    revision += 1
    pairing = nil
    phase = .unpaired
    feed = .waiting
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
    guard let pairing, phase == .paired, !Task.isCancelled else { return }
    revision += 1
    let owner = revision
    do {
      let playback = try await client.playback(pairing)
      guard owner == revision, !Task.isCancelled else { return }
      feed = .playback(playback)
    } catch {
      guard owner == revision, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized {
        await disconnect(revoked: true)
      } else {
        feed = .offline
      }
    }
  }

  func disconnect(revoked: Bool = false) async {
    guard let pairing, phase == .paired else { return }
    phase = .removing
    revision += 1
    feed = .waiting
    do {
      try await vault.erase(account: key)
    } catch {
      guard !retired else { return }
      phase = .paired
      message = "Couldn’t remove the saved pairing. Unlock this device and try again."
      return
    }
    self.pairing = nil
    message = revoked ? "Desktop ended this connection. Pair again to reconnect." : nil
    if !revoked {
      do { try await client.unpair(pairing) }
      catch ClientError.unauthorized {}
      catch { message = "Removed here. To finish, remove this device on Desktop too." }
    }
    phase = .unpaired
  }
}
