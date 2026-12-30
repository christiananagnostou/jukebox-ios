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

extension EnvironmentValues {
  @Entry var browseActions: BrowseActions? = nil
}

struct BrowseActions {
  let settings: PageSettings
  let trailing: Action?

  enum Action: View {
    case customize(() -> Void)
    case downloads(() -> Void)
    case books(PlayerStore, BookDownloads, MediaSpace?, MediaArtwork?)
    case photos(MediaSpace)

    var body: some View {
      switch self {
      case .customize(let show):
        Button(action: show) { PageActionLabel.customize }.accessibilityIdentifier("home-customize")
      case .downloads(let open):
        Button(action: open) { PageActionLabel.downloads }.accessibilityIdentifier("music-downloads")
      case .books(let store, let downloads, let space, let artwork):
        NavigationLink {
          BookDownloadsView(store: store, downloads: downloads, space: space, artwork: artwork)
        } label: {
          PageActionLabel.downloads
        }.accessibilityIdentifier("book-downloads")
      case .photos(let space):
        PhotoImportButton(space: space)
      }
    }
  }
}

struct BrowserShell: View {
  @Bindable var store: PlayerStore
  let browser: MusicBrowser
  @State private var tab = MediaTab.home
  @State private var barMenu = BarMenu()
  @State private var confirmation: ToastMessage.Pending?
  @Namespace private var playerAnchor
  @ScaledMetric(relativeTo: .body) private var playerTextHeight = AppBar.textHeight
  private var mode: MediaMode { browser.mediaMode }
  @State private var playerHidden = false
  @State private var playerDocked: Bool
  @State private var reading = false
  @State private var playerSource: Namespace.ID?
  @State private var spaces: [MediaSection: MediaSpace] = [:]
  @State private var artwork: MediaArtwork?
  @State private var mediaRoutes: [MediaTab: LibraryMedia] = [:]
  @State private var hasPlayback = false
  @State private var dashboardPath: [BrowseStep] = []
  @State private var musicPath: [BrowseStep] = []
  @State private var searchPath: [BrowseStep] = []
  @State private var shellSheet: ShellSheet?
  @Environment(\.scenePhase) private var scenePhase
  @State private var pendingRoute: (item: MusicItem, origin: PlaybackOrigin, scope: UUID)?
  @State private var searchModel: MusicBrowser?
  @State private var discovery = DiscoveryFeed()
  @State private var homePositions = HomeScrollPositions()
  @State private var homeReselection = 0
  @State private var searchPositions = SearchResultPositions()
  @FocusState private var headerSearchFocused: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(store: PlayerStore, browser: MusicBrowser, playerDocked: Bool = false) {
    self.store = store
    self.browser = browser
    _playerDocked = State(initialValue: playerDocked)
  }

  #if DEBUG
    init(store: PlayerStore, browser: MusicBrowser, previewCollectionsFrom page: MediaTab) {
      self.init(store: store, browser: browser, playerDocked: true)
      _tab = State(initialValue: page)
      let menu = BarMenu()
      menu.show(.media)
      _barMenu = State(initialValue: menu)
    }

    init(store: PlayerStore, browser: MusicBrowser, previewAlbum: MusicItem) {
      self.init(store: store, browser: browser)
      _dashboardPath = State(initialValue: [BrowseStep(route: .item(previewAlbum), artwork: nil)])
    }

    init(store: PlayerStore, browser: MusicBrowser, previewSearch: MusicBrowser) {
      self.init(store: store, browser: browser)
      _tab = State(initialValue: .search)
      _searchModel = State(initialValue: previewSearch)
    }
  #endif

  private var shellContent: some View {
    Group {
      if store.isOffline, let downloads = store.downloads {
        NavigationStack {
          DownloadsView(store: store, downloads: downloads)
            .toolbar {
              if playerHidden {
                ToolbarItem(placement: .topBarTrailing) {
                  Button("Show player", systemImage: "waveform") {
                    playerHidden = false
                    playerDocked = false
                  }
                }
              }
              PageSettings(
                store: store, browser: nil,
                isCurrent: { store.isOffline && store.browser === browser }, shellSheet: $shellSheet)
            }
        }
        .overlay(alignment: .top) { browseToast.padding(.top, AppBar.height) }
        .overlay { menuDismissal }
        .modifier(PlaybackInset(player: playerHidden ? nil : player?.standalone))
        .overlay(alignment: .bottomTrailing) {
          GeometryReader { view in
            if let player {
              player.actionMenu(size: view.size, clearance: menuClearance)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.horizontal, AppSpacing.edge)
            }
          }
        }
      } else {
        tabs
      }
    }
    .playlistActions(store: store)
    .modifier(ConfirmationLifetime(store: store, pending: $confirmation))
    .musicTextMotion(allowed: shellSheet == nil)
    .background { PlaybackPresenceObserver(store: store, present: $hasPlayback, hidden: $playerHidden) }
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

