import SwiftUI

struct MusicWebView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let catalog: MusicWebCatalog
  let scope: UUID
  let library: String
  let insets: EdgeInsets
  let open: (MusicItem) -> Void
  @Binding var directory: Bool
  @State private var relatedTo: MusicItem?
  @State private var command: MusicWebCommand?
  @State private var retry = 0
  private struct NeighborhoodLoad: Equatable {
    let genre: MusicWebGenre?
    let timeline: Bool
    let batch: MusicWebCatalog.ProjectionBatch
  }
  private var current: Bool {
    browser.metadataIsCurrent(scope: scope, library: library)
      && (browser.webFavoritesOnly ? browser.favoriteMusicWeb : browser.musicWeb) === catalog
  }
  var body: some View {
    let revision = catalog.revision
    let timeline = browser.libraryPresentation == .timeline
    ZStack {
      MusicUI.canvas
      if timeline && !catalog.graph.isEmpty {
        MusicTimelineView(
          catalog: catalog, store: store, origin: store.playbackOrigin(library: library),
          insets: insets, open: openCurrent)
      } else if !catalog.graph.isEmpty && (catalog.genre == nil || catalog.neighborhood != nil) {
        MusicWebViewport(
          catalog: catalog, local: catalog.neighborhood,
          revision: catalog.genre == nil ? revision : catalog.neighborhoodRevision,
          selected: catalog.selected,
          store: store, origin: store.playbackOrigin(library: library), lens: browser.category,
          insets: insets, command: command, active: { current }, open: openCurrent,
          connections: { relatedTo = $0 },
          enter: { key in
            command = nil
            catalog.showGenre(key)
          }
        ).id(catalog.genre)
      } else if catalog.phase == .loading || catalog.phase == .idle || catalog.genre != nil {
        HStack(spacing: MusicUI.group) {
          Circle().fill(MusicUI.quiet).frame(width: 62, height: 62)
          Capsule().fill(MusicUI.border).frame(width: 30, height: 1)
          RoundedRectangle(cornerRadius: MusicUI.artworkRadius).fill(MusicUI.quiet)
            .frame(width: 48, height: 48)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Loading music web")
      } else if catalog.phase == .ready {
        MusicEmptyState(
          title: browser.webFavoritesOnly
            ? "No favorite albums or artists" : "No albums or artists",
          systemImage: "music.note",
          message: browser.webFavoritesOnly
            ? "Choose All music to explore the library."
            : "Albums and artists in this music library will appear here.")
      }
    }
    .overlay(alignment: .bottom) {
      VStack(alignment: .leading, spacing: 6) {
        if case .failed(let message) = catalog.phase {
          RetryNotice(message: message) { retry += 1 }
            .padding(8).background(MusicUI.panel, in: .rect(cornerRadius: MusicUI.artworkRadius))
        }
        if !timeline && !catalog.graph.isEmpty {
          HStack(spacing: 8) {
            if let genre = catalog.genre {
              Button {
                command = nil
                catalog.showGenre(nil)
              } label: {
                Label(
                  catalog.graph.genres[genre]?.title ?? "Genres", systemImage: "chevron.backward"
                ).lineLimit(1).font(.subheadline.weight(.medium))
                  .padding(.horizontal, 12).frame(minHeight: 44)
              }.buttonStyle(.plain).modifier(BrowseControlGlass()).accessibilityLabel(
                "Back to genres"
              ).accessibilityIdentifier(
                "music-web-genres")
            }
            Spacer(minLength: 0)
            zoomControls
          }
        }
      }.musicPagePadding().padding(.bottom, insets.bottom + 6)
    }
    .task(
      id: NeighborhoodLoad(genre: catalog.genre, timeline: timeline, batch: catalog.projectionBatch)
    ) {
      if !timeline { await catalog.prepareNeighborhood() }
    }
    .task(id: retry) {
      await browser.loadMusicWeb(
        scope: scope, favorites: browser.webFavoritesOnly, first: browser.category)
    }
    .sheet(isPresented: $directory) { directorySheet(nil) }
    .sheet(item: $relatedTo) { directorySheet($0) }
  }
  private var zoomControls: some View {
    HStack(spacing: 0) {
      tool("Zoom out", "minus", "out") { command = .init(movement: .zoom(1 / 1.5)) }
      tool("Zoom in", "plus", "in") { command = .init(movement: .zoom(1.5)) }
      tool("Fit library", "viewfinder", "fit") {
        catalog.selected = nil
        command = .init(movement: .fit)
      }
    }.modifier(BrowseControlGlass())
  }
  private func tool(_ label: String, _ symbol: String, _ id: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) { MusicUtilityLabel(title: label, symbol: symbol) }
      .buttonStyle(MusicButtonStyle(radius: 22)).accessibilityIdentifier("music-web-" + id)
  }
  private func openCurrent(_ item: MusicItem) {
    if current, let record = catalog.graph.items[item.id] { open(record) }
  }
  private func directorySheet(_ item: MusicItem?) -> some View {
    MusicWebDirectory(catalog: catalog, lens: browser.category, related: item) { id in
      guard current, catalog.graph.items[id] != nil else { return }
      let genres = catalog.graph.genres(for: id)
      guard let genre = genres.first else { return }
      if !genres.contains(where: { $0 == catalog.genre }) { catalog.showGenre(genre) }
      catalog.selected = id
      command = .init(movement: .focus(id))
      directory = false
      relatedTo = nil
    }
  }
}

