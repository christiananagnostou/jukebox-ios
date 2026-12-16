import SwiftUI

struct MediaLoad: Equatable {
  let request: MediaQuery
  let refresh: Int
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

  private var discovering: Bool {
    page == .search && request.text.isEmpty && !request.filtered
  }
  private var photoLibrary: Bool { page == .library && section == .photos }
  private var showingIndex: Bool {
    discovering || (photoLibrary ? space.photoTab != .all : layout == .index)
  }
  private var section: MediaSection { space.section }
  private var waiting: Bool {
    browser.query != request || (browser.items.isEmpty && browser.phase == .opening)
  }

  var body: some View {
    ScrollView {
      if photoLibrary && space.photoTab == .folders {
        FolderLinks(space: space, artwork: artwork).musicPagePadding()
      } else if showingIndex {
        MediaIndexView(space: space, request: request, artwork: artwork, search: discovering) { query in
          focused.wrappedValue = false
          space.configure(query, on: page)
        }
      } else {
        if page == .search, section == .photos, !request.text.isEmpty {
          FolderLinks(space: space, artwork: artwork, search: request.text).musicPagePadding()
        }
        results
      }
    }
    .task(id: showingIndex ? nil : MediaLoad(request: request, refresh: browser.refreshToken)) {
      guard !showingIndex else { return }
      await browser.prepare(request, debounce: page == .search && !request.text.isEmpty)
    }
    .accessibilityIdentifier("media-results")
    .simultaneousGesture(
      MagnifyGesture(minimumScaleDelta: 0.15)
        .onEnded { value in
          if value.magnification > 1.15 { layout = .grid }
          if value.magnification < 0.85 { layout = .wall }
        },
      isEnabled: !showingIndex && (layout == .grid || layout == .wall)
    )
    .sensoryFeedback(.selection, trigger: layout)
    .scrollPosition(id: showingIndex ? .constant(nil) : $anchor, anchor: .top)
    .scrollDismissesKeyboard(.interactively)
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .revealAfterLoading(
      waiting: !showingIndex && waiting, populated: !showingIndex && !browser.items.isEmpty)
    .safeAreaInset(edge: .top, spacing: 0) { header }
    .refreshable {
      await space.open(refresh: true)
      guard space.selected == request.library else { return }
      if showingIndex, !photoLibrary || space.photoTab == .years { await space.loadIndex() }
    }
    .onChange(of: space.searchText) {
      if page == .search { anchor = nil }
    }
  }

  private var header: some View {
    VStack(spacing: 6) {
      if page == .search {
        MediaSearchField(
          title: "Search \(section.rawValue.lowercased())", text: $space.searchText,
          focused: focused)
      }
      if !discovering {
        HStack(spacing: 8) {
          if photoLibrary {
            photoTabs
          } else if page == .library {
            MediaLibraryName(space: space, title: "Library")
          } else {
            Text("Results").font(.headline)
          }
          if !photoLibrary, !showingIndex, browser.query == request, let total = browser.total, total > 0 {
            Text(total.formatted()).font(.subheadline).changingCount(total).foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 0)
          if !photoLibrary || !showingIndex {
            HStack(spacing: 0) {
              if layout != .index, page == .library { options }
              MediaLayoutControl(layout: $layout, section: section,
                allowsIndex: page == .library && !photoLibrary)
            }.modifier(BrowseControlGlass())
          }
        }.frame(minHeight: 44)
      }
      if request.filtered && !showingIndex {
        ScrollView(.horizontal) {
          HStack(spacing: 6) {
            if let year = request.year { chip(String(year)) { $0.year = nil } }
            if let genre = request.genre { chip(genre.name) { $0.genre = nil } }
            if let kind = request.kind { chip(kind.plural) { $0.kind = nil } }
            if request.favorites { chip("Favorites") { $0.favorites = false } }
            if request.playback != .any { chip(request.playback.rawValue) { $0.playback = .any } }
          }
        }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
      }
    }.musicPagePadding().padding(.bottom, 8)
  }

