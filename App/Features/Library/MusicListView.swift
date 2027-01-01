import SwiftUI

#if DEBUG
  #Preview("Wide rail — Music Library at full height") {
    QueuePreview(.library)
      .environment(\.appTheme, ThemeChoice(preset: .gruvbox))
      .preferredColorScheme(.dark)
  }
#endif

struct MusicListView: View {
  enum CollectionItem {
    case playlist(MusicPlaylist)
    case genre(HomeGenre)
  }
  let store: PlayerStore
  let browser: MusicBrowser
  let open: (MusicItem, Namespace.ID?) -> Void
  let isCurrent: () -> Bool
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

  private var libraryTools: some View {
    LibraryControlGroup {
      if browser.libraryCollection == .playlists {
        Button {
          createPlaylist = true
        } label: {
          PageActionLabel(title: "New playlist", symbol: AppSymbol.add)
        }
        .accessibilityIdentifier("playlist-create").disabled(browser.authorizedLibrary == nil)
      } else if showingCatalog, browser.authorizedLibrary != nil || browser.awaitingMusicLibrary {
        Group {
          favoriteButton
          if !showingTimeline || browser.category != .artists { filterButton }
        }
        .disabled(browser.authorizedLibrary == nil)
        .accessibilityHidden(browser.authorizedLibrary == nil)
      }
      LibraryLayoutMenu(store: store, browser: browser, supportsTimeline: supportsTimeline)
    }
  }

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
          ) { show(.playlist($0)) }.id(owner)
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
    .toolbarVisibility(artist ? .automatic : .hidden, for: .navigationBar)
    .pageBar(.top) {
      if artist { libraryTools } else { BrowseToolbar { libraryTools } }
      LibraryBrowseControls(browser: browser, artist: artist)
      if showingCatalog, browser.authorizedLibrary != nil {
        ActiveMusicFilters(browser: browser, timeline: showingTimeline, show: present)
      }
    }
    .scrollEdgeEffectHidden(artist, for: .top)
    .themeCanvas()
    .navigationTitle(artistTitle ?? "").pageHeader()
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
        PlaylistCreateForm(browser: browser, scope: browser.scope) { saved in
          createdPlaylist = browser.playlistIndex.items?.first { $0.id == saved.id }
          createPlaylist = false
        }.toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel", systemImage: AppSymbol.close) { createPlaylist = false }.labelStyle(.iconOnly)
          }
        }
      }.presentationDragIndicator(.visible)
    }
    .sheet(item: $sheet) { input in
      MusicBrowseSheetView(browser: browser, input: input, timeline: showingTimeline)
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
      browser.resultsAreCurrent && browser.window.error == nil && browser.window.items.isEmpty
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
      LibraryStatus(browser: browser)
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
          }
          .contentShape(.accessibility, .rect)
          .accessibilityElement(children: .ignore).accessibilityLabel("Updating music")
          .accessibilityIdentifier("music-loading")
        } else if browser.window.needsExplicitContinuation {
          CatalogPageContinuation(
            browser: browser, scope: owner, category: category,
            query: query, revision: revision)
        } else if emptyResults {
          emptyCatalog(category: category)
        }
        if artistAlbums {
          ArtistAppearanceSection(
            store: store, browser: browser, isCurrent: isCurrent, open: openItem, search: search)
        }
      }
    } row: { item, bindingIsCurrent in
      let actionsAreCurrent = {
        isCurrent() && showingCatalog && !showingTimeline && store.catalogLayout == layout
          && bindingIsCurrent() && current()
      }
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
              CatalogArtistName(title: item.title, context: .artist(item.id))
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
            message: "Albums you play on this \(LocalPlaybackDevice.model) appear here.")
        } else {
          LazyVGrid(columns: [column], alignment: .leading, spacing: layout == .list ? 0 : metrics.rowGap) {
            ForEach(entries) { item in
              album(item, layout: layout, action: CatalogAction(isCurrent: {
                isCurrent() && browser.scope == owner && browser.metadataIsCurrent
                  && browser.libraryCollection == .recent && store.catalogLayout == layout
              }))
            }
          }
        }
      }.pagePadding().padding(.vertical, AppSpacing.compact)
    }
    .pageMargins(insets)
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
        title: "No \(noun) yet", systemImage: AppSymbol.search,
        message: "Try another music library.")
    }
  }
}

private struct LibraryGenreIndex: View {
  let browser: MusicBrowser
  let layout: CatalogLayout
  let insets: EdgeInsets
  let open: (HomeGenre) -> Void

  var body: some View {
    let owner = browser.scope
    let index = browser.genreIndex
    ScrollView {
      VStack(spacing: AppSpacing.compact) {
        if !index.items.isEmpty {
          LibraryGenreGrid(layout: layout) {
            ForEach(index.items) { genre in
              Button { open(genre) } label: {
                LibraryGenreLabel(title: genre.name.genreTitle)
              }.buttonStyle(.plain).accessibilityLabel(genre.name.genreTitle)
            }
          }
        }
        switch index.phase {
        case .loading:
          LibraryGenreGrid(layout: layout) {
            ForEach(0..<(index.items.isEmpty ? 12 : 2), id: \.self) { _ in
              Skeleton(radius: AppRadius.panel).frame(height: AppSize.sheetTarget)
            }
          }
          .accessibilityElement(children: .ignore).accessibilityLabel("Loading genres")
        case .more(let offset):
          Color.clear.frame(height: 1).accessibilityHidden(true)
            .onScrollVisibilityChange { visible in
              if visible { browser.loadGenreIndex(.more(offset), scope: owner) }
            }
        case .failed(let offset):
          RetryNotice(message: "Genres couldn’t load.") {
            browser.loadGenreIndex(.failed(offset), scope: owner)
          }
        case .complete:
          if index.items.isEmpty {
            MusicEmptyState(
              title: "No genres", systemImage: "music.note",
              message: "Albums with a genre appear here.")
          }
        }
      }.pagePadding().padding(.vertical, AppSpacing.compact)
    }
    .pageMargins(insets)
    .accessibilityIdentifier("library-genres")
  }
}
