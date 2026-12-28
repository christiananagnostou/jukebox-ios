import SwiftUI

#if DEBUG
  #Preview("Music Library — fitted sort and release year drawers") {
    MusicDrawerPreview()
  }

  #Preview("Music Library — active decade and sort order, large RTL") {
    MusicDrawerPreview()
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
      .preferredColorScheme(.light)
  }

  private struct MusicDrawerPreview: View {
    @State private var browser = MusicBrowser(
      service: FixtureCatalog.preview(singleLibrary: true),
      preferences: CatalogBrowsePreferences(
        years: CatalogYearRange(lower: 1990, upper: 1999)!, sorts: [.albums: .recentlyAdded]))
    @State private var showing = false

    var body: some View {
      Button("Sort & filter") { showing = true }
        .task {
          await browser.start()
          showing = true
        }
        .sheet(isPresented: $showing) {
          MusicBrowseSheetView(
            browser: browser,
            input: MusicBrowseSheet(owner: browser.scope, category: browser.category, screen: .sort),
            timeline: false)
        }
    }
  }
#endif

struct MusicBrowseSheet: Identifiable {
  enum Screen { case sort, years }
  let owner: UUID
  let category: MusicCategory
  let screen: Screen
  var id: UUID { owner }
}

extension CatalogSort {
  func title(for category: MusicCategory) -> String {
    guard category == .artists else { return label }
    return self == .title ? "Name A–Z" : "Name Z–A"
  }

  fileprivate var symbol: String {
    switch self {
    case .title: "arrow.down"
    case .titleDescending: "arrow.up"
    case .artist: "person"
    case .album: "square.stack"
    case .year: "calendar"
    case .recentlyAdded: "clock"
    }
  }
}

struct ActiveMusicFilters: View {
  let browser: MusicBrowser
  let timeline: Bool
  let show: (MusicBrowseSheet.Screen) -> Void

  var body: some View {
    let options = browser.options
    let ordered = !timeline && options.sort != .title
    if !options.years.isAll || ordered {
      LibraryFilterBar(reset: browser.resetBrowseOptions) {
        if !options.years.isAll {
          LibraryFilterChip(
            title: options.years.label, label: "Release year", identifier: "music-year-filter",
            edit: { show(.years) }, remove: { browser.setReleaseYears(.all) })
        }
        if ordered {
          LibrarySortSummary(
            title: options.sort.title(for: browser.category), identifier: "music-sort-summary"
          ) { show(.sort) }
        }
      }.pagePadding()
    }
  }
}

struct MusicBrowseSheetView: View {
  let browser: MusicBrowser
  let input: MusicBrowseSheet
  let timeline: Bool
  @Environment(\.dismiss) private var dismiss

  private var current: Bool {
    browser.metadataIsCurrent && browser.scope == input.owner && browser.category == input.category
      && browser.libraryCollection == nil
  }

  var body: some View {
    Group {
      switch input.screen {
      case .sort: sort
      case .years:
        PageDrawer { releaseYears.navigationTitle("Release year").pageHeader() }
          .fittedDrawer()
      }
    }
    .onChange(of: current) { _, valid in if !valid { dismiss() } }
  }

  private var sort: some View {
    LibrarySortSheet(
      title: input.category == .artists ? "Sort artists" : "Sort & filter",
      identifier: "music-browse-sheet", closeID: "close-browse-sheet",
      canReset: { current && browser.options != CatalogBrowseOptions() },
      reset: { if current { browser.resetBrowseOptions() } }
    ) {
      if input.category != .artists {
        Section(header: Text("Filter by").foregroundStyle(AppColor.supporting)) {
          LibraryFilterLink(title: "Release year", symbol: "calendar",
            value: browser.options.years.label, identifier: "browse-release-years") { releaseYears }
        }
      }
      Section {
        ForEach(CatalogSort.choices(for: input.category)) { choice in sortRow(choice) }
      } header: {
        if input.category != .artists { Text("Sort by").foregroundStyle(AppColor.supporting) }
      }
    }
  }

  private func sortRow(_ choice: CatalogSort) -> some View {
    LibraryChoice(
      title: choice.title(for: input.category), symbol: choice.symbol,
      selected: browser.options.sort == choice, identifier: "browse-sort-" + choice.rawValue
    ) {
      guard current else { return }
      var updated = browser.options
      updated.sort = choice
      browser.selectOptions(updated)
    }
  }

  private var releaseYears: some View {
    ScrollView {
      if current {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          if let years = browser.releaseYears, !years.values.isEmpty {
            ReleaseYearControl(
              years: years, selection: browser.options.years,
              isCurrent: { current },
              commit: browser.setReleaseYears)
            resultCount
          } else {
            yearStatus
          }
        }.pagePadding().padding(.vertical, AppSpacing.group)
      }
    }
    .drawerContent()
    .accessibilityIdentifier("music-year-sheet")
    .themeCanvas()
    .toolbar {
      LibraryDoneItem(identifier: "close-browse-sheet", sheetDismiss: dismiss)
    }
    .task(id: input.owner) { if current { browser.loadYears(scope: input.owner) } }
  }

  @ViewBuilder private var resultCount: some View {
    let window = browser.window
    if !timeline, browser.resultsAreCurrent,
      !window.loading, window.error == nil, window.endOffset == window.items.count
    {
      let count = window.items.count
      let noun = input.category == .albums
        ? (count == 1 ? "album" : "albums") : (count == 1 ? "song" : "songs")
      let prefix = browser.options.favoritesOnly ? "Favorites · " : ""
      Text("\(prefix)\(count) \(noun)").font(AppType.notice).foregroundStyle(AppColor.supporting)
        .changingCount(count).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("music-year-count")
    }
  }

  private var yearStatus: some View {
    VStack(spacing: AppSpacing.group) {
      if !browser.options.years.isAll {
        Button("Show all years") {
          if current { browser.setReleaseYears(.all) }
        }.frame(minHeight: AppSize.sheetTarget)
      }
      if browser.yearsError {
        Button("Retry release years") {
          if current { browser.loadYears(scope: input.owner) }
        }.frame(minHeight: AppSize.sheetTarget).accessibilityIdentifier("browse-years-retry")
      } else if browser.releaseYears == nil {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))]) {
          ForEach(0..<8) { _ in
            RoundedRectangle(cornerRadius: AppRadius.panel).fill(AppColor.placeholder).frame(height: AppSize.sheetTarget)
          }
        }.accessibilityHidden(true)
      } else {
        Text("No dated releases").foregroundStyle(AppColor.supporting)
      }
    }
  }
}

