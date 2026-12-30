import SwiftUI

#if DEBUG
  #Preview("Music Home — empty library") {
    EmptyMusicHome()
  }
  #Preview("Music Home — only Rediscover, no listening history") {
    EmptyMusicHome(visible: [.rediscover])
  }
  #Preview("Music Home — all sections hidden") {
    EmptyMusicHome(visible: [])
  }

  private struct EmptyMusicHome: View {
    let visible: Set<HomeSection>
    @State private var store = PlayerStore.preview()

    init(visible: Set<HomeSection> = Set(HomeSection.allCases)) {
      self.visible = visible
    }

    private struct EmptyLibrary: HTTPTransport {
      func send(_ request: URLRequest) -> HTTPReply {
        let body = request.url?.lastPathComponent == "UserViews"
          ? #"{"Items":[{"Id":"music","Name":"Music","Type":"CollectionFolder","CollectionType":"music"}]}"#
          : #"{"Items":[],"TotalRecordCount":0,"StartIndex":0}"#
        return HTTPReply(data: Data(body.utf8), status: 200)
      }
    }

    var body: some View {
      Group {
        if let browser = store.browser {
          BrowserShell(store: store, browser: browser)
        } else {
          ThemeBackdrop()
        }
      }.task {
        guard store.browser == nil else { return }
        let connection = Connection(
          server: try! ServerAddress("https://fixture.invalid"), userID: "invented-listener",
          username: "Demo listener")
        await store.enterFixture(service: try! JellyfinClient(
          connection: connection, token: "preview", deviceID: "preview", transport: EmptyLibrary()))
        guard let browser = store.browser else { return }
        var layout = HomeLayout()
        for section in layout.order { layout.setVisible(visible.contains(section), section: section) }
        browser.setHomeLayout(layout, scope: browser.scope)
      }
    }
  }

  #Preview("Music Home — title targets, subtitle spacing and album order") {
    DiscoveryPreview(home: true)
      .preferredColorScheme(.dark)
  }

  #Preview("Home — Gruvbox with a paused album") {
    QueuePreview(.home)
      .environment(\.appTheme, ThemeChoice(preset: .gruvbox))
      .preferredColorScheme(.dark)
  }
  #Preview("Home — pull beyond paged Favorites and short playlists") {
    @Previewable @State var store = PlayerStore.preview()
    @Previewable @State var fixture = FixtureCatalog.preview(singleLibrary: true)
    AppRoot(store: store, fixture: fixture).task {
      for index in 0..<16 {
        await fixture.favorites.set(CatalogFixtures.album(index).id, true)
      }
      await store.enterFixture(service: fixture)
    }
  }
#endif