  private enum NoticeSlot { case home, album }

  private var noticeSlot: NoticeSlot? {
    guard !store.isOffline, !store.showPlayer, !reading,
      ToastMessage.current(in: store, pending: confirmation)?.fitsHeader(typeSize) == true
    else { return nil }
    if mode == .music, let step = activePath.wrappedValue.last {
      switch step.route {
      case .item(let item) where item.catalogCategory == .albums: return .album
      case .scopedItem(let source) where source.isCurrent && source.item.catalogCategory == .albums: return .album
      default: return nil
      }
    }
    return tab == .home && mediaRoutes[.home] == nil ? .home : nil
  }

  private var headerNotice: some ToolbarContent {
    ToolbarItem(placement: .principal) {
      ToastOverlay(store: store, pending: $confirmation, inHeader: true)
    }
    .sharedBackgroundVisibility(.hidden)
  }

  @ViewBuilder private var browseToast: some View {
    if !store.showPlayer && noticeSlot == nil { ToastOverlay(store: store, pending: $confirmation) }
  }

  @ViewBuilder private var menuDismissal: some View {
    if barMenu.active != nil {
      Color.clear.contentShape(.rect)
        .onTapGesture { barMenu.dismiss() }
        .onAppear { headerSearchFocused = false }
        .accessibilityHidden(true)
    }
  }

  private func rootIsCurrent(_ page: MediaTab, scope: UUID) -> Bool {
    mode == .music && tab == page && browser.scope == scope
      && (sizeClass == .regular || activePath.wrappedValue.isEmpty)
  }

