import SwiftUI

#if DEBUG
  #Preview("Wide rail — Music Search — no available library") {
    MusicSearchPage.placeholder(MusicBrowser(service: OfflineCatalog([]))) {}
  }
  #Preview("Wide rail — Music Search — North Window across categories") {
    MusicSearchPreview(historyUnavailable: false)
  }
  #Preview("Wide rail — Music Search — recent artist unavailable") {
    MusicSearchPreview(historyUnavailable: true)
  }
  struct MusicSearchPreview: View {
    let historyUnavailable: Bool
    @State private var store = PlayerStore.preview()
    @State private var search: MusicBrowser?
    @FocusState private var focused: Bool
    @State private var positions = SearchResultPositions()
    var body: some View {
      NavigationStack {
        GeometryReader { canvas in
          if let search {
            MusicSearchPage(
              store: store, model: search, open: { _, _, _ in }, focused: $focused,
              canvas: canvas.frame(in: .global), positions: positions, isCurrent: { true })
          }
        }
      }.tint(AppColor.tint).task {
        await store.enterFixture(
          service: FixtureCatalog(
            source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
            catalogFailure: historyUnavailable ? .unavailable : nil, singleLibrary: true))
        await store.browser?.loadLibraries()
        search = store.browser?.searchBrowser()
        if historyUnavailable {
          search?.readSearchHistory = { library in
            [RecentSearchIdentity(library: library, category: .artists, id: "fixture-artist-0")!]
          }
        } else {
          search?.updateSearchText("North Window")
        }
      }
    }
  }
#endif

private struct MusicSearchOpening: View {
  @FocusState private var focused: Bool

  var body: some View {
    ScrollView {
      CatalogLoadingRows().pagePadding().padding(.top, AppSpacing.compact)
    }
    .scrollDisabled(true)
    .browseBar {
      MusicSearchHeader(model: nil, focused: $focused, isCurrent: { false })
        .disabled(true).accessibilityHidden(true)
    }
    .themeCanvas().navigationTitle("").pageHeader()
  }
}

private struct MusicSearchHeader: View {
  let model: MusicBrowser?
  let focused: FocusState<Bool>.Binding
  let isCurrent: () -> Bool

  var body: some View {
    MediaSearchField(
      title: "Search music",
      text: Binding(get: { model?.searchText ?? "" }, set: { if isCurrent() { model?.updateSearchText($0) } }),
      focused: focused, isCurrent: isCurrent
    ).browseToolbar
    LibraryControlRow {
      LibraryCategoryTabs(
        choices: [nil, .songs, .artists, .albums], selection: model?.searchCategory,
        idPrefix: "search-filter-", title: { $0?.rawValue ?? "All" }
      ) { category in
        guard isCurrent() else { return }
        focused.wrappedValue = false
        model?.selectSearchCategory(category)
      }
    }
    .modifier(MusicFocusDismissal(focused: focused, isCurrent: isCurrent))
    .accessibilityElement(children: .contain).accessibilityIdentifier("search-browse-controls")
  }
}

struct MusicSearchPage: View {
  @ViewBuilder static func placeholder(_ browser: MusicBrowser, start: @escaping @MainActor () -> Void)
    -> some View
  {
    if browser.authorizedLibrary == nil && !browser.awaitingMusicLibrary {
      LibraryStatus(browser: browser).pagePadding()
    } else {
      MusicSearchOpening().task(id: browser.scope) { start() }
    }
  }

