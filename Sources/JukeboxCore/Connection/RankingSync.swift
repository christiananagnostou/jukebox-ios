import Foundation
import Observation

@MainActor @Observable final class RankingSync {
  enum State: Equatable {
    case waiting, unsupported, off, needsDesktop, removing, unavailable
    case shared(RankingExchange), cached(RankingExchange)

    var results: RankingExchange? {
      switch self {
      case .shared(let result), .cached(let result): result
      default: nil
      }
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
  func needsRetry(for revision: UInt64) -> Bool {
    if case .cached = state { return true }
    if let acknowledged { return acknowledged.revision != revision }
    return state == .removing || state == .unavailable
  }
  private enum Consent {
    case off, sharing, pendingRemoval
  }
  private var consent = Consent.off
  var enabled: Bool { consent == .sharing }
  private(set) var saving = false
  private(set) var storageError = false
  @ObservationIgnored private var acknowledged: (
    items: ListeningItems, revision: UInt64, time: ContinuousClock.Instant
  )?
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
    consent = .off
    saving = false
    storageError = false
    resetExchange()
  }

  func resetExchange() {
    state = consent == .pendingRemoval ? .removing : .waiting
  }

  func useCached(_ rankings: RankingExchange) {
    guard enabled, !storageError, !saving else { return }
    acknowledged = nil
    state = .cached(rankings)
  }

  func pause() {
    if case .shared(let results) = state { useCached(results) }
  }

  func restore(_ pairing: DesktopPairing) async {
    let ticket = generation
    do {
      let saved = try await vault.read(account: key)
      guard ticket == generation, !Task.isCancelled else { return }
      switch saved {
      case pairing.rankingGrant: consent = .sharing
      case pairing.pendingRankingRemoval: consent = .pendingRemoval
      default: consent = .off
      }
      resetExchange()
      storageError = false
    } catch {
      if ticket == generation { storageError = true }
    }
  }

  func forget() async {
    try? await vault.erase(account: key)
  }

  func save(_ value: Bool, pairing: DesktopPairing, access: CatalogSnapshotAccess? = nil) async {
    generation = UUID()
    let ticket = generation
    let next: Consent = value ? .sharing : (consent == .off ? .off : .pendingRemoval)
    saving = true
    resetExchange()
    do {
      switch next {
      case .sharing: try await vault.write(pairing.rankingGrant, account: key)
      case .pendingRemoval: try await vault.write(pairing.pendingRankingRemoval, account: key)
      case .off: try await vault.erase(account: key)
      }
      guard ticket == generation else { return }
      consent = next
      resetExchange()
      if !value, let access {
        try await access.storage.clearDesktopRankings(access)
        guard ticket == generation else { return }
      }
      storageError = false
    } catch {
      guard ticket == generation else { return }
      storageError = true
    }
    saving = false
  }

  func exchange(_ report: ListeningExchange, phone: ListeningDevice, player: PlayerStore,
    pairing: DesktopPairing, client: DesktopClient, clock: () -> ContinuousClock.Instant) async {
    guard !storageError, !saving, !Task.isCancelled else { return }
    guard let granted = report.rankingsEnabled else { state = .unsupported; return }
    if consent == .off, report.rankingsShared != true {
      state = .off
      return
    }
    if enabled, pairing.rankingsManagedByPhone == true, !granted || report.rankingsManagedByPhone != true {
      state = .unsupported
      return
    }
    if enabled && !granted {
      state = .needsDesktop
      return
    }
    let peers = Set(report.devices.map(\.id)).subtracting([phone.id])
    if let prior = state.results, !Set(prior.devices.map(\.deviceId)).isSubset(of: peers) {
      resetExchange()
    }
    if let acknowledged, let prior = state.results, report.rankingsShared == true,
      Set(prior.devices.map(\.deviceId)) == peers, acknowledged.time.duration(to: clock()) < .seconds(60) {
      return
    }
    let ticket = generation
    do {
      let listeningRevision = player.listeningTimeRevision
      let local = enabled ? try await player.listeningItems() : nil
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      let upload = await local?.changes(since: report.rankingsShared == true ? acknowledged?.items : nil)
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      let result = try await client.rankings(upload, phone: phone, peers: peers, pairing: pairing)
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      if !enabled {
        if consent == .pendingRemoval {
          try await vault.erase(account: key)
          guard ticket == generation else { return }
          consent = .off
        }
        state = .off
      } else if !result.enabled {
        state = pairing.rankingsManagedByPhone == true ? .unavailable : .needsDesktop
      } else {
        acknowledged = local.map { ($0, listeningRevision, clock()) }
        if state != .shared(result) { state = .shared(result) }
      }
    } catch {
      guard !Task.isCancelled, ticket == generation, player.desktop?.pairing == pairing else { return }
      if error as? TransferError == .revoked || error as? ClientError == .unauthorized {
        await player.desktop?.disconnect(revoked: true)
      } else if error as? TransferError == .permission || error as? ClientError == .forbidden {
        state = enabled ? .needsDesktop : .removing
      } else if enabled, let prior = state.results {
        useCached(prior)
      } else {
        state = enabled ? .unavailable : .removing
      }
    }
  }
}
