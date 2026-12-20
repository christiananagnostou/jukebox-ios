import SwiftUI

struct MusicListView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let open: (MusicItem, Namespace.ID?) -> Void
  var artistTitle: String? = nil
  private var artist: Bool { artistTitle != nil }
  let libraryBounds: CGRect
  var openPlaylist: ((MusicPlaylist, UUID) -> Void)? = nil
  let search: (String, MusicCategory) -> Void
  @Namespace private var artwork
  @State private var sheet: MusicBrowseSheet?
  @Environment(\.layoutDirection) private var direction
  private var showingPlaylists: Bool { browser.showingPlaylists }
  @State private var createPlaylist = false
  @State private var createdPlaylist: MusicPlaylist?
  @State private var playlistPosition: MusicPlaylist.ID?
  private var supportsTimeline: Bool {
    !artist && !showingPlaylists && (browser.category == .artists || browser.category == .albums)
  }
  private var showingTimeline: Bool { supportsTimeline && browser.libraryPresentation == .timeline }

  private func openItem(_ item: MusicItem) { open(item, nil) }

  var body: some View {
    BrowseScrollViewport(canvas: libraryBounds) { insets, _ in
      if let openPlaylist, showingPlaylists {
        let owner = browser.scope
        PlaylistLibraryView(
          store: store, browser: browser, scope: owner, position: $playlistPosition,
          insets: insets
        ) { playlist in
          guard browser.scope == owner, browser.metadataIsCurrent else { return }
          openPlaylist(playlist, owner)
        }.id(owner).scrollEdgeEffectStyle(.soft, for: .vertical)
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
        LibraryBrowseControls(
          category: browser.category, artist: artist, showingPlaylists: showingPlaylists
        ) { category in
          if artist, let category {
            browser.selectCategory(category)
          } else {
            browser.selectLibraryCategory(category)
          }
        } utilities: {
          if showingPlaylists {
            Button {
              createPlaylist = true
            } label: {
              MusicUtilityLabel(title: "New playlist", symbol: "plus")
            }
            .accessibilityIdentifier("playlist-create").disabled(browser.authorizedLibrary == nil)
          } else if browser.authorizedLibrary != nil {
            favoriteButton
            if !showingTimeline || browser.category != .artists { filterButton }
          }
          LibraryLayoutMenu(store: store, browser: browser, supportsTimeline: supportsTimeline)
        }
        if !showingPlaylists, browser.authorizedLibrary != nil {
          ActiveMusicFilters(
            options: browser.options, category: browser.category, timeline: showingTimeline,
            show: present, clearYears: { browser.setReleaseYears(.all) })
        }
      }.padding(.bottom, 8)
    }
    .background(MusicUI.canvas)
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
        if let playlist = createdPlaylist, let openPlaylist {
          openPlaylist(playlist, browser.scope)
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
            Button("Cancel") { createPlaylist = false }
          }
        }
      }.presentationDragIndicator(.visible)
    }
    .sheet(item: $sheet) { input in
      MusicBrowseSheetView(store: store, browser: browser, input: input)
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
          RetryNotice(message: error) { browser.retryListing() }.padding(.vertical, 16)
        }
        if browser.window.loading || browser.loadingLibraries {
          if browser.window.items.isEmpty {
            MusicBrowseSkeleton(category: category, layout: layout)
          }
          Color.clear.frame(height: browser.window.items.isEmpty ? 1 : MusicUI.target)
            .accessibilityLabel("Updating music")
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
        if layout == .grid {
          AlbumCard(
            store: store, album: item, browser: browser,
            artwork: artwork, open: open, isCurrent: actionsAreCurrent)
        } else {
          CatalogAlbumRow(
            store: store, album: item, browser: browser, artwork: artwork, action: action, open: open)
        }
      case .artists:
        let show = { if actionsAreCurrent() { openItem(item) } }
        let origin = store.playbackOrigin(library: browser.authorizedLibrary)
        if layout == .grid {
          Button(action: show) {
            VStack(alignment: .leading, spacing: 8) {
              CatalogCover(store: store, item: item, origin: origin)
              MusicOverflowText(text: item.title, context: .artist(item.id))
                .font(MusicType.primary.weight(.medium)).foregroundStyle(.primary)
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

  private func present(_ screen: MusicBrowseSheet.Screen) {
    sheet = MusicBrowseSheet(owner: browser.scope, category: browser.category, screen: screen)
  }

  private var favoriteButton: some View {
    let selected = browser.options.favoritesOnly
    return Button {
      browser.setFavoritesOnly(!browser.options.favoritesOnly)
    } label: {
      MusicUtilityLabel(title: "Favorites", symbol: selected ? "heart.fill" : "heart")
    }
    .sensoryFeedback(.selection, trigger: selected) { _, _ in store.catalogSelectionFeedback }
    .accessibilityIdentifier("music-favorites")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityHint(selected ? "Turn off the favorites filter" : "Show favorites only")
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
    return Button {
      present(showingTimeline ? .years : .sort)
    } label: {
      MusicUtilityLabel.filter(title, active: !options.years.isAll)
    }.accessibilityIdentifier("music-sort-filter").accessibilityValue(description)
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
        }.frame(minHeight: MusicUI.target).accessibilityIdentifier("music-widen-results")
      }
    } else {
      MusicEmptyState(
        title: "No \(noun) yet", systemImage: "magnifyingglass",
        message: "Try another music library.")
    }
  }
}