  let store: PlayerStore
  let model: MusicBrowser
  let open: (MusicItem, MusicBrowser, Namespace.ID?) -> Void
  @Namespace private var artwork
  let focused: FocusState<Bool>.Binding
  let canvas: CGRect
  let positions: SearchResultPositions
  let isCurrent: () -> Bool
  var body: some View {
    let owner = model.scope
    let query = model.normalizedSearch
    let categories = model.searchCategories
    let hasResults = categories.contains { !model.searchWindow($0).items.isEmpty }
    let focusIsCurrent = { isCurrent() && model.scope == owner }
    let current = {
      focusIsCurrent() && model.normalizedSearch == query && model.metadataIsCurrent
    }
    let context = SearchResultPositions.Context(
      scope: owner, query: query, filter: model.searchCategory)
    BrowseScrollViewport(canvas: canvas) { insets, readableHeight in
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.block) {
          if let error = model.libraryError {
            RetryNotice(message: error) { Task { await model.loadLibraries() } }
          } else if query.isEmpty {
            recentSelections(owner: owner, current: focusIsCurrent)
          } else {
            if let category = model.searchCategory {
              if model.visibleSearchCategories.contains(category) {
                LazyVStack(alignment: .leading, spacing: AppSpacing.compact) {
                  sectionRows(category, owner: owner, query: query, current: current)
                }.scrollTargetLayout()
              }
            } else {
              ForEach(model.visibleSearchCategories) { category in
                VStack(alignment: .leading, spacing: 0) {
                  Button {
                    focused.wrappedValue = false
                    model.selectSearchCategory(category)
                  } label: {
                    ShelfTitle(title: category.rawValue)
                  }.buttonStyle(MusicButtonStyle())
                    .accessibilityLabel("See all " + category.rawValue.lowercased())
                    .accessibilityAddTraits(.isHeader)
                  VStack(alignment: .leading, spacing: AppSpacing.compact) {
                    sectionRows(category, owner: owner, query: query, current: current)
                  }
                }
              }
            }
            if !categories.isEmpty
              && categories.allSatisfy({
                let state = model.searchWindow($0)
                return state.loaded && !state.loading && state.items.isEmpty && state.error == nil
                  && !state.hasNext && !state.hasEarlier
              })
            {
              let category = model.searchCategory
              let library = model.libraries.first { $0.id == model.libraryID }?.title ?? "Music"
              SearchRecovery(
                title: "No matches",
                message: category.map { "No \($0.rawValue.lowercased()) matched in \(library)." }
                  ?? "Try a different song, artist or album in \(library).",
                actionTitle: category == nil ? "New search" : "Search all categories"
              ) {
                guard current(), model.searchCategory == category else { return }
                if category != nil {
                  focused.wrappedValue = false
                  model.selectSearchCategory(nil)
                } else {
                  model.updateSearchText("")
                  focused.wrappedValue = true
                }
              }
            }
            ForEach(categories) { category in
              let state = model.searchWindow(category)
              if state.loaded, state.items.isEmpty, let error = state.error {
                RetryNotice(message: category.rawValue + ": " + error) { model.loadSearch() }
              }
            }
          }
        }.pagePadding(
          onMarginTap: focused.wrappedValue
            ? { if focusIsCurrent() { focused.wrappedValue = false } } : nil
        ).padding(.top, AppSpacing.compact).padding(.bottom, AppSpacing.block)
          .frame(maxWidth: .infinity, minHeight: readableHeight, alignment: .topLeading)
          .modifier(MusicFocusDismissal(focused: focused, isCurrent: focusIsCurrent))
          .padding(.top, insets.top).padding(.bottom, insets.bottom)
      }.modifier(
        CatalogPagingScroll(
          browser: model, scope: owner, category: model.searchCategory, query: query,
          revision: model.searchCategory.map { model.searchWindow($0).revision })
      )
      .browseScrollMargins(insets)
      .scrollDismissesKeyboard(.interactively)
      .modifier(
        SearchScrollRestoration(context: context, positions: positions, isCurrent: focusIsCurrent)
      )
      .id(context)
      .accessibilityIdentifier("music-collection")
      .accessibilityValue(
        categories.contains { model.searchWindow($0).loading } ? "Results updating" : ""
      )
    }
    .contentShape(.interaction, .rect)
    .revealAfterLoading(
      waiting: !hasResults && categories.contains { model.needsSearchSkeleton($0) },
      populated: hasResults)
    .browseBar { MusicSearchHeader(model: model, focused: focused, isCurrent: focusIsCurrent) }
    .themeCanvas()
    .navigationTitle("").pageHeader()
    .task(id: model.scope) { _ = model.loadSearchRecents() }
    .onDisappear { if focusIsCurrent() { focused.wrappedValue = false } }
  }
  @ViewBuilder private func sectionRows(
    _ category: MusicCategory, owner: UUID, query: String, current: @escaping () -> Bool
  ) -> some View {
    let state = model.searchWindow(category)
    let items = state.items.prefix(model.searchCategory == nil ? 5 : state.items.count)
    ForEach(items) { item in result(item, current: current).id(item.id) }
    CatalogPageContinuation(
      browser: model, scope: owner, category: category, query: query, revision: state.revision)
    if let error = state.error {
      RetryNotice(message: error) {
        if model.searchCategory == nil { model.loadSearch() } else { model.retryListing() }
      }
    }
    if model.needsSearchSkeleton(category) { CatalogLoadingRows(category: category) }
  }
  @ViewBuilder private func result(
    _ item: MusicItem, recent: Bool = false, current: @escaping () -> Bool
  ) -> some View {
    let action = CatalogAction(isCurrent: current, select: { select(item, action: $0) })
    switch item.catalogCategory {
    case .songs:
      CatalogSongRow(
        song: CatalogSong(
          store: store, track: item, selection: store.playbackSelection([item], library: model.authorizedLibrary),
          action: action, open: { if current() { open($0, model, nil) } },
          find: { value, category in
            guard current() else { return }
            _ = model.seedSearch(value, category: category, from: model, scope: model.scope)
          }),
        subtitle: recent ? "Song · " + item.artist : nil)
    case .albums:
      CatalogAlbumRow(
        store: store, album: item, browser: model, artwork: artwork, action: action,
        open: { open($0, model, $1) }, subtitle: recent ? "Album · " + item.artist : nil)
    case .artists:
      CatalogArtistRow(
        store: store, artist: item,
        origin: store.playbackOrigin(library: model.authorizedLibrary),
        open: { action.perform { open(item, model, nil) } }, subtitle: recent ? "Artist" : nil)
    case nil: EmptyView()
    }
  }
  private func select(_ item: MusicItem, action: () -> Void) {
    model.performSearchAction(
      scope: model.scope, library: model.authorizedLibrary, query: model.normalizedSearch,
      item: item
    ) {
      focused.wrappedValue = false
      action()
    }
  }
  @ViewBuilder private func recentSelections(owner: UUID, current: @escaping () -> Bool)
    -> some View
  {
    let items = model.searchRecents
    let needsRetry = model.searchRecentsNeedRetry
    if !items.isEmpty || needsRetry {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        ShelfTitle(title: "Recent searches", showsChevron: false)
          .accessibilityIdentifier("search-recents")
        ForEach(items, id: \.self) { item in
          let library = model.authorizedLibrary
          let rowIsCurrent = {
            current() && model.metadataIsCurrent(scope: owner, library: library)
              && model.normalizedSearch.isEmpty
          }
          HStack(spacing: AppSpacing.detail) {
            result(item, recent: true, current: rowIsCurrent)
            Button {
              guard rowIsCurrent() else { return }
              model.removeSearchRecent(item, scope: owner, library: library)
            } label: {
              MusicDismissLabel(title: "Remove from recent searches")
            }.buttonStyle(MusicButtonStyle())
              .accessibilityLabel("Remove \(item.title) from recent searches")
              .accessibilityIdentifier("remove-search-recent-" + item.id)
          }.accessibilityElement(children: .contain)
        }
        if needsRetry {
          RetryNotice(message: "Some recent searches couldn’t load.") {
            if current() { model.loadSearchRecents() }
          }.disabled(model.searchRecentsLoading)
        }
      }
    } else if model.searchRecentsLoading {
      CatalogLoadingRows(rows: 3)
    } else {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Search your music").font(AppType.section)
        Text("Songs, albums and artists").font(AppType.secondary).foregroundStyle(AppColor.supporting)
      }.padding(.top, AppSpacing.block).contentShape(.rect)
    }
  }
}

