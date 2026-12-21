import Foundation
import Observation

@MainActor @Observable final class RankingSync {
  enum State: Equatable {
    case waiting, unsupported, off, needsDesktop, removing, unavailable
    case shared(RankingExchange)

    var results: RankingExchange? {
      if case .shared(let result) = self { return result }
      return nil
    }
  }

  private let vault: any TokenVault
  private let key: String
  private(set) var revision = 0
  private(set) var state = State.waiting {
    didSet {
      if state.results == nil { acknowledged = nil }
      if oldValue.results != state.results { revision &+= 1 }
    }
  }
  var needsRetry: Bool { state == .removing || state == .unavailable }
  private(set) var enabled = false
  private(set) var saving = false
  private(set) var storageError = false
  @ObservationIgnored private var acknowledged: ListeningItems?
  @ObservationIgnored private var lastExchange: ContinuousClock.Instant?
  @ObservationIgnored private var generation = UUID()

  nonisolated static func vaultKey(_ account: String) -> String {
    storageKey(["listening-grant", account])
  }

  init(vault: any TokenVault, account: String) {
    self.vault = vault
    key = Self.vaultKey(account)
  }

  func clear() {
    generation = UUID()
    enabled = false
    saving = false
    storageError = false
    resetExchange()
  }

  func resetExchange() {
    state = .waiting
    lastExchange = nil
  }

  func restore(_ pairing: DesktopPairing) async {
    let ticket = generation
    do {
      let saved = try await vault.read(account: key)
      guard ticket == generation, !Task.isCancelled else { return }
      enabled = saved == pairing.rankingGrant
      storageError = false
    } catch {
      if ticket == generation { storageError = true }
    }
  }

  func forget() async {
    try? await vault.erase(account: key)
  }

  func save(_ value: Bool, pairing: DesktopPairing) async {
    let ticket = generation
    saving = true
    resetExchange()
    do {
      if value { try await vault.write(pairing.rankingGrant, account: key) }
      else { try await vault.erase(account: key) }
      guard ticket == generation else { return }
      enabled = value
      storageError = false
      state = value ? .waiting : .removing
    } catch {
      guard ticket == generation else { return }
      storageError = true
    }
    saving = false
  }

  func exchange(_ report: ListeningExchange, phone: ListeningDevice, player: PlayerStore,
    pairing: DesktopPairing, client: DesktopClient) async {
    guard !storageError, !saving, !Task.isCancelled else { return }
    guard let granted = report.rankingsEnabled else { state = .unsupported; return }
    if !enabled, report.rankingsShared != true && state != .removing {
      state = .off
      return
    }
    if enabled && !granted {
      state = .needsDesktop
      return
    }
    let peers = Set(report.devices.map(\.id)).subtracting([phone.id])
    if let lastExchange, let prior = state.results, report.rankingsShared == true,
      Set(prior.devices.map(\.deviceId)) == peers, lastExchange.duration(to: .now) < .seconds(60) {
      return
    }
    let ticket = generation
    do {
      let local = enabled ? try await player.listeningItems() : nil
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      let upload = await local?.changes(since: report.rankingsShared == true ? acknowledged : nil)
      try Task.checkCancellation()
      let result = try await client.rankings(upload, phone: phone, peers: peers, pairing: pairing)
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      if !enabled { state = .off }
      else if !result.enabled { state = .needsDesktop }
      else {
        acknowledged = local
        lastExchange = .now
        if state.results != result { state = .shared(result) }
      }
    } catch {
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      state = enabled ? .unavailable : .removing
    }
  }
}