private struct MusicWebDirectory: View {
  let catalog: MusicWebCatalog
  let lens: MusicCategory
  let related: MusicItem?
  let choose: (String) -> Void
  @State private var query = ""
  @State private var items: [MusicItem] = []
  @Environment(\.dismiss) private var dismiss
  private struct Search: Equatable {
    let term: String
    let batch: MusicWebCatalog.ProjectionBatch
  }
  var body: some View {
    NavigationStack {
      List(items) { item in
        Button {
          choose(item.id)
        } label: {
          VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
            if item.kind == "MusicAlbum" {
              Text(item.artist).font(.caption).foregroundStyle(.secondary)
            }
          }
        }.accessibilityHint("Show on map").accessibilityIdentifier("music-web-find-" + item.id)
      }
      .overlay {
        if items.isEmpty && catalog.phase == .ready {
          ContentUnavailableView.search(text: query)
        }
      }
      .searchable(text: $query, prompt: "Find by name")
      .navigationTitle(related == nil ? "Find on map" : "Connections")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
      .task(id: Search(term: query, batch: catalog.projectionBatch)) {
        let graph = catalog.graph
        let term = query
        let category = lens
        let source = related
        let work = Task.detached(priority: .userInitiated) { () throws -> [MusicItem] in
          let ids = source.map(graph.connected) ?? graph.order
          var rows: [MusicItem] = []
          for id in ids {
            try Task.checkCancellation()
            if let row = graph.items[id], source != nil || row.kind == category.itemType,
              term.isEmpty || row.title.localizedCaseInsensitiveContains(term)
            {
              rows.append(row)
            }
          }
          return rows.sorted { a, b in
            let order = a.title.localizedStandardCompare(b.title)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
          }
        }
        let rows = await withTaskCancellationHandler {
          try? await work.value
        } onCancel: {
          work.cancel()
        }
        if let rows, !Task.isCancelled { items = rows }
      }
    }
  }
}

#if DEBUG
  struct MusicWebPreview: View {
    let mode: MusicBrowser.LibraryPresentation
    var showYear = false
    @State private var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    @State private var directory = false
    var body: some View {
      Group {
        if let browser = store.browser, let library = browser.authorizedLibrary {
          MusicWebView(
            store: store, browser: browser, catalog: browser.musicWeb, scope: browser.scope,
            library: library, insets: EdgeInsets(), open: { _ in }, directory: $directory)
        }
      }.task {
        await store.enterFixture(
          service: FixtureCatalog(
            source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
        guard let browser = store.browser else { return }
        await browser.start()
        browser.libraryPresentation = mode
        browser.musicWeb.seed(
          (0..<(showYear ? 100 : 12)).map(CatalogFixtures.album)
            + (0..<4).map(CatalogFixtures.artist))
        if showYear {
          let year = MusicReleaseTimeline.Period.year(2016)
          browser.musicWeb.timelinePosition.period = year
          browser.musicWeb.timelineCollage = MusicTimelineCollage(
            period: year, albumID: "fixture-album-18")
        }
      }
    }
  }
#endif
