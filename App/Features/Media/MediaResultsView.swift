import SwiftUI

#if DEBUG
  struct MediaLibraryPreview: View {
    @Bindable var space: MediaSpace
    @FocusState private var focused: Bool

    var body: some View {
      NavigationStack {
        if let request = space.request(for: .library) {
          MediaResultsView(
            space: space, browser: space.library, page: .library, request: request,
            artwork: MediaArtwork(service: space.service), layout: $space.layout,
            anchor: $space.libraryAnchor, focused: $focused, open: { _ in })
            .themeCanvas().pageHeader()
        } else if space.section == .books {
          MediaPlaceholders(section: .books, page: .library, layout: .grid)
        }
      }.tint(AppColor.tint)
    }
  }

  #Preview("Wide rail — Books beneath tabs with a paused album") {
    @Previewable @State var space = MediaSpace(
      section: .books, service: FixtureCatalog.preview(singleLibrary: true))
    @Previewable @State var player: PlayerStore?
    ZStack {
      if let player {
        MediaLibraryPreview(space: space)
          .defaultScrollAnchor(.bottom, for: .initialOffset)
          .modifier(PlaybackInset(player: MiniPlayer(store: player, compact: .constant(false), hide: {}).standalone))
      } else {
        MediaPlaceholders(section: .books, page: .library, layout: .grid)
      }
    }.preferredColorScheme(.dark).task {
      let storage = LibraryStorage()
      try? await FixtureCatalog.savePausedAlbum(in: storage)
      let store = PlayerStore(
        storage: storage, vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
      await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
      await space.open()
      if let query = space.libraryOptions { await space.library.prepare(query) }
      player = store
    }
  }

  #Preview("Books — Reading, progress unavailable then empty on retry") {
    ReadingUnavailablePreview()
  }

  struct ReadingUnavailablePreview: View {
    @State private var space = MediaSpace(
      section: .books, service: try! JellyfinClient(
        connection: Connection(server: ServerAddress("https://example.invalid"),
          userID: "preview", username: "Preview"),
        token: "preview", deviceID: "preview", transport: ReadingServer()))

    var body: some View {
      MediaLibraryPreview(space: space).task {
        await space.open()
        if let library = space.selected {
          space.configure(MediaQuery(library: library, bookTab: .reading), on: .library)
        }
      }
    }

    private actor ReadingServer: HTTPTransport {
      private var unavailable = true

      func send(_ request: URLRequest) async throws -> HTTPReply {
        if request.url?.lastPathComponent == "UserViews" {
          return HTTPReply(
            data: Data(#"{"Items":[{"Type":"UserView","Name":"Books","CollectionType":"books","Id":"shelf"}]}"#.utf8),
            status: 200)
        }
        if unavailable, request.url?.query?.contains("Filters=IsResumable") == true {
          unavailable = false
          throw URLError(.notConnectedToInternet)
        }
        return HTTPReply(data: Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8), status: 200)
      }
    }
  }

  #Preview("Movies — page two fails once, retry below the list") {
    @Previewable @State var space = MediaSpace(
      section: .movies, service: try! JellyfinClient(
        connection: Connection(server: ServerAddress("https://example.invalid"),
          userID: "preview", username: "Preview"),
        token: "preview", deviceID: "preview", transport: MoviePagePreview()))
    MediaLibraryPreview(space: space).task {
      space.layout = .list
      await space.open()
    }
  }

  private actor MoviePagePreview: HTTPTransport {
    private var failed = false

    func send(_ request: URLRequest) async throws -> HTTPReply {
      let result: [String: Any]
      if request.url?.lastPathComponent == "UserViews" {
        result = ["Items": [
          ["Type": "CollectionFolder", "Name": "Films", "CollectionType": "movies", "Id": "films"]
        ]]
      } else {
        let next = request.url?.query?.contains("StartIndex=2") == true
        if next && !failed {
          failed = true
          throw URLError(.notConnectedToInternet)
        }
        let titles = next ? ["Breakwater"] : ["Dawn", "Headland"]
        result = ["Items": titles.map { ["Type": "Movie", "Name": $0, "Id": $0] },
          "StartIndex": next ? 2 : 0, "TotalRecordCount": 3]
      }
      return HTTPReply(data: try JSONSerialization.data(withJSONObject: result), status: 200)
    }
  }

  #Preview("Movies — favorite dramas by release date") {
    @Previewable @State var space = MediaSpace(
      section: .movies, service: FixtureCatalog(
        source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
    MediaLibraryPreview(space: space).task {
      await space.open()
      guard let library = space.selected else { return }
      space.configure(MediaQuery(
        library: library, sort: .released, favorites: true, genre: .init(id: "Drama", name: "Drama")),
        on: .library)
    }
  }
#endif

struct MediaLoad: Equatable {
  let request: MediaQuery
  let refresh: Int
}

struct MediaNextPage: View {
  let browser: MediaBrowser
  let offset: Int

  var body: some View {
    Skeleton().frame(height: AppSize.thumbnail).task(id: offset) {
      if let query = browser.query, query.bookTab == .finished {
        Task {
          guard browser.query == query, browser.nextOffset == offset, browser.phase == .ready else { return }
          await browser.more()
        }
      } else {
        await browser.more()
      }
    }
  }
}

struct MediaPagedGrid: View {
  let space: MediaSpace
  let browser: MediaBrowser
  let layout: MediaLayout
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void

  var body: some View {
    let action = browser.pageAction
    if case .retryFirst(let message) = action { retry(message) }
    if !browser.items.isEmpty {
      MediaGrid(section: space.section, layout: layout) {
        ForEach(browser.items) { item in
          let place = item.isBook ? space.localPlace(for: item) : nil
          let progress = item.kind == .book ? place?.bookProgress : nil
          MediaItemButton(item: item, space: space, source: browser, open: open, bookProgress: progress) {
            MediaTile(item: item, space: space, layout: layout, artwork: artwork,
              position: place?.position, bookProgress: progress)
          }
        }
        if case .loadMore(let next) = action {
          MediaNextPage(browser: browser, offset: next)
        }
      }
    }
    if case .retryMore(let message) = action { retry(message) }
  }

  private func retry(_ message: String) -> some View {
    RetryNotice(message: message) { Task { await browser.retry() } }.pagePadding()
  }
}

struct MediaResultsView: View {
  @Bindable var space: MediaSpace
  let browser: MediaBrowser
  let page: MediaTab
  let request: MediaQuery
  let artwork: MediaArtwork
  @Binding var layout: MediaLayout
  @Binding var anchor: String?
  let focused: FocusState<Bool>.Binding
  let open: (LibraryMedia) -> Void
  @State private var pinched = false
  @State private var showingOptions = false
  @State private var loadedBookLibrary: String?
  @State private var bookmarkRefresh = UUID()
  @State private var bookmarkSelection: LibraryBookmarkSelection?

  private enum Surface {
    case catalog, index, folders, bookmarks
  }

  private var discovering: Bool {
    page == .search && request.text.isEmpty && !request.filtered
  }
  private var photoLibrary: Bool { page == .library && section == .photos }
  private var surface: Surface {
    if discovering { return .index }
    if photoLibrary {
      switch space.photoTab {
      case .all: return .catalog
      case .folders: return .folders
      case .years: return .index
      }
    }
    if section == .books {
      if page == .library, request.bookTab == .bookmarks { return .bookmarks }
      return request.bookTab.facet == nil ? .catalog : .index
    }
    return layout == .index ? .index : .catalog
  }
  private var finishedBooks: Bool {
    page == .library && section == .books && request.bookTab == .finished
  }
  private var showingTimeline: Bool { finishedBooks && space.finishedTimeline }
  private var gridLayout: MediaLayout { finishedBooks ? .grid : layout }
  private var section: MediaSection { space.section }
  private var needsDirectory: Bool { request.credit != nil || request.bookFormat != nil }
  private var waiting: Bool {
    if browser.query != request { return true }
    guard browser.items.isEmpty else { return false }
    if browser.phase == .opening { return true }
    if request.bookTab == .reading { return space.readingPending }
    return finishedBooks && !space.finishedFailed && loadedBookLibrary != request.library.id
  }

  var body: some View {
    let surface = self.surface
    let refresh = browser.refreshToken
    let load = surface == .catalog ? MediaLoad(request: request, refresh: refresh) : nil
    let showCredits = section == .books && page == .search && !request.filtered
    let fetchDirectory = showCredits || (needsDirectory && surface != .bookmarks)
    return ScrollView {
      if showCredits {
        BookCreditLinks(space: space, text: request.text) { credit in
          focused.wrappedValue = false
          space.searchText = ""
          space.configure(MediaQuery(library: request.library, credit: credit), on: page)
        }
      }
      switch surface {
      case .bookmarks:
        BookLibraryBookmarks(space: space, artwork: artwork, refresh: bookmarkRefresh) {
          bookmarkSelection = $0
        }
      case .folders:
        FolderLinks(space: space, artwork: artwork).pagePadding()
      case .index:
        MediaIndexView(space: space, request: request, artwork: artwork, search: discovering) { query in
          focused.wrappedValue = false
          space.configure(query, on: page)
        }
        .task(id: refresh) {
          if !discovering || section != .photos { await space.loadIndex() }
        }
      case .catalog:
        if page == .search, section == .photos, !request.text.isEmpty {
          FolderLinks(space: space, artwork: artwork, search: request.text).pagePadding()
        }
        results
      }
    }
    .task(id: load) {
      guard let load else { return }
      await browser.prepare(load.request, debounce: page == .search && !load.request.text.isEmpty)
    }
    .task(id: request.library.id) {
      if section == .books {
        await space.loadPlaces(space.access)
        if !Task.isCancelled { loadedBookLibrary = request.library.id }
      }
    }
    .task(id: request.bookTab == .reading ? refresh : nil) {
      if request.bookTab == .reading { await space.loadReading() }
    }
    .task(id: fetchDirectory ? refresh : nil) {
      if fetchDirectory { await space.loadBookDirectory() }
    }
    .accessibilityIdentifier("media-results")
    .simultaneousGesture(
      MagnifyGesture(minimumScaleDelta: 0.15)
        .onEnded { value in
          if layout == .wall && value.magnification > 1.15 {
            layout = .grid
          } else if layout == .grid && value.magnification < 0.85 {
            layout = .wall
          } else {
            return
          }
          pinched.toggle()
        },
      isEnabled: surface == .catalog && !finishedBooks && (layout == .grid || layout == .wall)
    )
    .selectionHaptic(trigger: pinched)
    .scrollPosition(id: surface == .catalog ? $anchor : .constant(nil), anchor: .top)
    .scrollDismissesKeyboard(.interactively)
    .pageScrollEdges()
    .revealAfterLoading(
      waiting: surface == .catalog && waiting,
      populated: surface == .catalog && !browser.items.isEmpty)
    .refreshable {
      await space.open(refresh: true)
      if surface == .bookmarks { bookmarkRefresh = UUID(); return }
      guard space.selected == request.library else { return }
      if section == .books { await space.loadPlaces(space.access) }
    }
    .toolbarVisibility(.hidden, for: .navigationBar)
    .pageBar(.top) { header }
    .sheet(isPresented: $showingOptions) {
      MediaSortSheet(space: space, request: request, reset: reset)
    }
    .navigationDestination(item: $bookmarkSelection) { selection in
      LibraryBookmarkReader(selection: selection, source: space, artwork: artwork)
    }
    .onChange(of: bookmarkSelection) { if bookmarkSelection == nil { bookmarkRefresh = UUID() } }
    .onChange(of: space.searchText) {
      if page == .search { anchor = nil }
    }
  }

  @ViewBuilder private var header: some View {
    BrowseToolbar {
      if page == .search {
        MediaSearchField(
          title: "Search \(section.rawValue.lowercased())", text: $space.searchText,
          focused: focused
        ).frame(maxWidth: 360)
      } else if hasTools {
        libraryTools
      } else {
        Spacer(minLength: 0)
      }
    }
    .background { Color.clear.modifier(MusicFocusDismissal(focused: focused, isCurrent: { page == .search })) }
    if !discovering {
      if page == .library, section == .books, surface != .bookmarks, space.libraries.count > 1 {
        MediaLibraryName(space: space, title: request.library.title).pageControlLabel().pagePadding()
      }
      controls
      if surface == .catalog && (request.hasFacetFilters || changedOrder) { filterBar }
    }
  }

  private var controls: some View {
    LibraryControlRow {
      if section == .books, page == .library {
        LibraryCategoryTabs(choices: BookTab.allCases, selection: request.bookTab,
          idPrefix: "book-tab-", title: \.rawValue) { tab in
          update {
            $0.bookTab = tab
            if tab == .audio { $0.bookFormat = nil }
            if tab == .finished { $0.playback = .any }
            if tab == .audio || request.bookTab == .audio {
              $0.kind = nil
              $0.playback = .any
            }
          }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Browse books")
        .accessibilityIdentifier("book-category-tabs")
      } else if photoLibrary {
        LibraryCategoryTabs(
          choices: PhotoTab.allCases, selection: space.photoTab, idPrefix: "photo-tab-",
          title: \.rawValue
        ) { space.photoTab = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("Browse photos")
      } else {
        HStack(spacing: AppSpacing.compact) {
          if page == .library {
            MediaLibraryName(space: space, title: "Library")
          } else {
            Text("Results").font(AppType.section)
          }
          if surface == .catalog, browser.query == request, let total = browser.total, total > 0 {
            Text(total.formatted()).font(AppType.primary).changingCount(total).foregroundStyle(AppColor.supporting)
              .lineLimit(1)
          }
        }.pageControlLabel()
        Spacer(minLength: 0)
      }
      if page == .search && hasTools { libraryTools }
    }
  }

  private var hasTools: Bool {
    surface == .catalog || (surface == .index && section != .books && !photoLibrary)
  }

  private var libraryTools: some View {
    LibraryControlGroup {
      if surface == .catalog, page == .library {
        LibraryFavoriteToggle(selected: request.favorites, identifier: "media-favorites") {
          update { $0.favorites.toggle() }
        }
        LibraryFilterButton(
          active: request.hasFacetFilters, title: finishedBooks ? "Filter" : "Sort and filter",
          value: request.summary, identifier: "media-options"
        ) { showingOptions = true }
      }
      if finishedBooks {
        LibraryLayoutPicker(
          selection: space.finishedTimeline, choices: [true, false],
          title: { $0 ? "Timeline" : "Grid" },
          symbol: { $0 ? "list.bullet" : "square.grid.2x2" }
        ) { space.finishedTimeline = $0 }
          .accessibilityIdentifier("finished-layout")
      } else {
        MediaLayoutControl(
          layout: $layout, section: section, allowsIndex: page == .library && !photoLibrary && section != .books)
      }
    }
  }

  private var filterBar: some View {
    LibraryFilterBar(reset: reset, resetTitle: request.resetTitle) {
      if let format = request.bookFormat {
        chip(format.rawValue, "Format", "book-format-filter") { $0.bookFormat = nil }
      }
      if let credit = request.credit {
        LibraryFilterChip(title: credit.name, label: credit.role.rawValue,
          identifier: "book-credit-filter", edit: nil, remove: { update { $0.credit = nil } })
      }
      if let year = request.year {
        chip(String(year), "Year", "media-year-filter") { $0.year = nil }
      }
      if let genre = request.genre {
        chip(genre.name.genreTitle, "Genre", "media-genre-filter") { $0.genre = nil }
      }
      if let kind = request.kind {
        chip(kind.plural, "Type", "media-type-filter") { $0.kind = nil }
      }
      if request.playback != .any {
        chip(request.playback.rawValue, "Playback", "media-playback-filter") { $0.playback = .any }
      }
      if changedOrder {
        LibrarySortSummary(title: request.sort.title(for: section), identifier: "media-sort-summary") {
          showingOptions = true
        }
      }
    }.pagePadding()
  }

  private func chip(
    _ value: String, _ label: String, _ identifier: String, remove: @escaping (inout MediaQuery) -> Void
  ) -> some View {
    LibraryFilterChip(
      title: value, label: label, identifier: identifier,
      edit: page == .library ? { showingOptions = true } : nil, remove: { update(remove) })
  }

  private var changedOrder: Bool {
    page == .library && request.hasLibrarySortOverride
  }

  @ViewBuilder private var results: some View {
    let failedFinished = finishedBooks && space.finishedFailed
    let failedReading = request.bookTab == .reading && space.readingFailed
    if failedFinished {
      RetryNotice(message: "Couldn’t refresh finished books.") {
        Task { await space.loadFinished() }
      }.pagePadding()
    }
    if failedReading {
      RetryNotice(message: "Couldn’t check audiobook progress.") {
        Task { await space.loadReading() }
      }.pagePadding()
    }
    if needsDirectory, space.directoryFailed {
      RetryNotice(message: "Couldn’t check book details.") {
        Task { await space.loadBookDirectory() }
      }.pagePadding()
    } else if waiting || (needsDirectory && space.bookDirectory == nil) {
      if showingTimeline {
        FinishedTimelinePlaceholder()
      } else {
        MediaGridPlaceholder(section: section, layout: gridLayout)
      }
    } else if browser.items.isEmpty && browser.phase == .ready {
      if !failedFinished && !failedReading { emptyResults }
    } else if showingTimeline {
      FinishedTimeline(space: space, browser: browser, artwork: artwork, open: open)
        .padding(.bottom, AppSpacing.block)
    } else {
      MediaPagedGrid(space: space, browser: browser, layout: gridLayout, artwork: artwork, open: open)
        .padding(.bottom, AppSpacing.block)
    }
  }

  @ViewBuilder private var emptyResults: some View {
    if request.filtered {
      ContentUnavailableView {
        Label("No matches", systemImage: "line.3.horizontal.decrease")
      } actions: {
        Button(request.resetTitle, systemImage: "arrow.counterclockwise", action: reset)
      }
    } else if request.bookTab != .all {
      ContentUnavailableView(request.bookTab.emptyTitle, systemImage: "book",
        description: Text(request.bookTab.hint))
    } else if page == .search, !request.text.isEmpty {
      SearchRecovery(
        title: section == .photos ? "No matching photos or videos" : "No matches",
        message: section == .photos ? "Try another file or folder name."
          : "Try a different title in \(request.library.title)."
      ) {
        guard space.request(for: .search) == request else { return }
        space.searchText = ""
        focused.wrappedValue = true
      }.pagePadding()
    } else if section == .photos {
      PhotoEmptyState()
    } else {
      ContentUnavailableView("Library empty", systemImage: section.symbol,
        description: Text("Pull down to refresh \(request.library.title)."))
    }
  }

  private func reset() {
    update {
      let sort = $0.sort
      $0 = $0.resettingFilters(on: page)
      if finishedBooks { $0.sort = sort }
    }
  }

  private func update(_ change: (inout MediaQuery) -> Void) {
    space.editFilters(in: request.library, on: page, change)
  }
}

extension LibraryMedia.Kind {
  var plural: String {
    switch self {
    case .movie: "Movies"
    case .book: "Books"
    case .audioBook: "Audiobooks"
    case .video: "Videos"
    case .photo: "Photos"
    }
  }
}

struct MediaLayoutControl: View {
  @Binding var layout: MediaLayout
  let section: MediaSection
  var allowsIndex = true

  var body: some View {
    LibraryLayoutPicker(
      selection: layout, choices: MediaLayout.allCases.filter { allowsIndex || $0 != .index },
      title: title, symbol: symbol
    ) { layout = $0 }
      .accessibilityIdentifier("media-layout")
  }

  private func symbol(_ option: MediaLayout) -> String {
    switch option {
    case .list: "list.bullet"
    case .grid: "square.grid.2x2"
    case .wall: "square.grid.3x3"
    case .index: "square.stack.3d.up"
    }
  }

  private func title(_ option: MediaLayout) -> String {
    switch (option, section) {
    case (.wall, .movies): "Poster wall"
    case (.wall, .photos): "Contact sheet"
    case (.wall, .books): "Bookshelf"
    case (.index, _): "Years and genres"
    default: option.rawValue
    }
  }
}
