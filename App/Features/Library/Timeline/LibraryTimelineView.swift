import SwiftUI

struct LibraryTimelineView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let catalog: MusicTimelineCatalog
  let scope: UUID
  let library: String
  let insets: EdgeInsets
  let open: (MusicItem) -> Void
  @State private var retry = 0

  private var current: Bool {
    browser.metadataIsCurrent(scope: scope, library: library) && browser.activeTimeline === catalog
  }

  var body: some View {
    MusicTimelineView(
      catalog: catalog, store: store, favoritesOnly: browser.timelineFavoritesOnly,
      years: browser.options.years,
      origin: store.playbackOrigin(library: library),
      insets: insets
    ) { item in
      if current, let record = catalog.items[item.id] { open(record) }
    }
    .background(AppColor.canvas)
    .overlay(alignment: .bottom) {
      if case .failed(let message) = catalog.phase {
        RetryNotice(message: message) { retry += 1 }
          .padding(AppSpacing.compact).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.artwork))
          .pagePadding().padding(.bottom, insets.bottom + 6)
      }
    }
    .task(id: retry) {
      if current { await browser.loadTimeline(scope: scope) }
    }
  }
}

#if DEBUG
  struct LibraryTimelinePreview: View {
    var showYear = false
    @State private var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    var body: some View {
      Group {
        if let browser = store.browser, let library = browser.authorizedLibrary {
          LibraryTimelineView(
            store: store, browser: browser, catalog: browser.timelineCatalog, scope: browser.scope,
            library: library, insets: EdgeInsets(), open: { _ in })
        }
      }.task {
        await store.enterFixture(
          service: FixtureCatalog(
            source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
        guard let browser = store.browser else { return }
        await browser.start()
        browser.libraryPresentation = .timeline
        browser.timelineCatalog.seed(
          (0..<(showYear ? 100 : 12)).map(CatalogFixtures.album)
            + (0..<4).map(CatalogFixtures.artist))
        if showYear {
          let year = MusicReleaseTimeline.Period.year(2016)
          browser.timelineCatalog.timelinePosition.period = year
          browser.timelineCatalog.timelineCollage = MusicTimelineCollage(
            period: year, albumID: "fixture-album-18")
        }
      }
    }
  }
#endif