private struct SearchScrollRestoration: ViewModifier {
  let context: SearchResultPositions.Context
  let positions: SearchResultPositions
  let isCurrent: () -> Bool
  @State private var position = ScrollPosition()

  func body(content: Content) -> some View {
    content.scrollPosition($position)
      .onAppear {
        if let distance = positions.activate(context), distance > 0 {
          position.scrollTo(point: CGPoint(x: 0, y: distance))
        }
      }
      .onScrollPhaseChange { old, new, change in
        if new == .idle, old != .tracking, isCurrent() {
          let geometry = change.geometry
          positions.save(
            max(0, geometry.contentOffset.y + geometry.contentInsets.top), for: context)
        }
      }
  }
}

@MainActor final class SearchResultPositions {
  struct Context: Hashable {
    let scope: UUID
    let query: String
    let filter: MusicCategory?
  }
  private var active: Context?
  private var offsets: [MusicCategory?: CGFloat] = [:]

  func activate(_ context: Context) -> CGFloat? {
    if active?.scope != context.scope || active?.query != context.query { offsets.removeAll() }
    active = context
    return offsets[context.filter]
  }

  func save(_ offset: CGFloat, for context: Context) {
    guard active == context, offset.isFinite else { return }
    offsets[context.filter] = offset
  }
}