#if DEBUG
  #Preview("Library loading — six song rows") {
    MusicBrowseSkeleton(category: .songs, layout: .list).pagePadding()
  }
  #Preview("Library loading — large artist grid, RTL") {
    ScrollView { MusicBrowseSkeleton(category: .artists, layout: .grid).pagePadding() }
      .environment(\.dynamicTypeSize, .accessibility3)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Library — artist captions at large text") {
    HStack(alignment: .top, spacing: AppSpacing.group) {
      CatalogLoadingLabels(category: .artists)
      CatalogArtistName(title: "North Window", context: .inactive)
    }.pagePadding().environment(\.dynamicTypeSize, .accessibility3)
  }
#endif

struct MusicBrowseSkeleton: View {
  let category: MusicCategory
  let layout: CatalogLayout
  @Environment(\.dynamicTypeSize) private var typeSize

  private var radius: CGFloat {
    switch category {
    case .artists: 1000
    case .albums: AppRadius.album
    case .songs: AppRadius.artwork
    }
  }

  var body: some View {
    if layout == .grid {
      let metrics = CatalogItemMetrics(category: category, typeSize: typeSize)
      let column = GridItem(.adaptive(minimum: metrics.minimumWidth), spacing: metrics.columnGap)
      LazyVGrid(columns: [column], spacing: metrics.rowGap) {
        ForEach(0..<9) { _ in
          VStack(alignment: .leading, spacing: 0) {
            Skeleton(radius: radius).aspectRatio(1, contentMode: .fit)
            CatalogLoadingLabels(category: category, layout: .grid)
              .padding(.top, AppSpacing.compact)
              .frame(height: metrics.cardDetails, alignment: .topLeading)
          }
        }
      }.accessibilityHidden(true).allowsHitTesting(false)
    } else {
      CatalogLoadingRows(category: category, rows: 6, spacing: 0)
    }
  }
}

struct CatalogPagingScroll: ViewModifier {
  let browser: MusicBrowser
  let scope: UUID
  let category: MusicCategory?
  let query: String
  let revision: UUID?
  @State private var visibleIDs = Set<String>()
  @State private var gesture = CatalogPagingGesture()
  func body(content: Content) -> some View {
    content
      .onScrollPhaseChange { _, phase in
        gesture.phase(active: phase == .interacting || phase == .decelerating)
      }
      .onScrollGeometryChange(for: Int.self) {
        Int(($0.contentOffset.y / 32).rounded(.down))
      } action: { old, new in
        gesture.movement(from: old, to: new)
        admit()
      }
      .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.1) { ids in
        visibleIDs = Set(ids)
        admit()
      }
      .onChange(of: revision) { _, _ in
        gesture = CatalogPagingGesture()
        visibleIDs = []
      }
  }
  private func admit() {
    guard browser.metadataIsCurrent, browser.scope == scope, browser.normalizedSearch == query,
      let category, browser.category == category, browser.window.revision == revision,
      gesture.direction != .stationary
    else { return }
    let window = browser.window
    let visible = visibleIDs.lazy.compactMap { window.index(of: $0) }
    let target = gesture.direction == .later ? visible.max() : visible.min()
    if let target,
      browser.boundaryVisibilityChanged(
        id: window.items[target].id, visible: true, scope: scope, category: category, query: query,
        revision: window.revision, direction: gesture.direction)
    {
      gesture.admitted()
    }
  }
}
struct CatalogPageContinuation: View {
  let browser: MusicBrowser
  let scope: UUID
  let category: MusicCategory
  let query: String
  let revision: UUID
  var body: some View {
    let state = browser.isSearch ? browser.searchWindow(category) : browser.window
    if browser.metadataIsCurrent && browser.scope == scope && browser.normalizedSearch == query
      && state.revision == revision && state.needsExplicitContinuation
      && (!browser.isSearch || browser.searchCategory != nil || state.currentPageHasOmittedRows)
    {
      HStack {
        if state.hasEarlier { button("Earlier", direction: .earlier) }
        Spacer(minLength: 16)
        if state.hasNext { button("Continue", direction: .later) }
      }.buttonStyle(MusicButtonStyle())
    }
  }
  private func button(_ label: String, direction: CatalogPagingDirection) -> some View {
    Button {
      browser.continueListing(
        direction, scope: scope, category: category, query: query, revision: revision)
    } label: {
      Text(label).font(AppType.control).frame(minHeight: AppSize.target)
    }.accessibilityLabel(label + " " + category.rawValue.lowercased())
  }
}
