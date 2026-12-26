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
        } else if space.section == .books {
          MediaPlaceholders(section: .books, page: .library, layout: .grid)
        }
      }.tint(AppColor.tint)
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
          Skeleton().frame(height: 56).task(id: next) { await browser.more() }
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

  private var discovering: Bool {
    page == .search && request.text.isEmpty && !request.filtered
  }
  private var photoLibrary: Bool { page == .library && section == .photos }
  private var showingIndex: Bool {
    if discovering { return true }
    if photoLibrary { return space.photoTab != .all }
    if section == .books { return request.bookTab.facet != nil }
    return layout == .index
  }
  private var section: MediaSection { space.section }
  private var needsDirectory: Bool { request.credit != nil || request.bookFormat != nil }
  private var waiting: Bool {
    browser.query != request || (browser.items.isEmpty && browser.phase == .opening)
  }

  var body: some View {
    ScrollView {
      if section == .books, page == .search, !request.filtered {
        BookCreditLinks(space: space, text: request.text) { credit in
          focused.wrappedValue = false
          space.searchText = ""
          space.configure(MediaQuery(library: request.library, credit: credit), on: page)
        }
      }
      if photoLibrary && space.photoTab == .folders {
        FolderLinks(space: space, artwork: artwork).pagePadding()
      } else if showingIndex {
        MediaIndexView(space: space, request: request, artwork: artwork, search: discovering) { query in
          focused.wrappedValue = false
          space.configure(query, on: page)
        }
      } else {
        if page == .search, section == .photos, !request.text.isEmpty {
          FolderLinks(space: space, artwork: artwork, search: request.text).pagePadding()
        }
        results
      }
    }
    .task(id: showingIndex ? nil : MediaLoad(request: request, refresh: browser.refreshToken)) {
      guard !showingIndex else { return }
      await browser.prepare(request, debounce: page == .search && !request.text.isEmpty)
    }
    .task(id: request.library.id) {
      if section == .books { await space.loadPlaces(space.access) }
    }
    .task(id: request.bookTab) {
      if request.bookTab == .reading { await space.loadReading() }
    }
    .task(id: needsDirectory) {
      if needsDirectory { await space.loadBookDirectory() }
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
      isEnabled: !showingIndex && (layout == .grid || layout == .wall)
    )
    .selectionHaptic(trigger: pinched)
    .scrollPosition(id: showingIndex ? .constant(nil) : $anchor, anchor: .top)
    .scrollDismissesKeyboard(.interactively)
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .revealAfterLoading(
      waiting: !showingIndex && waiting, populated: !showingIndex && !browser.items.isEmpty)
    .refreshable {
      await space.open(refresh: true)
      guard space.selected == request.library else { return }
      if section == .books {
        await space.loadPlaces(space.access)
        if request.bookTab == .reading { await space.loadReading() }
        if needsDirectory || page == .search { await space.loadBookDirectory() }
      }
      if showingIndex, !photoLibrary || space.photoTab == .years { await space.loadIndex() }
    }
    .safeAreaInset(edge: .top, spacing: 0) { header }
    .onChange(of: space.searchText) {
      if page == .search { anchor = nil }
    }
  }

  private var header: some View {
    VStack(spacing: 0) {
      if page == .search {
        MediaSearchField(
          title: "Search \(section.rawValue.lowercased())", text: $space.searchText,
          focused: focused
        ).pagePadding().padding(.top, AppSpacing.detail)
      }
      if page == .library, section == .books, space.libraries.count > 1 {
        MediaLibraryName(space: space, title: request.library.title).pagePadding()
      }
      if !discovering { controls }
      if !showingIndex && (request.hasFacetFilters || changedOrder) { filterBar }
    }.padding(.bottom, AppSpacing.compact)
      .sheet(isPresented: $showingOptions) {
        MediaSortSheet(
          space: space, request: request, reset: request.filtered || changedOrder ? { reset() } : nil)
      }
  }

  private var controls: some View {
    HStack(spacing: AppSpacing.compact) {
      if section == .books, page == .library {
        LibraryCategoryTabs(choices: BookTab.allCases, selection: request.bookTab,
          idPrefix: "book-tab-", title: \.rawValue) { tab in
          update {
            $0.bookTab = tab
            if tab == .audio { $0.bookFormat = nil }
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
        if page == .library {
          MediaLibraryName(space: space, title: "Library")
        } else {
          Text("Results").font(AppType.section)
        }
        if !showingIndex, browser.query == request, let total = browser.total, total > 0 {
          Text(total.formatted()).font(AppType.primary).changingCount(total).foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      if !showingIndex || (section != .books && !photoLibrary) {
        LibraryControlGroup {
          if !showingIndex, page == .library {
            LibraryFavoriteToggle(selected: request.favorites, identifier: "media-favorites") {
              update { $0.favorites.toggle() }
            }
            LibraryFilterButton(
              active: request.hasFacetFilters, title: "Sort and filter",
              value: request.summary, identifier: "media-options"
            ) { showingOptions = true }
          }
          MediaLayoutControl(
            layout: $layout, section: section, allowsIndex: page == .library && !photoLibrary && section != .books)
        }
      }
    }.pagePadding().padding(.top, AppSpacing.detail)
  }

  private var filterBar: some View {
    LibraryFilterBar(reset: reset) {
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
    page == .library && request.sort != section.defaultSort(on: page)
  }

  @ViewBuilder private var results: some View {
    if request.bookTab == .reading, space.readingFailed {
      RetryNotice(message: "Couldn’t check audiobook progress.") {
        Task { await space.loadReading() }
      }.pagePadding()
    }
    if needsDirectory, space.directoryFailed {
      RetryNotice(message: "Couldn’t check book details.") {
        Task { await space.loadBookDirectory() }
      }.pagePadding()
    } else if waiting || (needsDirectory && space.bookDirectory == nil) {
      MediaGridPlaceholder(section: section, layout: layout)
    } else if browser.items.isEmpty && browser.phase == .ready {
      if request.filtered {
        ContentUnavailableView {
          Label("No matches", systemImage: "line.3.horizontal.decrease")
        } actions: {
          Button("Reset filters and sort", systemImage: "arrow.counterclockwise", action: reset)
        }
      } else if request.bookTab != .all {
        ContentUnavailableView(request.bookTab.emptyTitle, systemImage: "book",
          description: Text(request.bookTab.hint))
      } else if page == .search {
        if section == .photos {
          Text("No matching photos or videos").font(AppType.primary).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).padding(.vertical, AppSpacing.section)
        } else {
          ContentUnavailableView.search(text: request.text)
        }
      } else {
        ContentUnavailableView("Library empty", systemImage: section.symbol)
      }
    } else {
      MediaPagedGrid(space: space, browser: browser, layout: layout, artwork: artwork, open: open)
        .padding(.bottom, AppSpacing.block)
    }
  }

  private func reset() {
    update { $0 = $0.resettingFilters(on: page) }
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
    case .index: section == .games ? "opticaldisc" : "square.stack.3d.up"
    }
  }

  private func title(_ option: MediaLayout) -> String {
    switch (option, section) {
    case (.wall, .movies): "Poster wall"
    case (.wall, .photos): "Contact sheet"
    case (.wall, .books): "Bookshelf"
    case (.wall, .games): "Compact"
    case (.index, .games): "Formats"
    case (.index, _): "Years and genres"
    default: option.rawValue
    }
  }
}