  private var photoTabs: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 2) { photoChoices }
      VStack(alignment: .leading, spacing: 0) { photoChoices }
    }.accessibilityElement(children: .contain)
      .accessibilityLabel("Browse photos")
  }

  private var photoChoices: some View {
    ForEach(PhotoTab.allCases) { tab in
      Button { space.photoTab = tab } label: {
        MusicChoiceLabel(title: tab.rawValue, selected: tab == space.photoTab)
      }.buttonStyle(MusicButtonStyle(radius: 8))
        .accessibilityIdentifier("photo-tab-" + tab.rawValue.lowercased())
        .accessibilityAddTraits(tab == space.photoTab ? .isSelected : [])
    }
  }

  private func chip(_ name: String, change: @escaping (inout MediaQuery) -> Void) -> some View {
    Button {
      update(change)
    } label: {
      HStack(spacing: 6) {
        Text(name)
        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
      }.font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 44)
        .modifier(BrowseControlGlass())
    }.buttonStyle(.plain).accessibilityLabel("Remove \(name) filter")
  }

  private var options: some View {
    Menu {
      Menu("Sort by", systemImage: "arrow.up.arrow.down") {
        Picker("Sort by", selection: binding(\.sort)) {
          ForEach(section.sortOptions, id: \.self) { sort in
            Text(section == .photos && sort == .released ? "Date taken" : sort.rawValue).tag(sort)
          }
        }.pickerStyle(.inline)
      }
      Toggle("Favorites only", systemImage: "heart", isOn: binding(\.favorites))
      if section.kinds.count > 1 {
        Picker("Type", selection: binding(\.kind)) {
          Text("All types").tag(LibraryMedia.Kind?.none)
          ForEach(section.kinds, id: \.self) { kind in
            Label(kind.plural, systemImage: kind.symbol).tag(Optional(kind))
          }
        }.pickerStyle(.inline)
      }
      if section == .movies || request.kind == .audioBook || request.kind == .video {
        Picker("Playback", selection: binding(\.playback)) {
          ForEach(MediaQuery.Playback.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.inline)
      }
      if request.filtered {
        Button("Clear filters", systemImage: "xmark") { clearFilters() }
      }
    } label: {
      MusicUtilityLabel(
        title: "Sort and filter",
        symbol: request.filtered
          ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
    }.accessibilityIdentifier("media-options")
  }

  @ViewBuilder private var results: some View {
    if case .failed(let message) = browser.phase, request == browser.query {
      RetryNotice(message: message) {
        Task { await browser.retry() }
      }.musicPagePadding()
    }
    if waiting {
      MediaPlaceholders(section: section, page: page, layout: layout)
    } else if !browser.items.isEmpty {
      MediaGrid(section: section, layout: layout) {
        ForEach(browser.items) { item in
          MediaItemButton(item: item, space: space, source: browser, open: open) {
            MediaTile(item: item, space: space, layout: layout, artwork: artwork)
          }
        }
        if let next = browser.nextOffset, browser.phase == .ready || browser.phase == .loadingMore {
          MusicSkeleton().frame(height: 56).accessibilityHidden(true)
            .task(id: next) { await browser.more() }
        }
      }.padding(.bottom, 16)
    } else if browser.phase == .ready {
      if request.filtered {
        ContentUnavailableView {
          Label("No matches", systemImage: "line.3.horizontal.decrease")
        } actions: {
          Button("Clear filters") { clearFilters() }
        }
      } else if page == .search {
        if section == .photos {
          Text("No matching photos or videos").font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity).padding(.vertical, 24)
        } else {
          ContentUnavailableView.search(text: request.text)
        }
      } else {
        ContentUnavailableView("Library empty", systemImage: section.symbol)
      }
    }
  }

  private func clearFilters() {
    space.configure(MediaQuery(library: request.library, sort: request.sort), on: page)
  }

  private func update(_ change: (inout MediaQuery) -> Void) {
    var query = request
    change(&query)
    if query.kind != request.kind { query.playback = .any }
    space.configure(query, on: page)
  }

  private func binding<Value>(_ key: WritableKeyPath<MediaQuery, Value>) -> Binding<Value> {
    Binding(get: { request[keyPath: key] }, set: { value in update { $0[keyPath: key] = value } })
  }
}

extension MediaSection {
  var sortOptions: [MediaQuery.Sort] {
    switch self {
    case .movies: [.title, .newest, .released, .rating, .time, .recent]
    case .photos: [.newest, .title, .released]
    case .books: [.title, .newest, .released, .rating]
    case .games: []
    }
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
    Menu {
      Section("Library view") {
        ForEach(MediaLayout.allCases.filter { allowsIndex || $0 != .index }, id: \.self) { option in
          Button(title(option), systemImage: option == layout ? "checkmark" : symbol(option)) {
            layout = option
          }
        }
      }
    } label: {
      MusicUtilityLabel(title: "Change layout", symbol: symbol(layout))
    }.accessibilityLabel("Change layout").accessibilityValue(title(layout))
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
