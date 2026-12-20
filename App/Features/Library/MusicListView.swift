import SwiftUI

struct MusicListView: View {
  enum CollectionItem {
    case playlist(MusicPlaylist)
    case genre(HomeGenre)
  }
  let store: PlayerStore
  let browser: MusicBrowser
  let open: (MusicItem, Namespace.ID?) -> Void
  var artistTitle: String? = nil
  private var artist: Bool { artistTitle != nil }
  let libraryBounds: CGRect
  var openCollection: ((CollectionItem, UUID) -> Void)? = nil
  let search: (String, MusicCategory) -> Void
  @Namespace private var artwork
  @State private var sheet: MusicBrowseSheet?
  @Environment(\.layoutDirection) private var direction
  @Environment(\.dynamicTypeSize) private var typeSize
  private var showingCatalog: Bool { browser.libraryCollection == nil }
  @State private var createPlaylist = false
  @State private var createdPlaylist: MusicPlaylist?
  @State private var playlistPosition: MusicPlaylist.ID?
  private var supportsTimeline: Bool {
    !artist && showingCatalog && browser.category != .songs
  }
  private var showingTimeline: Bool { supportsTimeline && browser.libraryPresentation == .timeline }

  private func openItem(_ item: MusicItem) { open(item, nil) }

  var body: some View {
    BrowseScrollViewport(canvas: libraryBounds) { insets, _ in
      if let collection = browser.libraryCollection, let openCollection,
        browser.authorizedLibrary != nil
      {
        let owner = browser.scope
        let show = { (item: CollectionItem) in
          guard browser.scope == owner, browser.metadataIsCurrent,
            browser.libraryCollection == collection else { return }
          openCollection(item, owner)
        }
        switch collection {
        case .playlists:
          PlaylistLibraryView(
            store: store, browser: browser, scope: owner, position: $playlistPosition,
            insets: insets
          ) { show(.playlist($0)) }.id(owner).scrollEdgeEffectStyle(.soft, for: .vertical)
        case .recent:
          recentAlbums(insets: insets, owner: owner)
        case .genres:
          LibraryGenreIndex(browser: browser, layout: store.catalogLayout, insets: insets) {
            show(.genre($0))
          }.id(owner)
        }
      } else if showingTimeline, let library = browser.authorizedLibrary {
        let model = browser.activeTimeline
        LibraryTimelineView(
          store: store, browser: browser, catalog: model, scope: browser.scope,
          library: library, insets: insets, open: openItem
        )
        .id(model.id)
      } else {
        catalog(insets: insets)
      }
    }
    .safeAreaBar(edge: .top, spacing: 0) {
      VStack(spacing: 0) {
        LibraryBrowseControls(browser: browser, artist: artist) {
          if browser.libraryCollection == .playlists {
            Button {
              createPlaylist = true
            } label: {
              MusicUtilityLabel(title: "New playlist", symbol: "plus")
            }
            .accessibilityIdentifier("playlist-create").disabled(browser.authorizedLibrary == nil)
          } else if showingCatalog, browser.authorizedLibrary != nil {
            favoriteButton
            if !showingTimeline || browser.category != .artists { filterButton }
          }
          LibraryLayoutMenu(store: store, browser: browser, supportsTimeline: supportsTimeline)
        }
        if showingCatalog, browser.authorizedLibrary != nil {
          ActiveMusicFilters(browser: browser, timeline: showingTimeline, show: present)
        }
      }.padding(.bottom, AppSpacing.compact)
    }
    .background(AppColor.canvas)
    .navigationTitle(artistTitle ?? "").navigationBarTitleDisplayMode(.inline)
    .task(id: artist && browser.category == .albums ? browser.scope : nil) {
      if artist, browser.category == .albums, browser.appearancePage == nil {
        await browser.loadAppearances()
      }
    }
    .onChange(of: browser.scope) { _, _ in
      sheet = nil
      createPlaylist = false
      createdPlaylist = nil
      playlistPosition = nil
    }
    .onChange(of: browser.category) { _, _ in sheet = nil }
    .sheet(
      isPresented: $createPlaylist,
      onDismiss: {
        if let playlist = createdPlaylist {
          openCollection?(.playlist(playlist), browser.scope)
        }
        createdPlaylist = nil
      }
    ) {
      NavigationStack {
        PlaylistCreateForm(browser: browser, scope: browser.scope) { id in
          createdPlaylist = browser.playlistIndex.items?.first { $0.id == id }
          createPlaylist = false
        }.toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: "xmark") { createPlaylist = false }.labelStyle(.iconOnly)
          }
        }
      }.presentationDragIndicator(.visible)
    }
    .sheet(item: $sheet) { input in
      MusicBrowseSheetView(browser: browser, input: input)
        .environment(\.layoutDirection, direction)
    }
  }
  private func catalog(insets: EdgeInsets) -> some View {
    let owner = browser.scope
    let category = browser.category
    let layout = store.catalogLayout
    let query = browser.window.query
    let revision = browser.window.revision
    let emptyLibrary = !browser.loadingLibraries && browser.libraries.isEmpty
    let artistAlbums = artist && category == .albums && browser.metadataIsCurrent
    let emptyResults =
      browser.resultsAreCurrent && browser.window.items.isEmpty
      && (!artistAlbums || browser.appearancePage?.isEmpty == true)
    let headerVisible = browser.libraryError != nil || emptyLibrary
    let footerVisible =
      browser.window.error != nil || browser.window.loading
      || browser.loadingLibraries || browser.window.needsExplicitContinuation || emptyResults
      || artistAlbums
    let current = {
      browser.scope == owner && browser.metadataIsCurrent && browser.category == category
        && browser.normalizedSearch == query && browser.window.revision == revision
        && browser.resultsAreCurrent
    }
    return CatalogCollection(
      browser: browser, layout: layout, insets: insets, showsHeader: headerVisible,
      showsFooter: footerVisible
    ) {
      VStack(alignment: .leading, spacing: 0) {
        if let error = browser.libraryError {
          RetryNotice(message: error) { Task { await browser.loadLibraries() } }
        } else if emptyLibrary {
          MusicEmptyState(
            title: "No music libraries", systemImage: "music.note",
            message: "Check Music library access for this account in Jellyfin.")
        }
      }
    } footer: {
      VStack(alignment: .leading, spacing: 0) {
        if let error = browser.window.error {
          RetryNotice(message: error) { browser.retryListing() }.padding(.vertical, AppSpacing.block)
        }
        if browser.window.loading || browser.loadingLibraries {
          VStack(spacing: 0) {
            if browser.window.items.isEmpty {
              MusicBrowseSkeleton(category: category, layout: layout)
            } else {
              Color.clear.frame(height: AppSize.target)
            }
          }.accessibilityElement(children: .ignore).accessibilityLabel("Updating music")
            .accessibilityIdentifier("music-loading")
        } else if browser.window.needsExplicitContinuation {
          CatalogPageContinuation(
            browser: browser, scope: owner, category: category,
            query: query, revision: revision)
        } else if emptyResults {
          emptyCatalog(category: category)
        }
        if artistAlbums {
          ArtistAppearanceSection(store: store, browser: browser, open: openItem, search: search)
        }
      }
    } row: { item, bindingIsCurrent in
      let actionsAreCurrent = { bindingIsCurrent() && current() }
      let action = CatalogAction(isCurrent: actionsAreCurrent)
      switch category {
      case .songs:
        let song = CatalogSong(
          store: store, track: item, selection: store.playbackSelection([item], library: browser.authorizedLibrary),
          action: action, open: openItem, find: search)
        if layout == .grid { CatalogSongCard(song: song) } else { CatalogSongRow(song: song) }
      case .albums:
        album(item, layout: layout, action: action)
      case .artists:
        let show = { if actionsAreCurrent() { openItem(item) } }
        let origin = store.playbackOrigin(library: browser.authorizedLibrary)
        if layout == .grid {
          Button(action: show) {
            VStack(alignment: .leading, spacing: AppSpacing.compact) {
              CatalogCover(store: store, item: item, origin: origin)
              MusicOverflowText(text: item.title, context: .artist(item.id))
                .font(AppType.primary.weight(.medium)).foregroundStyle(.primary)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open artist " + item.title)
            .accessibilityIdentifier("artist-" + item.id)
        } else {
          CatalogArtistRow(store: store, artist: item, origin: origin, open: show)
        }
      }
    }.revealAfterLoading(
      waiting: browser.window.items.isEmpty && (browser.window.loading || browser.loadingLibraries),
      populated: !browser.window.items.isEmpty)
  }

  @ViewBuilder private func album(_ item: MusicItem, layout: CatalogLayout, action: CatalogAction)
    -> some View
  {
    if layout == .grid {
      AlbumCard(
        store: store, album: item, browser: browser,
        artwork: artwork, open: open, isCurrent: action.isCurrent)
    } else {
      CatalogAlbumRow(
        store: store, album: item, browser: browser, artwork: artwork, action: action, open: open)
    }
  }

  private func recentAlbums(insets: EdgeInsets, owner: UUID) -> some View {
    let layout = store.catalogLayout
    let metrics = CatalogItemMetrics(category: .albums, typeSize: typeSize)
    let column = layout == .list ? GridItem(.flexible())
      : GridItem(.adaptive(minimum: metrics.minimumWidth), spacing: metrics.columnGap)
    let entries = browser.recentHistory
    let waiting = entries.isEmpty && browser.recentPhase.placeholderCount != nil
    return ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        if browser.recentPhase == .failed {
          RetryNotice(message: "Recently played couldn’t refresh. Try again.") {
            Task { await store.loadRecentAlbums() }
          }
        }
        if waiting {
          MusicBrowseSkeleton(category: .albums, layout: layout)
            .accessibilityElement(children: .ignore).accessibilityLabel("Loading recent albums")
        } else if entries.isEmpty && browser.recentPhase == .ready {
          MusicEmptyState(
            title: "No recent albums", systemImage: "clock",
            message: "Albums you play on this iPhone appear here.")
        } else {
          LazyVGrid(columns: [column], alignment: .leading, spacing: layout == .list ? 0 : metrics.rowGap) {
            ForEach(entries) { item in
              album(item, layout: layout, action: CatalogAction(isCurrent: {
                browser.scope == owner && browser.metadataIsCurrent && browser.libraryCollection == .recent
              }))
            }
          }
        }
      }.pagePadding().padding(.vertical, AppSpacing.compact)
    }
    .contentMargins(.top, insets.top).contentMargins(.bottom, insets.bottom)
    .accessibilityIdentifier("library-recent-albums")
    .revealAfterLoading(waiting: waiting, populated: !entries.isEmpty)
    .task(id: owner) {
      if browser.recentPhase.placeholderCount != nil { await store.loadRecentAlbums() }
    }
    .refreshable { await store.loadRecentAlbums() }
  }

  private func present(_ screen: MusicBrowseSheet.Screen) {
    sheet = MusicBrowseSheet(owner: browser.scope, category: browser.category, screen: screen)
  }

  private var favoriteButton: some View {
    LibraryFavoriteToggle(selected: browser.options.favoritesOnly, identifier: "music-favorites") {
      browser.setFavoritesOnly(!browser.options.favoritesOnly)
    }
  }

  private var filterButton: some View {
    let options = browser.options
    let title = showingTimeline ? "Release year"
      : browser.category == .artists ? "Sort artists" : "Sort and filter"
    let description = [
      showingTimeline ? nil : options.sort.title(for: browser.category),
      options.favoritesOnly ? "Favorites" : "All",
      browser.category == .artists ? nil : options.years.label,
    ].compactMap { $0 }.joined(separator: ", ")
    return LibraryFilterButton(
      active: !options.years.isAll, title: title, value: description, identifier: "music-sort-filter"
    ) {
      present(showingTimeline ? .years : .sort)
    }
  }

  @ViewBuilder private func emptyCatalog(category: MusicCategory) -> some View {
    let options = browser.options
    let noun = category.rawValue.lowercased()
    if !options.years.isAll || options.favoritesOnly {
      let items = options.favoritesOnly ? "favorite \(noun)" : noun
      let title = options.years.isAll ? "No \(items)" : "No \(items) in \(options.years.label)"
      ContentUnavailableView {
        Label(title, systemImage: options.years.isAll ? "heart" : "calendar")
      } actions: {
        Button(options.years.isAll ? "Show all \(noun)" : "Show all years") {
          if options.years.isAll { browser.setFavoritesOnly(false) }
          else { browser.setReleaseYears(.all) }
        }.frame(minHeight: AppSize.target).accessibilityIdentifier("music-widen-results")
      }
    } else {
      MusicEmptyState(
        title: "No \(noun) yet", systemImage: "magnifyingglass",
        message: "Try another music library.")
    }
  }
}

