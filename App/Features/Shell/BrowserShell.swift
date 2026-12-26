import SwiftUI

enum ShellSheet: Hashable, Identifiable {
  case settings(Connection)
  case homeEditor(UUID)

  var id: Self { self }
}

private struct ShellMenuIdentity: Hashable {
  let account: String?
  let scope: UUID?
  let tab: MediaTab
  let mode: MediaMode
}

struct BrowseStep: Hashable {
  fileprivate let route: BrowseRoute
  fileprivate let artwork: Namespace.ID?

  static func group(title: String, request: MediaQuery) -> Self {
    BrowseStep(route: .group(MediaGroup(title: title, request: request)), artwork: nil)
  }

  var group: MediaGroup? {
    if case .group(let group) = route { return group }
    return nil
  }
}

private enum BrowseRoute: Hashable {
  case downloads
  case group(MediaGroup)
  case discovery(scope: UUID, page: DiscoveryView.Page)
  case item(MusicItem)
  case scopedItem(CatalogResultRoute)
  case artistCatalog(CatalogResultRoute, MusicCategory)
  case playlist(MusicPlaylist, scope: UUID)
  case genre(HomeGenre, scope: UUID)

  var navigation: PageNavigation {
    switch self {
    case .item(let item): item.navigation
    case .scopedItem(let route): route.item.navigation
    case .artistCatalog, .playlist, .downloads: .scrolling
    case .discovery(_, let page): page == .listening ? .opaque : .scrolling
    case .genre, .group: .opaque
    }
  }
}

private extension MusicItem {
  var navigation: PageNavigation {
    kind == "MusicAlbum" || kind == "MusicArtist" ? .scrolling : .opaque
  }
}

private struct CatalogResultRoute: Hashable {
  let item: MusicItem
  let browser: MusicBrowser
  let scope: UUID
  let library: String
  @MainActor var isCurrent: Bool {
    browser.metadataIsCurrent && browser.scope == scope && browser.authorizedLibrary == library
  }
  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.scope == rhs.scope && lhs.item == rhs.item && lhs.browser === rhs.browser
  }
  func hash(into hasher: inout Hasher) {
    hasher.combine(scope)
    hasher.combine(item)
    hasher.combine(ObjectIdentifier(browser))
  }
}

struct BrowserShell: View {
  @Bindable var store: PlayerStore
  let browser: MusicBrowser
  @State private var tab = MediaTab.home
  private var mode: MediaMode { browser.mediaMode }
  @State private var hiddenPlayer: UUID?
  @State private var playerDock: HorizontalEdge?
  @State private var spaces: [MediaSection: MediaSpace] = [:]
  @State private var artwork: MediaArtwork?
  @State private var games = GameCollection()
  @State private var mediaRoutes: [MediaTab: LibraryMedia] = [:]
  @State private var hasPlayback = false
  @State private var dashboardPath: [BrowseStep] = []
  @State private var musicPath: [BrowseStep] = []
  @State private var searchPath: [BrowseStep] = []
  @State private var shellSheet: ShellSheet?
  @Environment(\.scenePhase) private var scenePhase
  @State private var pendingRoute: MusicItem?
  @State private var relatedError: String?
  @State private var searchModel: MusicBrowser?
  @State private var discovery = DiscoveryFeed()
  @State private var homePositions = HomeScrollPositions()
  @State private var searchPositions = SearchResultPositions()
  @FocusState private var headerSearchFocused: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(store: PlayerStore, browser: MusicBrowser, playerDock: HorizontalEdge? = nil) {
    self.store = store
    self.browser = browser
    _playerDock = State(initialValue: playerDock)
  }