struct DashboardView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let canvas: CGRect
  let positions: HomeScrollPositions
  let feed: DiscoveryFeed
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  let openPlaylist: (MusicPlaylist) -> Void
  let openGenre: (HomeGenre) -> Void
  let openShelf: (HomeSection) -> Void
  let openDiscovery: (DiscoveryView.Page) -> Void
  @Environment(\.playlistPicker) private var playlistPicker
  @State private var confirmDiscard = false
  #if DEBUG
    @State private var completedPull = 0
  #endif
  @Namespace private var recentArtwork
  @Namespace private var favoriteArtwork
  @Namespace private var discoveryArtwork

  var body: some View {
    AlbumScrollReader { _ in dashboard }
  }

  private var dashboard: some View {
    let owner = browser.scope
    let current = { isCurrent() && browser.scope == owner && browser.metadataIsCurrent }
    let sections = browser.homeLayout.visible
    let recentLibrary = sections.contains(.recent) ? browser.authorizedLibrary : nil
    let playlistLibrary = sections.contains(.playlists) ? browser.authorizedLibrary : nil
    return BrowseScrollViewport(canvas: canvas) { insets, _ in
      ScrollView {
        HomeShelfStack {
          if browser.libraryError != nil || (browser.authorizedLibrary == nil && !browser.awaitingMusicLibrary) {
            LibraryStatus(browser: browser).pagePadding()
          }
          if store.queueRestoreFailed && store.current == nil {
            VStack {
              Button("Retry loading saved queue") { store.retryQueueRestoration() }
                .frame(minHeight: AppSize.target)
              if store.canDiscardUnreadableQueue {
                Button("Discard saved queue", role: .destructive) { confirmDiscard = true }
                  .confirmationDialog(
                    "Discard the unreadable queue on this device?", isPresented: $confirmDiscard,
                    titleVisibility: .visible
                  ) {
                    Button("Discard queue", role: .destructive) {
                      Task { await store.discardUnreadableQueue() }
                    }
                  }
              }
            }.pagePadding()
          }
          if browser.authorizedLibrary != nil || browser.awaitingMusicLibrary {
            let parts = discoverySections(current: current)
            let home = HomePresentation(browser.homeLayout) { presentation($0, parts: parts) }
            if let empty = home.emptyReason, browser.authorizedLibrary != nil {
              MusicEmptyState(
                title: empty == .hidden ? "Your Home is empty" : "No music on these shelves yet",
                systemImage: "rectangle.stack",
                message: empty == .hidden
                  ? "Use Customize Home in the toolbar to show sections."
                  : "Browse your library or pull down to refresh."
              ).padding(.top, AppSize.sheetTarget)
            }
            ForEach(home.rows) { row in
              if row.id == .listening {
                HomeListening(store: store, ready: browser.authorizedLibrary != nil) {
                  if current() { openDiscovery(.listening) }
                }
              } else if let anchor = row.id.discoveryAnchor {
                if row.state != .empty { recommendations(anchor, parts: parts) }
              } else {
                shelf(row.id, state: row.state, current: current)
              }
            }
          }
        }
      }
      .pageMargins(insets)
      .modifier(HomeScroll(positions: positions, isCurrent: current))
      .accessibilityIdentifier("home-scroll")
      .task(id: recentLibrary) {
        guard recentLibrary != nil, current(), browser.recentPhase != .ready else { return }
        await store.loadRecentAlbums()
      }
      .task(id: playlistLibrary) {
        guard playlistLibrary != nil, current() else { return }
        await browser.loadPlaylistIndex(scope: owner)
      }
      .refreshable {
        guard current() else { return }
        positions.permitsColdReveal = false
        browser.loadDashboard(force: true)
        feed.reload()
        #if DEBUG
          let revision = feed.refresh
        #endif
        if sections.contains(.recent) { await store.loadRecentAlbums() }
        if sections.contains(.playlists), current() {
          await browser.loadPlaylistIndex(scope: owner, refresh: true)
        }
        #if DEBUG
          if store.isFixture, current(), !Task.isCancelled { completedPull = revision }
        #endif
      }
    }
    .themeCanvas()
    .onDisappear { positions.permitsColdReveal = false }
    .onChange(of: sections) { positions.permitsColdReveal = false }
    .navigationTitle("").pageHeader()
  }

  private func discoverySections(current: @escaping () -> Bool) -> DiscoverySections? {
    guard case .ready(let music) = feed.content, browser.homeLayout.firstDiscovery != nil else { return nil }
    return DiscoverySections(
      store: store, browser: browser, picks: feed.picks,
      recommendations: music.recommendations, isCurrent: current, open: open,
      show: { anchor in
        if current() { openDiscovery(.music(anchor)) }
      })
  }

  @ViewBuilder private func recommendations(_ anchor: DiscoveryAnchor, parts: DiscoverySections?) -> some View {
    if let parts {
      switch anchor {
      case .top: parts.hero
      case .gems: parts.gems
      case .rediscover: parts.rediscover
      case .standalone: parts.standalone
      }
    } else if case .loading = feed.content {
      DiscoveryLoading(home: anchor)
    } else if anchor == browser.homeLayout.firstDiscovery {
      RetryNotice(message: "Recommendations couldn’t load.") { feed.reload() }.pagePadding()
    }
  }

  private var origin: PlaybackOrigin? { store.playbackOrigin(library: browser.authorizedLibrary) }

  private func shelf(
    _ section: HomeSection, state: HomeShelfContent, current: @escaping () -> Bool
  ) -> some View {
    let owner = browser.scope
    let library = browser.authorizedLibrary
    return VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(
        section: section, loading: state == .loading, enabled: library != nil,
        refreshError: state.refreshError,
        refresh: { if current() { refresh(section, scope: owner) } }
      ) {
        guard current() else { return }
        positions.permitsColdReveal = false
        openShelf(section)
      }
      HomeShelfArrival(waiting: state == .loading, populated: state.populated, positions: positions)
      {
        HomeShelfSkeleton(section: section, recentCount: browser.recentPlaceholderCount)
      } contents: {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          switch section {
          case .listening, .forYou, .gems, .rediscover, .standalone: EmptyView()
          case .recent: recentlyPlayed(current: current)
          case .playlists: playlists(current: current)
          case .genres: genres(current: current)
          case .favorites: media(.favorites, current: current)
          case .discover: media(.discover, current: current)
          case .artists: media(.artists, current: current)
          }
        }
      }
    }
    .onScrollVisibilityChange(threshold: 0.01) { visible in
      if visible, current() {
        if section == .genres && browser.homeGenres.error == nil {
          browser.loadGenres()
        } else if let shelf = section.catalogShelf, browser.shelves[shelf]?.error == nil {
          browser.loadShelf(shelf)
        }
      }
    }
  }

  private func presentation(_ section: HomeSection, parts: DiscoverySections?) -> HomeShelfContent {
    guard browser.authorizedLibrary != nil else { return .loading }
    switch section {
    case .listening: return .ready(nil)
    case .forYou, .gems, .rediscover, .standalone:
      switch feed.content {
      case .loading: return .loading
      case .failed: return .failed
      case .ready(let music):
        guard let parts, let anchor = section.discoveryAnchor else { return .empty }
        let available = anchor.hasContent(
          in: parts.recommendations, hasMixOrFeature: !music.daily.isEmpty || !parts.topics.isEmpty)
        return available ? .ready(nil) : .empty
      }
    case .recent:
      return HomeShelfContent(recent: browser.recentPhase, hasAlbums: !browser.recentAlbums.isEmpty)
    case .playlists: return HomeShelfContent(browser.playlistIndex)
    case .genres: return HomeShelfContent(browser.homeGenres)
    case .artists: return HomeShelfContent(browser.shelves[.artists] ?? HomeShelfState())
    case .favorites: return HomeShelfContent(browser.shelves[.favorites] ?? HomeShelfState())
    case .discover: return HomeShelfContent(browser.shelves[.discover] ?? HomeShelfState())
    }
  }

  private func refresh(_ section: HomeSection, scope owner: UUID) {
    positions.permitsColdReveal = false
    Task {
      guard isCurrent(), browser.scope == owner else { return }
      if section == .recent { await store.loadRecentAlbums() }
      else { _ = await browser.refreshHomeShelf(section, scope: owner) }
    }
  }

  @ViewBuilder private func recentlyPlayed(current: @escaping () -> Bool) -> some View {
    if case .failed = browser.recentPhase {
      RetryNotice(message: "Recently played couldn’t refresh. Try again.") {
        if current() { refresh(.recent, scope: browser.scope) }
      }.pagePadding()
    }
    if !browser.recentAlbums.isEmpty {
      HomeRecentGrid {
        ForEach(browser.recentAlbums) { album in
          Button {
            if current() { open(album, recentArtwork) }
          } label: {
            RecentAlbumTileLabel(title: album.title) {
              CatalogCover(store: store, item: album, origin: origin, cornerRadius: 0)
                .matchedTransitionSource(id: album.id, in: recentArtwork)
            }
          }
          .albumMenu(album, store: store, browser: browser, origin: origin, action: .init(isCurrent: current))
          .accessibilityLabel("Open recent album " + album.title)
        }
      }.accessibilityIdentifier("recently-played")
    } else if browser.recentPhase == .ready {
      EmptyRecentAlbums()
        #if DEBUG
          .accessibilityValue(
            feed.loaded?.refresh == feed.refresh && completedPull == feed.refresh
              ? "Revision \(completedPull)"
              : "Refreshing \(feed.refresh), loaded \(feed.loaded?.refresh ?? 0), completed \(completedPull)",
            isEnabled: store.isFixture && feed.loaded != nil)
        #endif
    }
  }

  private func media(_ shelf: CatalogShelf, current: @escaping () -> Bool) -> some View {
    let state = browser.shelves[shelf] ?? HomeShelfState()
    let picker = playlistPicker
    let items = shelf == .favorites ? FavoriteShelf.featured(state.items, day: feed.day) : state.items
    let empty = switch shelf {
    case .favorites: "Songs and albums you favorite in Jellyfin appear here."
    case .artists: "Artists from this library appear here."
    case .discover: "Albums from this library appear here."
    }
    return rail(
      section: shelf.section, items: items, error: state.error, empty: empty, current: current
    ) { item in
      if item.kind == "MusicAlbum" {
        AlbumCard(
          store: store, album: item, browser: browser,
          artwork: shelf == .favorites ? favoriteArtwork : discoveryArtwork,
          open: open, isCurrent: current)
      } else if item.kind == "MusicArtist" {
        HomeTile(
          title: item.title, subtitle: nil, actionLabel: "Open " + item.title,
          action: { if current() { open(item, nil) } }
        ) {
          CatalogCover(store: store, item: item, origin: origin).clipShape(.circle)
        }
      } else {
        let selection = store.playbackSelection([item], library: browser.authorizedLibrary)
        let song = CatalogSong(
          store: store, track: item, selection: selection, action: .init(isCurrent: current),
          open: { open($0, nil) }, find: nil)
        Button { song.play() } label: {
          HomeTileLabel(title: item.title, subtitle: item.artist) {
            song.cover.overlay(alignment: .bottomTrailing) {
              ArtworkPlayGlyph(onArtwork: true).allowsHitTesting(false)
            }
          }
        }
        .musicMenu { CatalogSongActions(song: song, playlistPicker: picker).commands }
        .accessibilityLabel("Play " + item.title)
        .accessibilityValue(item.artist)
        .accessibilityIdentifier("home-song-" + item.id)
      }
    }
  }

  private func playlists(current: @escaping () -> Bool) -> some View {
    let index = browser.playlistIndex
    return rail(
      section: .playlists, items: Array((index.items ?? []).prefix(12)), error: index.error,
      empty: "Your Jellyfin music playlists appear here.", current: current
    ) { playlist in
      HomeTile(
        title: playlist.title, subtitle: playlist.countLabel ?? "",
        actionLabel: "Open playlist " + playlist.title,
        action: { if current() { openPlaylist(playlist) } }
      ) {
        HomeCollectionArt(
          store: store, origin: origin, covers: playlist.sleeveArtwork,
          fallbackTitle: playlist.title)
      }
    }
  }

  private func genres(current: @escaping () -> Bool) -> some View {
    let state = browser.homeGenres
    return rail(
      section: .genres, items: state.items, error: state.error,
      empty: "Albums with a genre appear here.", current: current
    ) { genre in
      HomeTile(
        title: genre.name.genreTitle, subtitle: nil, actionLabel: "Open genre " + genre.name.genreTitle,
        action: { if current() { openGenre(genre) } }
      ) {
        HomeCollectionArt(
          store: store, origin: origin, covers: genre.covers, fallbackTitle: genre.name.genreTitle)
      }
    }
  }

  @ViewBuilder private func rail<Item: Identifiable, Card: View>(
    section: HomeSection, items: [Item], error: String?, empty: String,
    current: @escaping () -> Bool, @ViewBuilder card: @escaping (Item) -> Card
  ) -> some View where Item.ID == String {
    let owner = browser.scope
    if let error, items.isEmpty {
      RetryNotice(message: error) { if current() { refresh(section, scope: owner) } }.pagePadding()
    }
    if !items.isEmpty {
      let canPage = section == .favorites && error == nil && browser.shelves[.favorites]?.loading == false
      let nextOffset = canPage ? browser.nextFavoriteOffset : nil
      CardShelf {
        ForEach(items) { item in
          let next = item.id == items.last?.id ? nextOffset : nil
          card(item).frame(width: AppSize.musicShelfItem, alignment: .leading)
            .onChange(of: next, initial: true) {
              if next != nil, current(), let tail = browser.shelves[.favorites]?.items.last {
                browser.moreFavorites(after: tail.id)
              }
            }
        }
      }
      .frame(maxWidth: .infinity)
      .scrollBounceBehavior(.always, axes: .horizontal)
      .modifier(HomeShelfScroll(
        positions: positions, section: section, isCurrent: current,
        favoriteAddition: section == .favorites ? browser.favoriteAddition : nil,
        refresh: {
          guard current() else { return false }
          return await browser.refreshHomeShelf(section, scope: owner)
        }))
      .accessibilityIdentifier("home-rail-" + section.rawValue)
    } else if error == nil {
      HomeShelfNote(text: empty)
    }
  }
}
