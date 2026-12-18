import SwiftUI

struct DashboardView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let canvas: CGRect
  let positions: HomeScrollPositions
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  let openPlaylist: (MusicPlaylist) -> Void
  let openGenre: (HomeGenre) -> Void
  let openDesktop: () -> Void
  let customize: () -> Void
  @State private var confirmDiscard = false
  @Namespace private var recentArtwork
  @Namespace private var favoriteArtwork
  @Namespace private var discoveryArtwork

  var body: some View {
    let owner = browser.scope
    let current = { isCurrent() && browser.scope == owner && browser.metadataIsCurrent }
    let sections = browser.homeLayout.visible
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      ScrollView {
        VStack(alignment: .leading, spacing: 28) {
          if let desktop = store.desktop, case .playback(.active(let session)) = desktop.feed {
            Button(action: openDesktop) {
              HStack(spacing: MusicUI.group) {
                Image(systemName: "desktopcomputer").font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                  Text(session.status == .paused ? "Paused on Desktop" : "Playing on Desktop")
                    .font(MusicType.secondary).foregroundStyle(.secondary)
                  Text(verbatim: session.current.title).font(.headline).lineLimit(1)
                  if let artist = session.current.artist, !artist.isEmpty {
                    Text(verbatim: artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                  }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
              }
              .padding()
              .background(MusicUI.panel, in: .rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home-desktop")
            .musicPagePadding()
          }
          if let message = browser.libraryError {
            RetryNotice(message: message) { Task { await browser.loadLibraries() } }
              .musicPagePadding()
          } else if browser.authorizedLibrary == nil && !browser.awaitingMusicLibrary {
            LibraryStatus(browser: browser).musicPagePadding()
          }
          if store.queueRestoreFailed && store.current == nil {
            VStack {
              Button("Retry loading saved queue") { store.retryQueueRestoration() }
                .frame(minHeight: MusicUI.target)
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
            }.musicPagePadding()
          }
          if browser.authorizedLibrary != nil || browser.awaitingMusicLibrary {
            ForEach(sections) { section in
              shelf(section, current: current)
            }
            if sections.isEmpty && browser.authorizedLibrary != nil {
              ContentUnavailableView {
                Label("Your Home is empty", systemImage: "rectangle.stack")
              } actions: {
                Button("Customize Home", action: customize)
              }.padding(.top, 48)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12).padding(.bottom, 20)
      }
      .contentMargins(.top, insets.top)
      .contentMargins(.bottom, insets.bottom)
      .background(alignment: .top) {
        HomeArtworkWash(store: store, browser: browser, sections: sections).frame(height: 300)
      }
      .scrollEdgeEffectStyle(.soft, for: .vertical)
      .modifier(HomeScrollRestoration(positions: positions, section: nil, isCurrent: current))
      .accessibilityIdentifier("home-scroll")
      .refreshable {
        guard current() else { return }
        positions.permitsColdReveal = false
        browser.loadDashboard(force: true)
        if sections.contains(.recent) { await store.loadRecentAlbums() }
        if sections.contains(.playlists), current() {
          await browser.loadPlaylistIndex(scope: owner, refresh: true)
        }
      }
    }
    .background(MusicUI.canvas)
    .onDisappear { positions.permitsColdReveal = false }
    .onChange(of: sections) { positions.permitsColdReveal = false }
    .navigationTitle("").navigationBarTitleDisplayMode(.inline)
  }

  private var origin: PlaybackOrigin? { store.playbackOrigin(library: browser.authorizedLibrary) }

  private func shelf(_ section: HomeSection, current: @escaping () -> Bool) -> some View {
    let owner = browser.scope
    let library = browser.authorizedLibrary
    let state = presentation(section)
    return VStack(alignment: .leading, spacing: 9) {
      HomeShelfHeading(section: section, loading: state == .loading, canRefresh: library != nil) {
        if current() {
          positions.permitsColdReveal = false
          load(section, force: true)
        }
      }
      HomeShelfArrival(waiting: state == .loading, populated: state == .ready, positions: positions)
      {
        HomeShelfSkeleton(
          section: section,
          recentCount: browser.recentPhase.placeholderCount ?? browser.recentAlbums.count)
      } contents: {
        VStack(alignment: .leading, spacing: 8) {
          switch section {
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
    .task(id: library) {
      guard library != nil, current() else { return }
      switch section {
      case .recent: await store.loadRecentAlbums()
      case .playlists: await browser.loadPlaylistIndex(scope: owner)
      default: break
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

  private enum Presentation { case loading, ready, message }

  private func presentation(_ section: HomeSection) -> Presentation {
    guard browser.authorizedLibrary != nil else { return .loading }
    switch section {
    case .recent:
      if !browser.recentAlbums.isEmpty { return .ready }
      return browser.recentPhase.placeholderCount == nil ? .message : .loading
    case .playlists:
      let index = browser.playlistIndex
      if let items = index.items { return items.isEmpty ? .message : .ready }
      return index.error == nil ? .loading : .message
    case .genres: return presentation(browser.homeGenres)
    case .artists: return presentation(browser.shelves[.artists] ?? HomeShelfState())
    case .favorites: return presentation(browser.shelves[.favorites] ?? HomeShelfState())
    case .discover: return presentation(browser.shelves[.discover] ?? HomeShelfState())
    }
  }

  private func presentation<Item>(_ state: HomeShelfState<Item>) -> Presentation {
    if !state.items.isEmpty { return .ready }
    return state.loaded || state.error != nil ? .message : .loading
  }

  private func load(_ section: HomeSection, force: Bool) {
    switch section {
    case .favorites: browser.loadShelf(.favorites, force: force)
    case .discover: browser.loadShelf(.discover, force: force)
    case .artists: browser.loadShelf(.artists, force: force)
    case .genres: browser.loadGenres(force: force)
    case .recent: Task { await store.loadRecentAlbums() }
    case .playlists:
      let owner = browser.scope
      Task { await browser.loadPlaylistIndex(scope: owner, refresh: force) }
    }
  }

  @ViewBuilder private func recentlyPlayed(current: @escaping () -> Bool) -> some View {
    if case .failed = browser.recentPhase {
      RetryNotice(message: "Recently played couldn’t refresh. Try again.") {
        if current() { load(.recent, force: true) }
      }.musicPagePadding()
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
          }.buttonStyle(.plain).accessibilityLabel("Open recent album " + album.title)
        }
      }.accessibilityIdentifier("recently-played")
    } else if browser.recentPhase == .ready {
      note("Albums you play on this iPhone appear here.")
    }
  }

  private func media(_ shelf: CatalogShelf, current: @escaping () -> Bool) -> some View {
    let state = browser.shelves[shelf] ?? HomeShelfState()
    return rail(
      section: shelf.section, items: state.items, error: state.error,
      empty: shelf == .favorites
        ? "Songs and albums you favorite in Jellyfin appear here."
        : "There’s no music in this shelf yet.",
      current: current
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
        HomeTile(
          title: item.title, subtitle: item.artist, actionLabel: "Play " + item.title,
          action: {
            if current(), let selection { store.playSelection(selection) }
          }
        ) {
          CatalogCover(store: store, item: item, origin: selection?.origin)
            .overlay(alignment: .bottomTrailing) {
              ArtworkPlayGlyph(onArtwork: true).allowsHitTesting(false)
            }
        }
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
        title: playlist.title, subtitle: playlist.countLabel,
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
        title: genre.name, subtitle: nil, actionLabel: "Open genre " + genre.name,
        action: { if current() { openGenre(genre) } }
      ) {
        HomeCollectionArt(
          store: store, origin: origin, covers: genre.covers, fallbackTitle: genre.name)
      }
    }
  }

  @ViewBuilder private func rail<Item: Identifiable, Card: View>(
    section: HomeSection, items: [Item], error: String?, empty: String,
    current: @escaping () -> Bool, @ViewBuilder card: @escaping (Item) -> Card
  ) -> some View {
    if let error {
      RetryNotice(message: error) { if current() { load(section, force: true) } }.musicPagePadding()
    }
    if !items.isEmpty {
      MusicCardShelf {
        ForEach(items) { item in card(item).frame(width: section.cardWidth) }
      }
      .modifier(HomeScrollRestoration(positions: positions, section: section, isCurrent: current))
      .accessibilityIdentifier("home-rail-" + section.rawValue)
    } else if error == nil {
      note(empty)
    }
  }

  private func note(_ text: String) -> some View {
    Text(text).font(MusicType.notice).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true).musicPagePadding()
  }
}