private struct LibraryGenreIndex: View {
  let browser: MusicBrowser
  let layout: CatalogLayout
  let insets: EdgeInsets
  let open: (HomeGenre) -> Void

  private enum Page: Equatable {
    case loading(Int), more(Int), failed(Int), complete
  }
  @State private var items: [HomeGenre] = []
  @State private var page = Page.loading(0)

  var body: some View {
    let owner = browser.scope
    ScrollView {
      VStack(spacing: AppSpacing.compact) {
        if !items.isEmpty {
          LibraryGenreGrid(layout: layout) {
            ForEach(items) { genre in
              Button { open(genre) } label: {
                LibraryGenreLabel(title: genre.name)
              }.buttonStyle(.plain).accessibilityLabel(genre.name)
            }
          }
        }
        switch page {
        case .loading(let offset):
          LibraryGenreGrid(layout: layout) {
            ForEach(0..<(offset == 0 ? 12 : 2), id: \.self) { _ in
              Skeleton(radius: AppRadius.panel).frame(height: AppSize.sheetTarget)
            }
          }
          .accessibilityElement(children: .ignore).accessibilityLabel("Loading genres")
        case .more(let offset):
          Color.clear.frame(height: 1).accessibilityHidden(true)
            .onScrollVisibilityChange { visible in
              if visible, page == .more(offset) { page = .loading(offset) }
            }
        case .failed(let offset):
          RetryNotice(message: "Genres couldn’t load.") { page = .loading(offset) }
        case .complete:
          if items.isEmpty {
            MusicEmptyState(
              title: "No genres", systemImage: "music.note",
              message: "Albums with a genre appear here.")
          }
        }
      }.pagePadding().padding(.vertical, AppSpacing.compact)
    }
    .contentMargins(.top, insets.top).contentMargins(.bottom, insets.bottom)
    .accessibilityIdentifier("library-genres")
    .task(id: page) {
      if case .loading(let offset) = page { await load(offset, scope: owner) }
    }
  }

  private func load(_ offset: Int, scope: UUID) async {
    do {
      let result = try await browser.libraryGenres(offset: offset, scope: scope)
      guard !Task.isCancelled, browser.scope == scope else { return }
      var seen = Set(items.map(\.id))
      let fresh = result.items.filter { seen.insert($0.id).inserted }
      guard fresh.isEmpty == false || result.nextOffset == nil else { throw ClientError.invalidResponse }
      items += fresh
      page = result.nextOffset.map(Page.more) ?? .complete
    } catch {
      if !Task.isCancelled, browser.scope == scope { page = .failed(offset) }
    }
  }
}
