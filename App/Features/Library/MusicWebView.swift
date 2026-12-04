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
  @Environment(\.dynamicTypeSize) private var typeSize
  private var current: Bool {
    browser.metadataIsCurrent(scope: scope, library: library)
      && (browser.webFavoritesOnly ? browser.favoriteMusicWeb : browser.musicWeb) === catalog
  }
  var body: some View {
    let revision = catalog.revision
    let selected = catalog.selected.flatMap { catalog.graph.items[$0] }
    ZStack {
      MusicUI.canvas
      if !catalog.graph.isEmpty {
        MusicWebViewport(
          catalog: catalog, revision: revision, selected: catalog.selected,
          store: store, origin: store.playbackOrigin(library: library), lens: browser.category,
          insets: insets, anchor: browser.window.anchor ?? browser.window.items.first?.id,
          command: command, active: { current })
      } else if catalog.phase == .loading || catalog.phase == .idle {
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
        if !catalog.graph.isEmpty {
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
              if let selected { selection(selected) }
              Spacer(minLength: 0)
              zoomControls
            }
            VStack(alignment: .trailing, spacing: 4) {
              if let selected { selection(selected) }
              zoomControls
            }.frame(maxWidth: .infinity, alignment: .trailing)
          }
        }
      }.musicPagePadding().padding(.bottom, insets.bottom + 6)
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
  private func selection(_ item: MusicItem) -> some View {
    let artist = item.kind == "MusicArtist"
    let ids = catalog.graph.connected(to: item)
    let text =
      artist
      ? (ids.count == 1 ? "1 album" : "\(ids.count) albums")
      : (item.artistCredits ?? []).filter { ids.contains($0.id) }.map(\.name).joined(
        separator: " & ")
    return HStack(spacing: 0) {
      Button {
        if current, let accepted = catalog.graph.items[item.id] { open(accepted) }
      } label: {
        HStack(spacing: 4) {
          VStack(alignment: .leading, spacing: 1) {
            Text(item.title).font(.subheadline.weight(.semibold))
            if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.secondary) }
          }.lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
          Image(systemName: "chevron.right").font(.caption2).accessibilityHidden(true)
        }.padding(.leading, 12).padding(.trailing, 4).frame(minHeight: 44)
      }.buttonStyle(.plain).accessibilityLabel(
        "Open " + (artist ? "artist " : "album ") + item.title
      )
      .accessibilityIdentifier("music-web-open")
      if ids.contains(where: { catalog.graph.items[$0] != nil }) {
        tool("Browse connections", "link", "connections") { relatedTo = item }
      }
    }.modifier(BrowseControlGlass())
  }
  private func directorySheet(_ item: MusicItem?) -> some View {
    MusicWebDirectory(catalog: catalog, lens: browser.category, related: item) { id in
      guard current, catalog.graph.items[id] != nil else { return }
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
    let revision: Int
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
      .task(id: Search(term: query, revision: catalog.revision)) {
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
        browser.musicWeb.seed([
          CatalogFixtures.album(2), CatalogFixtures.artist(2), CatalogFixtures.artist(3),
        ])
        browser.musicWeb.selected = CatalogFixtures.album(2).id
        if let point = browser.musicWeb.graph.point(for: CatalogFixtures.album(2).id) {
          browser.musicWeb.camera = MusicWebCamera(center: point, zoom: 1)
        }
      }
    }
  }
#endif
