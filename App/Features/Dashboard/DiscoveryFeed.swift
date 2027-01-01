import SwiftUI

@MainActor @Observable final class DiscoveryFeed {
  enum Content {
    case loading, ready(MusicDiscovery), failed

    var loaded: Bool { if case .ready = self { true } else { false } }
  }

  let picks = DiscoveryPicks()
  private(set) var content = Content.loading
  private(set) var day = Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0
  private(set) var refresh = 0
  private(set) var loaded: Request?
  private var finished = -1
  fileprivate var sourceActive = false
  #if DEBUG
    var completedPull = 0
    var refreshStatus: String {
      loaded?.refresh == refresh && completedPull == refresh
        ? "Revision \(completedPull)"
        : "Refreshing \(refresh), loaded \(loaded?.refresh ?? 0), completed \(completedPull)"
    }
  #endif

  struct Request: Equatable {
    let owner: ObjectIdentifier
    let scope: UUID
    let library: String
    let peers: Set<String>
    let refresh: Int
    let until: Date
  }

  func reload() {
    if !content.loaded { content = .loading }
    refresh += 1
  }

  func refreshAndWait() async {
    reload()
    await waitForRefresh(refresh)
  }

  func waitForRefresh(_ requested: Int) async {
    let progress = Observations { !self.sourceActive || self.finished >= requested || self.refresh != requested }
    for await done in progress where done { break }
  }

  func load(_ request: Request, store: PlayerStore, browser: MusicBrowser) async {
    defer { finished = max(finished, request.refresh) }
    day = Calendar.current.ordinality(of: .day, in: .era, for: .now) ?? 0
    if loaded == request { return }
    if let loaded, loaded.scope != request.scope || loaded.library != request.library
      || !loaded.peers.isSubset(of: request.peers) {
      self.loaded = nil
      picks.chooseSeed(nil)
      picks.failedCovers.removeAll()
      content = .loading
    }
    do {
      let history = try? await store.listeningHistory(in: request.library)
      try Task.checkCancellation()
      let result = try await browser.discovery(
        scope: request.scope, history: history, shared: store.desktop?.rankingSync.state.results)
      guard !Task.isCancelled, refresh == request.refresh,
        browser.metadataIsCurrent(scope: request.scope, library: request.library) else { return }
      if let loaded, loaded.refresh != request.refresh {
        picks.refreshRelated(in: result.recommendations.moreLike)
      }
      loaded = request
      picks.failedCovers.removeAll()
      content = .ready(result)
    } catch {
      if !Task.isCancelled, !content.loaded { content = .failed }
    }
  }
}

struct DiscoverySource: ViewModifier {
  let feed: DiscoveryFeed
  let store: PlayerStore
  let browser: MusicBrowser
  @Environment(\.scenePhase) private var phase

  private var request: DiscoveryFeed.Request? {
    guard phase == .active, browser.mediaMode == .music, let library = browser.authorizedLibrary,
      browser.homeLayout.firstDiscovery != nil else { return nil }
    let peers = Set(store.desktop?.rankingSync.state.results?.devices.map(\.deviceId) ?? [])
    return DiscoveryFeed.Request(
      owner: ObjectIdentifier(feed), scope: browser.scope, library: library, peers: peers,
      refresh: feed.refresh, until: AlbumRecommendations.nextChange(after: .now))
  }

  func body(content: Content) -> some View {
    let key = request
    content
      .onAppear { feed.sourceActive = key != nil }
      .onChange(of: key?.owner) { feed.sourceActive = key != nil }
      .onDisappear { feed.sourceActive = false }
      .task(id: key) {
        guard let key else { return }
        await feed.load(key, store: store, browser: browser)
        let remaining = key.until.timeIntervalSinceNow
        if remaining > 0 {
          do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
        }
        if !Task.isCancelled { feed.reload() }
      }
  }
}