  private var shellContent: some View {
    Group {
      if store.isOffline, let downloads = store.downloads {
        NavigationStack {
          DownloadsView(store: store, downloads: downloads)
            .toolbar {
              if hiddenPlayer != nil {
                ToolbarItem(placement: .topBarTrailing) {
                  Button("Show player", systemImage: "waveform") {
                    hiddenPlayer = nil
                    playerDock = nil
                  }
                }
              }
              MusicHeaderActions(
                store: store, browser: nil, context: menuIdentity,
                isCurrent: { store.isOffline && store.browser === browser }, shellSheet: $shellSheet)
            }
        }
        .modifier(PlaybackInset(player: player))
      } else {
        tabs
      }
    }
    .playlistActions(store: store)
    .musicTextMotion(allowed: shellSheet == nil)
    .background { PlaybackPresenceObserver(store: store, present: $hasPlayback, hidden: $hiddenPlayer) }
    .background {
      if let desktop = store.desktop, scenePhase == .active, !store.isOffline {
        DesktopMonitor(desktop: desktop, store: store).id(ObjectIdentifier(desktop))
      }
    }
    .task(id: mode) {
      guard !store.isOffline else { return }
      if case .collection(let section) = mode, spaces[section] == nil { prepareCollection(mode) }
      await browser.start()
    }
  }
  private var tabs: some View {
    GeometryReader { shell in
      let bounds = shell.frame(in: .global)
      let safe = shell.safeAreaInsets
      let browseBounds = CGRect(
        x: bounds.minX, y: bounds.minY - safe.top, width: bounds.width,
        height: bounds.height + safe.top + safe.bottom)
      TabView(selection: tabSelection) {
        Tab(value: MediaTab.home) {
          navigation(.home, path: $dashboardPath, canvas: browseBounds) {
            let owner = browser.scope
            DashboardView(
              store: store, browser: browser, canvas: browseBounds, positions: homePositions,
              feed: discovery,
              isCurrent: {
                mode == .music && tab == .home && (dashboardPath.isEmpty || sizeClass == .regular)
                  && browser.scope == owner
              },
              open: open, openPlaylist: { append(.playlist($0, scope: owner)) },
              openGenre: { append(.genre($0, scope: owner)) },
              openShelf: { section in
                guard tab == .home, browser.scope == owner, browser.authorizedLibrary != nil else { return }
                browser.showLibraryShelf(section)
                musicPath = []
                tab = .library
              },
              openDiscovery: { append(.discovery(scope: owner, page: $0)) },
              customize: { shellSheet = .homeEditor(owner) }
            )
            .id(owner)
          }
          .modifier(DiscoverySource(feed: discovery, store: store, browser: browser))
        } label: {
          Image(systemName: "house")
        }.accessibilityLabel("Home")
        Tab(value: MediaTab.search) {
          let account = store.active?.id
          let owner = browser.scope
          navigation(.search, path: $searchPath, canvas: browseBounds) {
            Group {
              if let searchModel {
                MusicSearchPage(
                  store: store, model: searchModel, open: openScopedItem,
                  focused: $headerSearchFocused, canvas: browseBounds, positions: searchPositions,
                  isCurrent: {
                    mode == .music && tab == .search && searchRootIsVisible
                      && store.active?.id == account && browser.scope == owner
                  })
              } else {
                CatalogLoadingRows()
              }
            }.task(id: owner) { _ = ensureSearch() }
          }
        } label: {
          Image(systemName: "magnifyingglass")
        }.accessibilityLabel("Search")
        Tab(value: MediaTab.library) {
          navigation(.library, path: $musicPath, canvas: browseBounds) {
            let owner = browser.scope
            MusicListView(
              store: store, browser: browser, open: open,
              libraryBounds: browseBounds,
              openCollection: { item, visibleScope in
                guard tab == .library, browser.scope == visibleScope else { return }
                switch item {
                case .playlist(let playlist): append(.playlist(playlist, scope: visibleScope))
                case .genre(let genre): append(.genre(genre, scope: visibleScope))
                }
              },
              search: { find($0, $1, source: browser, owner: owner) })
          }
        } label: {
          Image(systemName: "folder")
        }.accessibilityLabel("Library")
      }
      .tabViewStyle(.tabBarOnly)
      .modifier(PhotoViewer(artwork: artwork, focus: $headerSearchFocused))
    }
  }
  var body: some View {
    shellContent
    .onReceive(NotificationCenter.default.publisher(for: ProfilingRun.browseNotification)) { _ in
      guard ProfilingRun.isEnabled, store.isFixture else { return }
      Task { await profilingBrowse() }
    }
    .onChange(of: browser.scope) { _, _ in
      headerSearchFocused = false
      searchModel?.retire()
      searchModel = nil
      searchPositions = SearchResultPositions()
      discovery = DiscoveryFeed()
      homePositions = HomeScrollPositions()
      dashboardPath = []
      musicPath = []
      searchPath = []
      shellSheet = nil
      if let pendingRoute {
        musicPath = [BrowseStep(route: .item(pendingRoute), artwork: nil)]
        self.pendingRoute = nil
      }
    }
    .onChange(of: searchModel?.scope) { _, _ in searchPath = [] }
    .onChange(of: tab) { _, value in
      if value != .search { headerSearchFocused = false }
    }
    .sheet(item: $shellSheet) { sheet in
      switch sheet {
      case .homeEditor(let owner):
        if owner == browser.scope {
          SettingsDetailSheet { HomeLayoutEditor(browser: browser, scope: owner) }
        }
      case .settings(let account):
        if store.active?.id == account.id {
          AccountSettings(store: store, browser: browser, account: account) {
            guard store.active?.id == account.id, browser.authorizedLibrary != nil else { return }
            shellSheet = nil
            switchMedia(to: .music)
            tab = .home
            dashboardPath = [BrowseStep(route: .discovery(scope: browser.scope, page: .listening), artwork: nil)]
          }
          .environment(\.dynamicTypeSize, typeSize)
        }
      }
    }
    .sheet(isPresented: $store.showPlayer) {
      PlayerScreen(
        store: store, discovery: discovery,
        related: store.isOffline ? nil : { item, origin in related(item, origin: origin) }
      )
      .overlay(alignment: .bottom) { MusicConfirmation(store: store) }
      .playlistActions(store: store)
      .environment(\.musicTextInPlayer, true).environment(\.dynamicTypeSize, typeSize)
    }
    .alert(
      "Music couldn’t open",
      isPresented: Binding(get: { relatedError != nil }, set: { if !$0 { relatedError = nil } })
    ) {
      Button("OK") { relatedError = nil }
    } message: {
      Text(relatedError ?? "")
    }
  }
  private var searchRootIsVisible: Bool {
    mode == .music ? (sizeClass == .regular || searchPath.isEmpty) : mediaRoutes[.search] == nil
  }
  private var activePath: Binding<[BrowseStep]> {
    switch tab {
    case .home: $dashboardPath
    case .search: $searchPath
    case .library: $musicPath
    }
  }
  private var tabSelection: Binding<MediaTab> {
    Binding(
      get: { tab },
      set: { value in
        if value == tab {
          if value == .search, searchRootIsVisible, mode != .music || searchModel != nil {
            headerSearchFocused = true
          }
        } else {
          headerSearchFocused = false
          tab = value
        }
      })
  }
  private func profilingBrowse() async {
    guard ProfilingRun.isEnabled, store.isFixture else { return }
    func settle() async { try? await Task.sleep(for: .seconds(1)) }
    for _ in 0..<3 {
      guard !Task.isCancelled, store.isFixture else { return }
      tab = .library
      musicPath = []
      browser.selectCategory(.albums)
      await settle()
      if let item = browser.window.items.dropFirst(12).first { browser.setAnchor(item.id) }
      await settle()
      if let item = browser.window.items.last { browser.setAnchor(item.id) }
      await settle()
      if ProcessInfo.processInfo.arguments.contains("--profile-albums"),
        let album = browser.window.items.first
      {
        open(album)
        await settle()
        musicPath = []
        await settle()
      }
      browser.selectCategory(.artists)
      await settle()
      if let artist = browser.window.items.first { open(artist) }
      await settle()
      musicPath = []
      browser.selectCategory(.songs)
      await settle()
      if let item = browser.window.items.dropFirst(16).first { browser.setAnchor(item.id) }
      await settle()
      find("quiet", .albums)
      await settle()
      searchModel?.selectCategory(.songs)
      await settle()
      musicPath = []
      tab = .home
      await settle()
    }
  }
  private func navigation<Content: View>(
    _ page: MediaTab, path: Binding<[BrowseStep]>, canvas: CGRect, @ViewBuilder content: () -> Content
  ) -> some View {
    Group {
      if sizeClass == .regular, mode == .music {
        NavigationSplitView {
          content().toolbar { controls() }.modifier(PageNavigation.scrolling)
            .navigationSplitViewColumnWidth(
              min: 360, ideal: 460, max: 600)
        } detail: {
          NavigationStack(path: path) {
            VStack(spacing: AppSpacing.block) {
              Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(.secondary)
              Text("Find your next album").font(AppType.section)
              Text("Choose an album or artist to explore your music.").font(AppType.primary)
                .foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
              .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
              .navigationDestination(for: BrowseStep.self) { destination($0, canvas: canvas) }
              .modifier(PageNavigation.opaque)
          }
        }
      } else {
        NavigationStack(path: path) {
          Group {
            if case .collection(let section) = mode {
              collection(section, page: page)
                .id(section)
                .modifier(PlaybackInset(player: player))
            } else {
              content().navigationDestination(for: BrowseStep.self) { destination($0, canvas: canvas) }
            }
          }
          .toolbar { controls() }
          .modifier(PageNavigation.scrolling)
        }
      }
    }
    .overlay(alignment: .bottom) {
      if mode == .music, page == tab, !store.showPlayer {
        MusicConfirmation(store: store)
      }
    }
    .modifier(PlaybackInset(player: mode == .music ? player : nil))
  }

  @ViewBuilder private func collection(_ section: MediaSection, page: MediaTab) -> some View {
    if section == .games {
      GamesView(model: games, page: page, access: store.mediaStorage,
        sample: store.isFixture, focused: $headerSearchFocused)
    } else if let space = spaces[section], let artwork {
      MediaLibraryScreen(
        space: space, page: page, store: store, artwork: artwork,
        focused: $headerSearchFocused, showLibrary: {
          mediaRoutes[.library] = nil
          musicPath = []
          tab = .library
        }, route: $mediaRoutes[page], player: player)
    } else {
      if section != .games, store.mediaCatalog != nil {
        MediaPlaceholders(section: section, page: page, layout: .grid)
      } else {
        ContentUnavailableView("Library unavailable", systemImage: section.symbol)
      }
    }
  }

  private var player: MiniPlayer? {
    hasPlayback ? MiniPlayer(store: store, dock: $playerDock, hide: hidePlayer) : nil
  }

  private func hidePlayer() {
    guard let entry = store.outputEntry, !store.outputRequested else { return }
    hiddenPlayer = entry.id
  }
  private var representedBrowser: MusicBrowser? {
    mode == .music ? (tab == .search ? searchModel : browser) : nil
  }
  private var menuIdentity: ShellMenuIdentity {
    ShellMenuIdentity(account: store.active?.id, scope: representedBrowser?.scope, tab: tab, mode: mode)
  }
  @ToolbarContentBuilder private func controls() -> some ToolbarContent {
    let context = menuIdentity
    let source = representedBrowser
    let background: Visibility = .hidden
    ToolbarItem(placement: .topBarLeading) {
      MediaPicker(
        mode: mode, identity: context, isCurrent: { menuIdentity == context && representedBrowser === source },
        select: { section in
          guard menuIdentity == context else { return }
          switchMedia(to: section)
        },
        browser: source,
        playerIsHidden: { hiddenPlayer != nil && hiddenPlayer == store.outputEntry?.id },
        restorePlayer: {
          playerDock = nil
          hiddenPlayer = nil
        }
      )
      .background {
        if tab == .search, searchRootIsVisible, headerSearchFocused {
          SearchToolbarDismissal { headerSearchFocused = false }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
    }.sharedBackgroundVisibility(background)
    if let source, tab == .home, dashboardPath.isEmpty || sizeClass == .regular {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          if menuIdentity == context { shellSheet = .homeEditor(source.scope) }
        } label: {
          MusicUtilityLabel(title: "Customize Home", symbol: "slider.horizontal.3")
        }.accessibilityIdentifier("home-customize")
      }.sharedBackgroundVisibility(background)
    }
    if mode == .music, tab == .library, store.downloads != nil {
      ToolbarItem(placement: .topBarTrailing) {
        Button { if menuIdentity == context { append(.downloads) } } label: {
          MusicUtilityLabel(title: "Downloads", symbol: "arrow.down.circle")
        }.accessibilityIdentifier("music-downloads")
      }.sharedBackgroundVisibility(background)
    }
    if mode == .collection(.books), tab != .search, let downloads = store.bookDownloads {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink {
          BookDownloadsView(store: store, downloads: downloads, space: spaces[.books], artwork: artwork)
        } label: {
          MusicUtilityLabel(title: "Downloads", symbol: "arrow.down.circle")
        }.accessibilityIdentifier("book-downloads")
      }.sharedBackgroundVisibility(background)
    }
    if mode == .collection(.photos), tab != .search, let photos = spaces[.photos], photos.phase == .ready {
      ToolbarItem(placement: .topBarTrailing) {
        PhotoImportButton(space: photos)
      }.sharedBackgroundVisibility(background)
    }
    if mode == .collection(.games), case .ready = games.phase {
      ToolbarItem(placement: .topBarTrailing) {
        GameSourceActions(model: games, access: store.mediaStorage)
      }.sharedBackgroundVisibility(background)
    }
    MusicHeaderActions(
      store: store, browser: source, context: context,
      isCurrent: { menuIdentity == context && representedBrowser === source },
      shellSheet: $shellSheet, backgroundVisibility: background)
  }
  @ViewBuilder private func destination(_ step: BrowseStep, canvas: CGRect) -> some View {
    let route = step.route
    let selectedTab = tab
    let sourceScope = browser.scope
    Group {
      switch route {
      case .group: EmptyView()
      case .downloads:
        if let downloads = store.downloads {
          DownloadsView(store: store, downloads: downloads)
        }
      case .discovery(let owner, let page):
        if browser.scope == owner, browser.metadataIsCurrent {
          DiscoveryView(
            store: store, browser: browser, scope: owner,
            isCurrent: {
              tab == selectedTab && activePath.wrappedValue.last == step
                && browser.scope == owner && browser.metadataIsCurrent
            },
            open: open, find: { find($0, $1, source: browser, owner: owner) }, feed: discovery, page: page)
            .id(route)
        }
      case .genre(let genre, let owner):
        if browser.scope == owner, browser.metadataIsCurrent {
          GenreAlbumsView(store: store, browser: browser, scope: owner, genre: genre, open: open)
            .id(route)
        }
      case .playlist(let playlist, let owner):
        if browser.scope == owner, browser.metadataIsCurrent {
          PlaylistDetailView(
            store: store, browser: browser, scope: owner, playlist: playlist, canvas: canvas
          ) { copy in
            guard tab == selectedTab, activePath.wrappedValue.last == step,
              browser.scope == owner, browser.playlistIndex.permitsOpening(copy.id)
            else { return }
            append(.playlist(copy, scope: owner))
          }
          .id(route)
        }
      case .artistCatalog(let route, let category):
        if route.isCurrent {
          ArtistDetailView(
            store: store, parent: route.browser, artist: route.item,
            canvas: canvas, open: openScopedItem, page: .catalog(category),
            shellSheet: $shellSheet, isCurrent: { route.isCurrent },
            search: { value, category, child in
              find(value, category, source: child, owner: child.scope)
            }
          ).id(route)
        }
      case .item(let item):
        itemDestination(
          item, source: browser, canvas: canvas, artwork: step.artwork, openItem: { open($0) },
          isCurrent: {
            tab == selectedTab && browser.scope == sourceScope && browser.metadataIsCurrent
          })
      case .scopedItem(let route):
        if route.isCurrent {
          itemDestination(
            route.item, source: route.browser, canvas: canvas, artwork: step.artwork,
            openItem: { item in
              guard route.isCurrent else { return }
              openScopedItem(item, source: route.browser)
            }, isCurrent: { tab == selectedTab && route.isCurrent })
        }

      }
    }.modifier(route.navigation)
  }
  @ViewBuilder private func itemDestination(
    _ item: MusicItem, source: MusicBrowser, canvas: CGRect, artwork: Namespace.ID?,
    openItem: @escaping (MusicItem) -> Void,
    isCurrent: @escaping () -> Bool
  ) -> some View {
    if item.kind == "MusicArtist" {
      ArtistDetailView(
        store: store, parent: source, artist: item, canvas: canvas, open: openScopedItem,
        page: .profile { category, child in
          guard child.metadataIsCurrent, let library = child.authorizedLibrary else { return }
          append(
            .artistCatalog(
              CatalogResultRoute(
                item: item, browser: child, scope: child.scope,
                library: library), category))
        }, shellSheet: $shellSheet,
        isCurrent: isCurrent,
        search: { value, category, child in
          find(value, category, source: child, owner: child.scope)
        }
      ).id(item.id + source.scope.uuidString)
    } else if let detail = source.detail(item) {
      let owner = source.scope
      let album = CatalogAlbumView(
        store: store, content: detail, canvas: canvas, open: openItem,
        find: { find($0, $1, source: source, owner: owner) }
      ).id(item.id + source.scope.uuidString)
      if let artwork {
        album.navigationTransition(.zoom(sourceID: item.id, in: artwork))
      } else {
        album
      }
    }
  }
  private func openScopedItem(_ item: MusicItem, source: MusicBrowser, artwork: Namespace.ID? = nil) {
    guard source.metadataIsCurrent, let library = source.authorizedLibrary else { return }
    headerSearchFocused = false
    append(
      .scopedItem(
        CatalogResultRoute(item: item, browser: source, scope: source.scope, library: library)),
      artwork: artwork)
  }
  private func append(_ route: BrowseRoute, artwork: Namespace.ID? = nil) {
    var path = activePath.wrappedValue
    if let index = path.firstIndex(where: { $0.route == route }) {
      path = Array(path.prefix(index + 1))
    } else {
      if path.count >= 8 { path.removeFirst() }
      let source = sizeClass == .compact && !reduceMotion ? artwork : nil
      path.append(BrowseStep(route: route, artwork: source))
    }
    activePath.wrappedValue = path
  }
  private func open(_ item: MusicItem, artwork: Namespace.ID? = nil) {
    headerSearchFocused = false
    append(.item(item), artwork: artwork)
  }
  private func ensureSearch() -> MusicBrowser? {
    if let searchModel { return searchModel }
    let model = browser.searchBrowser()
    searchModel = model
    return model
  }
  private func switchMedia(to next: MediaMode) {
    guard next != mode else { return }
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      headerSearchFocused = false
      dashboardPath = []
      searchPath = []
      musicPath = []
      pendingRoute = nil
      mediaRoutes.removeAll()
      prepareCollection(next)
      browser.mediaMode = next
    }
  }

  private func prepareCollection(_ next: MediaMode) {
    if case .collection(let section) = next, section != .games, let service = store.mediaCatalog {
      if spaces[section] == nil {
        spaces[section] = MediaSpace(
          section: section, service: service, access: store.mediaStorage,
          bookDownloads: section == .books ? store.bookDownloads : nil)
      }
      if artwork == nil { artwork = MediaArtwork(service: service, access: store.mediaStorage) }
      spaces[section]?.onArtworkRevoked = { [weak artwork] in artwork?.retire($0, in: section) }
    }
  }

  private func openSearch() {
    guard mode != .music || ensureSearch() != nil else { return }
    mediaRoutes[.search] = nil
    if mode != .music { searchPath = [] }
    tab = .search
    headerSearchFocused = searchPath.isEmpty
  }
  private func find(_ value: String, _ category: MusicCategory) {
    find(value, category, source: browser, owner: browser.scope)
  }
  private func find(
    _ value: String, _ category: MusicCategory, source: MusicBrowser, owner: UUID
  ) {
    guard source.scope == owner, source.metadataIsCurrent,
      let model = ensureSearch(),
      model.seedSearch(value, category: category, from: source, scope: owner)
    else { return }
    searchPath = []
    openSearch()
  }
  private func related(_ item: MusicItem, origin: PlaybackOrigin) {
    guard store.playbackOrigin(library: origin.library) == origin else { return }
    switchMedia(to: .music)
    let owner = browser.scope
    browser.selectLibrary(origin.library)
    store.showPlayer = false
    tab = .library
    let target: MusicItem
    if item.kind == "Audio" {
      guard let id = item.albumID else {
        find(item.album, .albums)
        return
      }
      target = MusicItem(
        id: id, title: item.album, artist: item.artist, album: item.album,
        duration: 0, number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    } else if item.kind == "MusicArtist", item.id.isEmpty {
      find(item.artist, .artists)
      return
    } else {
      target = item
    }
    if browser.scope != owner { pendingRoute = target }
    open(target)
  }
}

private struct PlaybackPresenceObserver: View {
  let store: PlayerStore
  @Binding var present: Bool
  @Binding var hidden: UUID?
  var body: some View {
    Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
      .onChange(of: store.outputRequested, initial: true) { _, requested in
        if requested { hidden = nil }
      }
      .onChange(of: store.outputEntry != nil && hidden != store.outputEntry?.id, initial: true) { _, exists in
        if present != exists { present = exists }
      }
  }
}
