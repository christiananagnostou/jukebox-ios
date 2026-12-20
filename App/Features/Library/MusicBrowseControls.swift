import SwiftUI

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
  let options: CatalogBrowseOptions
  let category: MusicCategory
  let timeline: Bool
  let show: (MusicBrowseSheet.Screen) -> Void
  let clearYears: () -> Void

  var body: some View {
    let ordered = !timeline && options.sort != .title
    if !options.years.isAll || ordered {
      ScrollView(.horizontal) {
        HStack(spacing: 12) {
          if !options.years.isAll {
            HStack(spacing: 0) {
              Button {
                show(.years)
              } label: {
                HStack(spacing: 4) {
                  Text(options.years.label).monospacedDigit()
                  Image(systemName: "chevron.down").font(.caption2)
                }
                .padding(.leading, 12).padding(.trailing, 7)
                .frame(minHeight: MusicUI.target).contentShape(.rect)
              }.accessibilityLabel("Release year").accessibilityValue(options.years.label)
                .accessibilityIdentifier("music-year-filter")
              Divider().frame(height: 16)
              Button(action: clearYears) {
                Image(systemName: "xmark").font(.caption.weight(.semibold))
                  .frame(width: MusicUI.target, height: MusicUI.target).contentShape(.rect)
              }.accessibilityLabel("Remove release year filter")
                .accessibilityIdentifier("music-year-clear")
            }.background { Capsule().fill(MusicUI.quiet).padding(.vertical, 5) }
          }
          if ordered {
            Button {
              show(.sort)
            } label: {
              HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                Text(options.sort.title(for: category))
                Image(systemName: "chevron.down").font(.caption2)
              }.foregroundStyle(MusicUI.supporting)
                .frame(minHeight: MusicUI.target).contentShape(.rect)
            }.accessibilityLabel("Sort by").accessibilityValue(options.sort.title(for: category))
              .accessibilityIdentifier("music-sort-summary")
          }
        }.font(.footnote.weight(.medium)).buttonStyle(.plain)
      }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true).musicPagePadding()
    }
  }
}

struct MusicBrowseSheetView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let input: MusicBrowseSheet
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var type

  private var current: Bool {
    browser.metadataIsCurrent && browser.scope == input.owner && browser.category == input.category
      && !browser.showingPlaylists
  }

  var body: some View {
    NavigationStack {
      switch input.screen {
      case .sort: sort
      case .years: releaseYears
      }
    }
    .presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(0.58), .large])
    .presentationDragIndicator(.visible)
    .onChange(of: current) { _, valid in if !valid { dismiss() } }
  }

  private var sort: some View {
    List {
      if input.category != .artists {
        Section {
          NavigationLink {
            releaseYears
          } label: {
            LabeledContent {
              Text(browser.options.years.label).monospacedDigit()
            } label: {
              Label("Release year", systemImage: "calendar")
            }.frame(minHeight: 36)
          }.accessibilityIdentifier("browse-release-years")
        }
      }
      Section("Sort by") {
        ForEach(CatalogSort.choices(for: input.category)) { choice in
          let selected = browser.options.sort == choice
          Button {
            guard current else { return }
            var updated = browser.options
            updated.sort = choice
            browser.selectOptions(updated)
            dismiss()
          } label: {
            HStack {
              Label(choice.title(for: input.category), systemImage: choice.symbol)
              Spacer(minLength: 8)
              if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.frame(minHeight: 34).contentShape(.rect)
          }.accessibilityIdentifier("browse-sort-" + choice.rawValue)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
        }
      }
    }
    .listSectionSpacing(.compact)
    .contentMargins(.top, 10, for: .scrollContent)
    .accessibilityIdentifier("music-browse-sheet")
    .navigationTitle(input.category == .artists ? "Sort artists" : "Sort & filter")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("close-browse-sheet")
      }
    }
  }

  private var releaseYears: some View {
    ScrollView {
      if current {
        VStack(alignment: .leading, spacing: 12) {
          if let years = browser.releaseYears, !years.values.isEmpty {
            ReleaseYearControl(
              years: years, selection: browser.options.years,
              feedbackEnabled: { store.catalogSelectionFeedback }, isCurrent: { current },
              commit: browser.setReleaseYears)
            resultCount
          } else {
            yearStatus
          }
        }.musicPagePadding().padding(.vertical, 12)
      }
    }
    .accessibilityIdentifier("music-year-sheet")
    .navigationTitle("Release year").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Done", systemImage: "checkmark") { dismiss() }.accessibilityIdentifier("close-browse-sheet")
      }
    }
    .task(id: input.owner) { if current { browser.loadYears(scope: input.owner) } }
  }

  @ViewBuilder private var resultCount: some View {
    let window = browser.window
    if browser.libraryPresentation != .timeline, browser.resultsAreCurrent,
      !window.loading, window.error == nil, window.endOffset == window.items.count
    {
      let count = window.items.count
      let noun = input.category == .albums
        ? (count == 1 ? "album" : "albums") : (count == 1 ? "song" : "songs")
      let prefix = browser.options.favoritesOnly ? "Favorites · " : ""
      Text("\(prefix)\(count) \(noun)").font(.footnote).foregroundStyle(.secondary)
        .changingCount(count).frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("music-year-count")
    }
  }

  private var yearStatus: some View {
    VStack(spacing: 12) {
      if !browser.options.years.isAll {
        Button("Show all years") {
          if current { browser.setReleaseYears(.all) }
        }.frame(minHeight: MusicUI.target)
      }
      if browser.yearsError {
        Button("Retry release years") {
          if current { browser.loadYears(scope: input.owner, force: true) }
        }.frame(minHeight: MusicUI.target).accessibilityIdentifier("browse-years-retry")
      } else if browser.releaseYears == nil {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))]) {
          ForEach(0..<8) { _ in
            RoundedRectangle(cornerRadius: 12).fill(MusicUI.placeholder).frame(height: MusicUI.target)
          }
        }.accessibilityHidden(true)
      } else {
        Text("No dated releases").foregroundStyle(.secondary)
      }
    }
  }
}

struct MusicBrowseSkeleton: View {
  let category: MusicCategory
  let layout: CatalogLayout
  var body: some View {
    Group {
      if layout == .grid {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 104, maximum: 180), spacing: 12)], spacing: 18
        ) {
          ForEach(0..<9) { _ in
            VStack(alignment: .leading, spacing: 8) {
              shape.aspectRatio(1, contentMode: .fit)
              Rectangle().fill(MusicUI.quiet).frame(height: 12)
              Rectangle().fill(MusicUI.quiet).frame(width: 64, height: 10)
            }
          }
        }
      } else {
        VStack(spacing: 0) {
          ForEach(0..<6) { _ in
            HStack(spacing: 12) {
              shape.frame(width: 48, height: 48)
              VStack(alignment: .leading, spacing: 6) {
                Rectangle().fill(MusicUI.quiet).frame(height: 12)
                Rectangle().fill(MusicUI.quiet).frame(width: 100, height: 10)
              }
              Spacer(minLength: 44)
            }.frame(minHeight: 64)
          }
        }
      }
    }.accessibilityHidden(true).allowsHitTesting(false)
  }
  private var shape: some View {
    RoundedRectangle(cornerRadius: category == .artists ? 1000 : MusicUI.artworkRadius).fill(
      MusicUI.quiet)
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
      Text(label).font(MusicType.control).frame(minHeight: 44)
    }.accessibilityLabel(label + " " + category.rawValue.lowercased())
  }
}
