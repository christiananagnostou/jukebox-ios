import SwiftUI

#if DEBUG
  #Preview("Music Home — title targets, subtitle spacing and album order") {
    DiscoveryPreview(home: true)
      .preferredColorScheme(.dark)
  }

  #Preview("Home — Gruvbox with a paused album") {
    QueuePreview(.home)
      .environment(\.appTheme, ThemeChoice(preset: .gruvbox))
      .preferredColorScheme(.dark)
  }
  #Preview("Home — scroll to the end and refresh from a shelf heading") {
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
  @Environment(\.browseHeader) private var header
  @State private var confirmDiscard = false
  #if DEBUG
    @State private var shelfRevisions: [HomeSection: Int] = [:]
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
    let visible = browser.homeLayout.visible
    let parts = discoverySections(current: current)
    let sections = browser.dashboardSections(recommendations: parts?.recommendations)
    return HomeViewport(
      canvas: canvas, positions: positions, isCurrent: current, refresh: { await refreshDashboard(scope: owner) }
    ) {
      HomeShelfStack {
        if browser.libraryError != nil {
          LibraryStatus(browser: browser).pagePadding()
        } else if !browser.loadingLibraries, !browser.awaitingMusicLibrary, browser.libraries.isEmpty {
          HomeGuide(.unavailable, mode: .music, action: header?.chooseCollection)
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
        if visible.isEmpty, browser.authorizedLibrary != nil {
          HomeGuide(.hidden, mode: .music)
        } else if let library = browser.authorizedLibrary, feed.loaded?.scope == owner, feed.loaded?.library == library,
          case .ready(let music) = feed.content, browser.hasEmptyMusicHome(music) {
          HomeGuide(.empty, mode: .music) {
            Task { await refreshDashboard(scope: owner) }
          }
        } else if browser.authorizedLibrary != nil || browser.awaitingMusicLibrary {
          ForEach(sections) { section in
            if let anchor = section.discoveryAnchor {
              recommendations(anchor, parts: parts)
            } else if section == .listening {
              HomeListening(store: store, ready: browser.authorizedLibrary != nil) {
                if current() { openDiscovery(.listening) }
              }
            } else {
              shelf(section, current: current)
            }
          }
          if sections.isEmpty && browser.authorizedLibrary != nil {
            HomeGuide(.sparse, mode: .music) { openShelf(.discover) }
          }
        }
      }
    }
    .task(id: visible.contains(.recent) ? browser.authorizedLibrary : nil) {
      guard visible.contains(.recent), browser.authorizedLibrary != nil, current(),
        browser.recentPhase != .ready else { return }
      await store.loadRecentAlbums()
    }
    .task(id: visible.contains(.playlists) ? browser.authorizedLibrary : nil) {
      guard visible.contains(.playlists), browser.authorizedLibrary != nil, current() else { return }
      await browser.loadPlaylistIndex(scope: owner)
    }
    #if DEBUG
      .accessibilityValue(feed.refreshStatus, isEnabled: store.isFixture && feed.loaded != nil)
    #endif
    .themeCanvas()
    .onDisappear { positions.permitsColdReveal = false }
    .onChange(of: sections) { positions.permitsColdReveal = false }
    .navigationTitle("").pageHeader()
  }

  private func refreshDashboard(scope owner: UUID) async {
    var current: Bool { isCurrent() && browser.scope == owner && browser.metadataIsCurrent }
    guard current else { return }
    if browser.authorizedLibrary == nil || browser.libraryError != nil {
      await browser.loadLibraries()
      return
    }
    let visible = browser.homeLayout.visible
    positions.permitsColdReveal = false
    await browser.refreshDashboard(scope: owner) {
      feed.reload()
      let revision = feed.refresh
      if visible.contains(.recent) { await store.loadRecentAlbums() }
      if visible.contains(.playlists), current {
        await browser.loadPlaylistIndex(scope: owner, refresh: true)
      }
      if current { await feed.waitForRefresh(revision) }
      #if DEBUG
        if store.isFixture, current, !Task.isCancelled, revision == feed.refresh {
          feed.completedPull = revision
        }
      #endif
    }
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

  private func shelf(_ section: HomeSection, current: @escaping () -> Bool) -> some View {
    let owner = browser.scope
    let library = browser.authorizedLibrary
    let state = presentation(section)
    return VStack(alignment: .leading, spacing: 0) {
      MusicShelfHeading(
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

  private enum Presentation: Equatable {
    case loading, ready(String?), message

    var populated: Bool {
      if case .ready = self { return true }
      return false
    }
    var refreshError: String? {
      if case .ready(let message) = self { return message }
      return nil
    }
  }

  private func presentation(_ section: HomeSection) -> Presentation {
    guard browser.authorizedLibrary != nil else { return .loading }
    switch section {
    case .listening, .forYou, .gems, .rediscover, .standalone: return .message
    case .recent:
      if !browser.recentAlbums.isEmpty { return .ready(nil) }
      return browser.recentPhase.placeholderCount == nil ? .message : .loading
    case .playlists:
      let index = browser.playlistIndex
      if let items = index.items { return items.isEmpty ? .message : .ready(index.error) }
      return index.error == nil ? .loading : .message
    case .genres: return presentation(browser.homeGenres)
    case .artists: return presentation(browser.shelves[.artists] ?? HomeShelfState())
    case .favorites: return presentation(browser.shelves[.favorites] ?? HomeShelfState())
    case .discover: return presentation(browser.shelves[.discover] ?? HomeShelfState())
    }
  }

  private func presentation<Item>(_ state: HomeShelfState<Item>) -> Presentation {
    if !state.items.isEmpty { return .ready(state.error) }
    return state.loaded || state.error != nil ? .message : .loading
  }

  private func refresh(_ section: HomeSection, scope owner: UUID) {
    positions.permitsColdReveal = false
    Task {
      guard isCurrent(), browser.scope == owner else { return }
      if section == .recent { await store.loadRecentAlbums() }
      else {
        guard await browser.refreshHomeShelf(section, scope: owner) else { return }
        #if DEBUG
          if store.isFixture, isCurrent(), browser.scope == owner { shelfRevisions[section, default: 0] += 1 }
        #endif
      }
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
    }
  }

  private func media(_ shelf: CatalogShelf, current: @escaping () -> Bool) -> some View {
    let state = browser.shelves[shelf] ?? HomeShelfState()
    let picker = playlistPicker
    let items = shelf == .favorites ? FavoriteShelf.featured(state.items, day: feed.day) : state.items
    return rail(
      section: shelf.section, items: items, error: state.error,
      empty: shelf == .favorites
        ? "Songs and albums you favorite in Jellyfin appear here."
        : "There’s no music in this shelf yet.",
      current: current
    ) { item in
      switch item.catalogCategory {
      case .albums:
        AlbumCard(
          store: store, album: item, browser: browser,
          artwork: shelf == .favorites ? favoriteArtwork : discoveryArtwork,
          open: open, isCurrent: current)
      case .artists:
        HomeTile(
          title: item.title, subtitle: nil, actionLabel: "Open " + item.title,
          action: { if current() { open(item, nil) } }
        ) {
          CatalogCover(store: store, item: item, origin: origin).clipShape(.circle)
        }
      case .songs:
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
      case nil: EmptyView()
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
      .modifier(HomeShelfScroll(
        positions: positions, section: section, isCurrent: current,
        favoriteAddition: section == .favorites ? browser.favoriteAddition : nil))
      .accessibilityIdentifier("home-rail-" + section.rawValue)
      #if DEBUG
        .accessibilityValue("Revision \(shelfRevisions[section, default: 0])", isEnabled: store.isFixture)
      #endif
    } else if error == nil {
      HomeShelfNote(text: empty)
    }
  }
}