  private var tabs: some View {
    GeometryReader { shell in
      let layout = SplitBarLayout(width: shell.size.width)
      let bounds = shell.frame(in: .global)
      let safe = shell.safeAreaInsets
      let browseBounds = CGRect(
        x: bounds.minX, y: bounds.minY - safe.top, width: bounds.width,
        height: bounds.height + safe.top + safe.bottom)
      TabView(selection: $tab) {
        Tab(value: MediaTab.home) {
          navigation(.home, path: $dashboardPath, canvas: browseBounds) {
            let owner = browser.scope
            DashboardView(
              store: store, browser: browser, canvas: browseBounds, positions: homePositions,
              feed: discovery,
              isCurrent: { rootIsCurrent(.home, scope: owner) },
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
          .environment(\.homeReselection, homeReselection)
          .modifier(DiscoverySource(feed: discovery, store: store, browser: browser))
        }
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
                MusicSearchPage.placeholder(browser) { _ = ensureSearch() }
              }
            }
          }
        }
        Tab(value: MediaTab.library) {
          navigation(.library, path: $musicPath, canvas: browseBounds) {
            let owner = browser.scope
            MusicListView(
              store: store, browser: browser, open: open,
              isCurrent: { rootIsCurrent(.library, scope: owner) }, libraryBounds: browseBounds,
              openCollection: { item, visibleScope in
                guard tab == .library, browser.scope == visibleScope else { return }
                switch item {
                case .playlist(let playlist): append(.playlist(playlist, scope: visibleScope))
                case .genre(let genre): append(.genre(genre, scope: visibleScope))
                }
              },
              search: { find($0, $1, source: browser, owner: owner) })
          }
        }
      }
      .tabViewStyle(.tabBarOnly)
      .overlayPreferenceValue(PageBarBottom.self) { bottom in
        GeometryReader { area in
          let edge = bottom.map { area[$0].y } ?? AppBar.height
          browseToast.padding(.top, max(0, edge)).frame(maxWidth: .infinity)
        }
      }
      .onPreferenceChange(ReadingInShell.self) { reading = $0 }
      .overlay { menuDismissal }
      .modifier(PlaybackInset(player: reading ? nil : SplitBar(
        layout: layout, mode: mode, tab: tab, player: player, selectTab: selectTab, playerHidden: playerHidden)))
      .overlay(alignment: .bottom) {
        if !reading {
          ZStack(alignment: .bottomTrailing) {
            if let player {
              player.actionMenu(size: shell.size, clearance: menuClearance)
                .frame(width: layout.available, alignment: .leading)
            }
            mediaPicker(size: shell.size, diameter: layout.diameter)
          }
          .frame(width: layout.available, alignment: .trailing)
          .padding(.bottom, AppBar.bottomInset)
        }
      }
      .modifier(PhotoViewer(artwork: artwork, focus: $headerSearchFocused, navigation: photoNavigation))
    }
  }

  private var photoNavigation: PhotoNavigation? {
    guard mode == .collection(.photos), let space = spaces[.photos], !store.isOffline else { return nil }
    let page = tab
    let path = activePath
    let origin = path.wrappedValue
    let owner = browser.scope
    return PhotoNavigation(space: space, page: page, path: Binding(get: { path.wrappedValue }, set: { steps in
      guard tab == page, mediaRoutes[page] == nil, path.wrappedValue == origin,
        mode == .collection(.photos), spaces[.photos] === space,
        store.browser === browser, browser.scope == owner, !store.isOffline else { return }
      path.wrappedValue = steps
    }))
  }

  var body: some View {
    shellContent
    .onReceive(NotificationCenter.default.publisher(for: ProfilingRun.browseNotification)) { _ in
      guard ProfilingRun.isEnabled, store.isFixture else { return }
      Task { await profilingBrowse() }
    }
    .onDisappear(perform: barMenu.cancelSelection)
    .onChange(of: browser.scope) { _, _ in
      barMenu.dismiss()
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
        self.pendingRoute = nil
        guard browser.metadataIsCurrent(scope: pendingRoute.scope, library: pendingRoute.origin.library),
          store.playbackOrigin(library: pendingRoute.origin.library) == pendingRoute.origin
        else { return }
        openRelated(pendingRoute.item)
      }
    }
    .onChange(of: searchModel?.scope) { _, _ in searchPath = [] }
    .onChange(of: scenePhase) { if scenePhase != .active { barMenu.dismiss() } }
    .onChange(of: hasPlayback) { if !hasPlayback { barMenu.dismiss() } }
    .onChange(of: reading) { if reading { barMenu.dismiss() } }
    .onChange(of: store.showPlayer) { if store.showPlayer && barMenu.active == .player { barMenu.dismiss() } }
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
    .sheet(isPresented: $store.showPlayer, onDismiss: { playerSource = nil }) {
      PlayerScreen(
        store: store, discovery: discovery,
        related: store.isOffline ? nil : { item, origin in related(item, origin: origin) },
        confirmation: $confirmation
      )
      .playlistActions(store: store)
      .environment(\.musicTextInPlayer, true).environment(\.dynamicTypeSize, typeSize)
      .modifier(NowPlayingTransition(source: playerSource))
    }
  }
  private var searchRootIsVisible: Bool {
    if mode == .music { return sizeClass == .regular || searchPath.isEmpty }
    return searchPath.isEmpty && mediaRoutes[.search] == nil
  }
  private var activePath: Binding<[BrowseStep]> {
    switch tab {
    case .home: $dashboardPath
    case .search: $searchPath
    case .library: $musicPath
    }
  }
  private func selectTab(_ value: MediaTab) {
    barMenu.dismiss()
    if value != tab {
      headerSearchFocused = false
      tab = value
    } else if value == .home, dashboardPath.isEmpty, mediaRoutes[.home] == nil {
      homeReselection &+= 1
    } else if value == .search, searchRootIsVisible, mode != .music || searchModel != nil {
      headerSearchFocused = true
    } else {
      activePath.wrappedValue = []
      mediaRoutes[value] = nil
    }
  }

  private var menuClearance: CGFloat {
    let expanded = hasPlayback && !playerHidden && !playerDocked
    let playerHeight = expanded ? 2 * AppBar.inset + max(AppSize.target, playerTextHeight) : AppBar.height
    if store.isOffline { return playerHeight + AppSpacing.inset + AppBar.spacing }
    return PlayerLift.travel + (expanded ? playerHeight + AppBar.spacing : 0)
  }

  private func mediaPicker(size: CGSize, diameter: CGFloat) -> some View {
    let context = menuIdentity
    let source = representedBrowser
    return MediaPicker(
      mode: mode, menu: barMenu,
      isCurrent: { menuIdentity == context && representedBrowser === source },
      select: { choice in
        guard barMenu.active == .media, context == menuIdentity else { return }
        barMenu.dismiss(reduced: reduceMotion) {
          guard barMenu.active == nil, context == menuIdentity, representedBrowser === source,
            scenePhase == .active,
            !store.showPlayer, !reading, shellSheet == nil else { return }
          switchMedia(to: choice)
        }
      },
      browser: source,
      playerIsHidden: { playerHidden },
      restorePlayer: {
        playerHidden = false
      },
      diameter: diameter, clearance: menuClearance, size: size
    )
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
    let actions = browseActions(for: page)
    return Group {
      if sizeClass == .regular, mode == .music {
        NavigationSplitView {
          content().environment(\.browseActions, actions).toolbar { controls(actions, on: page) }
            .modifier(PageNavigation.scrolling)
            .navigationSplitViewColumnWidth(
              min: 360, ideal: 460, max: 600)
        } detail: {
          NavigationStack(path: path) {
            VStack(spacing: AppSpacing.block) {
              Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(AppColor.supporting)
              Text("Find your next album").font(AppType.section)
              Text("Choose an album or artist to explore your music.").font(AppType.primary)
                .foregroundStyle(AppColor.supporting)
            }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
              .padding(AppSpacing.wide).frame(maxWidth: .infinity, maxHeight: .infinity)
              .themeCanvas()
              .navigationDestination(for: BrowseStep.self) { destination($0, on: page, canvas: canvas) }
              .modifier(PageNavigation.scrolling)
          }
        }
      } else {
        NavigationStack(path: path) {
          Group {
            if case .collection(let section) = mode {
              collection(section, page: page)
                .id(section)
            } else {
              content().navigationDestination(for: BrowseStep.self) { destination($0, on: page, canvas: canvas) }
            }
          }
          .environment(\.browseActions, actions)
          .toolbar { controls(actions, on: page) }
          .modifier(PageNavigation.scrolling)
        }
      }
    }
    .toolbarVisibility(.hidden, for: .tabBar)
  }

  @ViewBuilder private func collection(_ section: MediaSection, page: MediaTab) -> some View {
    if let space = spaces[section], let artwork {
      MediaLibraryScreen(
        space: space, page: page, store: store, artwork: artwork,
        focused: $headerSearchFocused, showLibrary: {
          mediaRoutes[.library] = nil
          musicPath = []
          tab = .library
        }, route: $mediaRoutes[page])
    } else if store.mediaCatalog != nil {
      MediaPlaceholders(section: section, page: page, layout: .grid).themeCanvas()
    } else {
      ContentUnavailableView("Library unavailable", systemImage: section.symbol).themeCanvas()
    }
  }

  private var player: MiniPlayer? {
    guard hasPlayback else { return nil }
    return MiniPlayer(store: store, compact: $playerDocked, hide: hidePlayer, present: { source in
      playerSource = source
      store.showPlayer = true
    }, menu: barMenu, shellSource: playerAnchor)
  }

  private func hidePlayer() {
    guard store.outputEntry != nil else { return }
    barMenu.dismiss()
    playerHidden = true
  }
  private var representedBrowser: MusicBrowser? {
    mode == .music ? (tab == .search ? searchModel : browser) : nil
  }
  private var menuIdentity: ShellMenuIdentity {
    ShellMenuIdentity(account: store.active?.id, scope: representedBrowser?.scope, tab: tab, mode: mode)
  }
  @ToolbarContentBuilder private func controls(_ actions: BrowseActions, on page: MediaTab) -> some ToolbarContent {
    actions.settings
    if page == .home && noticeSlot == .home { headerNotice }
    if let trailing = actions.trailing {
      PageIconItem(placement: .topBarTrailing) { trailing }
    }
  }

  private func browseActions(for page: MediaTab) -> BrowseActions {
    let context = menuIdentity
    let source = representedBrowser
    let settings = PageSettings(
      store: store, browser: source,
      isCurrent: { barMenu.active == nil && menuIdentity == context && representedBrowser === source },
      shellSheet: $shellSheet)
    let trailing: BrowseActions.Action?
    if let source, page == .home {
      trailing = .customize {
        guard menuIdentity == context, dashboardPath.isEmpty || sizeClass == .regular else { return }
        shellSheet = .homeEditor(source.scope)
      }
    } else if mode == .music, page != .home, store.downloads != nil {
      trailing = .downloads {
        guard menuIdentity == context else { return }
        headerSearchFocused = false
        append(.downloads)
      }
    } else if mode == .collection(.books), let downloads = store.bookDownloads {
      trailing = .books(store, downloads, spaces[.books], artwork)
    } else if mode == .collection(.photos), page != .search,
      let photos = spaces[.photos], photos.phase == .ready
    {
      trailing = .photos(photos)
    } else {
      trailing = nil
    }
    return BrowseActions(settings: settings, trailing: trailing)
  }

  @ViewBuilder private func destination(_ step: BrowseStep, on ownerTab: MediaTab, canvas: CGRect) -> some View {
    let route = step.route
    let isFrontmost = { mode == .music && tab == ownerTab && activePath.wrappedValue.last == step }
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
            isCurrent: { isFrontmost() && browser.scope == owner && browser.metadataIsCurrent },
            open: open, find: { find($0, $1, source: browser, owner: owner) }, feed: discovery, page: page, canvas: canvas)
            .id(route)
        }
      case .genre(let genre, let owner):
        if browser.scope == owner, browser.metadataIsCurrent {
          GenreAlbumsView(
            store: store, browser: browser, scope: owner, genre: genre, canvas: canvas,
            isCurrent: isFrontmost, open: open
          ).id(route)
        }
      case .playlist(let playlist, let owner):
        if browser.scope == owner, browser.metadataIsCurrent {
          PlaylistDetailView(
            store: store, browser: browser, scope: owner, playlist: playlist, canvas: canvas
          ) { copy in
            guard isFrontmost(), browser.scope == owner, browser.playlistIndex.permitsOpening(copy.id)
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
            shellSheet: $shellSheet, isCurrent: { isFrontmost() && route.isCurrent },
            search: { value, category, child in
              find(value, category, source: child, owner: child.scope)
            }
          ).id(route)
        }
      case .item(let item):
        itemDestination(
          item, source: browser, canvas: canvas, artwork: step.artwork, openItem: { open($0) },
          isCurrent: { isFrontmost() && browser.scope == sourceScope && browser.metadataIsCurrent })
      case .scopedItem(let route):
        if route.isCurrent {
          itemDestination(
            route.item, source: route.browser, canvas: canvas, artwork: step.artwork,
            openItem: { item in
              guard isFrontmost(), route.isCurrent else { return }
              openScopedItem(item, source: route.browser)
            }, isCurrent: { isFrontmost() && route.isCurrent })
        }

      }
    }
    .modifier(PageNavigation.scrolling)
    .toolbar {
      if noticeSlot == .album && isFrontmost() { headerNotice }
    }
  }
  @ViewBuilder private func itemDestination(
    _ item: MusicItem, source: MusicBrowser, canvas: CGRect, artwork: Namespace.ID?,
    openItem: @escaping (MusicItem) -> Void,
    isCurrent: @escaping () -> Bool
  ) -> some View {
    if item.catalogCategory == .artists {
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
        store: store, content: detail, canvas: canvas, isCurrent: isCurrent, open: openItem,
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
    if case .collection(let section) = next, let service = store.mediaCatalog {
      if spaces[section] == nil {
        spaces[section] = MediaSpace(
          section: section, service: service, access: store.mediaStorage,
          bookDownloads: section == .books ? store.bookDownloads : nil)
      }
      if artwork == nil { artwork = MediaArtwork(service: service, access: store.mediaStorage) }
      spaces[section]?.onArtworkRevoked = { [weak artwork] in artwork?.retire($0, in: section) }
    }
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
    mediaRoutes[.search] = nil
    tab = .search
    headerSearchFocused = true
  }
  private func related(_ item: MusicItem, origin: PlaybackOrigin) {
    guard store.playbackOrigin(library: origin.library) == origin else { return }
    barMenu.dismiss()
    switchMedia(to: .music)
    let owner = browser.scope
    browser.selectLibrary(origin.library)
    guard browser.authorizedLibrary == origin.library else { return }
    store.showPlayer = false
    tab = .library
    if browser.scope != owner {
      pendingRoute = (item, origin, browser.scope)
    } else {
      openRelated(item)
    }
  }
  private func openRelated(_ item: MusicItem) {
    let target: MusicItem
    if item.catalogCategory == .songs {
      guard let id = item.albumID else {
        find(item.album, .albums)
        return
      }
      target = MusicItem(
        id: id, title: item.album, artist: item.artist, album: item.album,
        duration: 0, number: 0, kind: MusicCategory.albums.itemType, imageID: nil, imageTag: nil)
    } else if item.catalogCategory == .artists, item.id.isEmpty {
      find(item.artist, .artists)
      return
    } else {
      target = item
    }
    open(target)
  }
}

private struct PlaybackPresenceObserver: View {
  let store: PlayerStore
  @Binding var present: Bool
  @Binding var hidden: Bool
  var body: some View {
    Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
      .onChange(of: store.outputEntry != nil, initial: true) { _, exists in
        present = exists
        if !exists { hidden = false }
      }
  }
}
