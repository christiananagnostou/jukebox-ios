import SwiftUI

#if DEBUG
  #Preview("Books — library changed while Search was open") {
    NavigationStack {
      ScrollView { HomeGuide(.libraryChanged("Fiction"), mode: .collection(.books)) }.themeCanvas()
    }
  }
#endif

extension EnvironmentValues {
  @Entry var mediaCanvas: CGRect? = nil
}

struct MediaScrollView<Content: View>: View {
  @Environment(\.mediaCanvas) private var canvas
  var page: MediaTab?
  var refresh: (@MainActor @Sendable () async -> Void)?
  @ViewBuilder let content: () -> Content

  var body: some View {
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      let search = page == .search
      BrowseRefreshScroll(refresh: refresh) {
        VStack(spacing: 0, content: content).frame(maxWidth: .infinity)
          .padding(.bottom, search ? insets.bottom : 0)
      }
      .contentMargins(.top, insets.top, for: .scrollContent)
      .contentMargins(.bottom, search ? 0 : insets.bottom, for: .scrollContent)
      .contentMargins(.top, insets.top, for: .scrollIndicators)
      .contentMargins(.bottom, insets.bottom, for: .scrollIndicators)
    }
  }
}

struct MediaLibraryScreen: View {
  @Environment(\.browseHeader) private var header
  @Environment(\.mediaCanvas) private var canvas
  @Bindable var space: MediaSpace
  let page: MediaTab
  let store: PlayerStore
  let artwork: MediaArtwork
  let focused: FocusState<Bool>.Binding
  let showLibrary: () -> Void
  @Binding var route: LibraryMedia?
  @State private var continuation: LibraryMedia?
  @State private var recording: LibraryMedia?
  @State private var movie: (item: LibraryMedia, session: ViewingSession)?

  private var browser: MediaBrowser { page == .search ? space.search : space.library }

  @ViewBuilder private func unavailable<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
    if page == .home {
      HomeViewport(canvas: canvas, refresh: { await space.open(refresh: true) }) { content() }
    } else {
      MediaScrollView(page: page, refresh: { await space.open(refresh: true) }, content: content)
    }
  }

  var body: some View {
    Group {
      switch space.phase {
      case .idle, .opening:
        MediaPlaceholders(
          section: space.section, page: page,
          layout: page == .search ? space.searchLayout : space.layout)
      case .failed(let message):
        unavailable {
          ContentUnavailableView {
            Label("Can’t open \(space.section.rawValue)", systemImage: space.section.symbol)
          } description: {
            Text(message)
          } actions: {
            Button("Retry") { Task { await space.open(refresh: true) } }
          }
        }
      case .empty:
        unavailable {
          HomeGuide(.unavailable, mode: .collection(space.section), action: header?.chooseCollection)
        }
      case .ready:
        if let library = space.selected {
          Group {
            if page == .home {
              MediaHome(
                space: space, library: library, artwork: artwork, access: store.mediaStorage,
                showLibrary: showLibrary, resume: { item in
                  guard item.libraryID == space.selected?.id else { return }
                  if store.isSample && (item.kind == .movie || item.kind == .audioBook) {
                    route = item
                    return
                  }
                  switch item.kind {
                  case .movie: playMovie(item)
                  case .audioBook: recording = item
                  case .book: continuation = item
                  case .photo, .video: break
                  }
                }
              ) { route = $0 }
              #if DEBUG
                .accessibilityValue("Revision \(space.library.refreshToken)", isEnabled: store.isFixture)
              #endif
              .disabled(movie?.session.state == .preparing)
              .overlay {
                if movie?.session.state == .preparing {
                  HStack {
                    ProgressView("Opening movie")
                    Button("Cancel", action: closeMovie).frame(minHeight: AppSize.target)
                  }.padding(AppSpacing.group).themePanel()
                }
              }
              .modifier(FilmPresentation(item: movie?.item, film: movie?.session, store: store) { ending in
                if movie?.session === ending { closeMovie() }
              })
              .onChange(of: movie?.session.state) { _, state in
                guard state == .failed else { return }
                closeMovie()
                space.notice = "The video couldn’t start. Check the connection to your server and try again."
              }
            } else if let request = space.request(for: page) {
              MediaResultsView(
                space: space, browser: browser, page: page, request: request, artwork: artwork,
                layout: page == .search ? $space.searchLayout : $space.layout,
                anchor: page == .search ? $space.searchAnchor : $space.libraryAnchor,
                focused: focused
              ) { item in
                focused.wrappedValue = false
                route = item
              }
            }
          }.id(library.id)
        }
      }
    }
    .homeOrder(.collection(space.section), preferences: store.browser?.browsePreferences ?? .init())
    .themeCanvas()
    .pageHeader()
    .task { await space.open() }
    .onChange(of: space.selected) {
      route = nil
      continuation = nil
      recording = nil
      closeMovie()
    }
    .fullScreenCover(item: $recording) { item in
      if item.libraryID == space.selected?.id {
        ListeningView(
          item: item, artwork: artwork, store: store, start: space.listeningPoint(for: item), space: space)
      }
    }
    .navigationDestination(item: $continuation) { item in
      if item.kind == .book, item.libraryID == space.selected?.id {
        BookReader(item: item, artwork: artwork, space: space)
      }
    }
    .navigationDestination(item: $route) { item in
      if space.libraries.contains(where: { $0.id == item.libraryID }) {
        detail(item)
      } else {
        unavailable()
      }
    }
    .navigationDestination(for: BrowseStep.self) { step in
      if let group = step.group, let selected = space.selected, space.libraries.contains(group.request.library),
        group.request.sources.isEmpty || group.request.sources == space.libraries
      {
        if space.section == .photos || group.request.library == selected {
          MediaGroupView(group: group, space: space, artwork: artwork, detail: detail)
        } else {
          unavailable(selected)
        }
      } else if step.group != nil {
        unavailable()
      }
    }
    .modifier(MediaNotice(space: space))
  }

  private func unavailable(_ next: MediaLibrary? = nil) -> some View {
    ScrollView {
      HomeGuide(.libraryChanged(next?.title), mode: .collection(space.section))
    }
    .themeCanvas()
    .navigationTitle(space.section.rawValue).pageHeader()
    .toolbarVisibility(.visible, for: .navigationBar)
  }

  private func playMovie(_ item: LibraryMedia) {
    guard movie == nil, route == nil else { return }
    let session = ViewingSession()
    movie = (item, session)
    let point = MediaResumePoint(space.localPlace(for: item)?.position ?? item.resume, duration: item.duration)
    session.start(item, at: point, service: artwork.service, store: store, space: space)
  }

  private func closeMovie() {
    guard let movie else { return }
    self.movie = nil
    movie.session.close(movie.item, store: store, space: space) {
      space.setLocalPosition($0, for: movie.item)
    }
  }

  @ViewBuilder private func detail(_ item: LibraryMedia) -> some View {
    if item.isBook {
      BookDetail(item: item, artwork: artwork, store: store, space: space, showLibrary: showLibrary)
    } else {
      MediaDetail(
        item: item, artwork: artwork, access: store.mediaStorage, store: store, space: space)
    }
  }
}

struct MediaNotice: ViewModifier {
  let space: MediaSpace

  func body(content: Content) -> some View {
    content.alert(
      "Jellyfin",
      isPresented: Binding(
        get: { space.notice != nil }, set: { if !$0 { space.notice = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(space.notice ?? "")
    }
  }
}

private struct MediaGroupView<Detail: View>: View {
  let group: MediaGroup
  let space: MediaSpace
  let artwork: MediaArtwork
  let detail: (LibraryMedia) -> Detail
  @State private var feed: MediaBrowser?
  @State private var selected: LibraryMedia?

  var body: some View {
    MediaScrollView(refresh: {
      if let feed { await space.refreshGroup(group.request, in: feed) }
    }) {
      if let folder = group.request.folder {
        FolderLinks(space: space, artwork: artwork, parent: folder.id).pagePadding()
      }
      if let feed {
        if group.request.credit != nil, space.directoryFailed {
          RetryNotice(message: "Couldn’t load book details.") {
            Task { await space.refreshGroup(group.request, in: feed) }
          }.pagePadding()
        } else if feed.phase == .opening && feed.items.isEmpty {
          MediaGridPlaceholder(section: space.section, layout: .grid)
        } else if feed.phase == .ready && feed.items.isEmpty && !hasChildren {
          ContentUnavailableView("No matches", systemImage: space.section.symbol)
        } else {
          MediaPagedGrid(space: space, browser: feed, layout: .grid, artwork: artwork) {
            selected = $0
          }
        }
      }
    }
    .themeCanvas()
    .navigationTitle(group.title).pageHeader()
    .toolbar {
      if let folder = group.request.folder {
        ToolbarItem(placement: .topBarTrailing) {
          PhotoImportButton(space: space, folder: folder)
        }
        ToolbarItem(placement: .topBarTrailing) {
          PhotoFolderPin(space: space, folder: folder)
        }
      }
    }
    .task(id: MediaLoad(request: group.request, refresh: feed?.refreshToken ?? 0)) {
      let source: MediaBrowser
      if let feed, feed.query != nil {
        source = feed
      } else {
        source = space.groupBrowser(for: group.request.library)
        feed = source
      }
      await space.prepareGroup(group.request, in: source)
    }
    .navigationDestination(item: $selected, destination: detail)
  }

  private var hasChildren: Bool {
    guard let folder = group.request.folder else { return false }
    return space.folders?.children(of: folder.id).isEmpty == false
  }
}

struct MediaWatchedButton: View {
  let item: LibraryMedia
  let space: MediaSpace
  var compact = false

  var body: some View {
    let watched = space.has(.played, on: item)
    let title = watched ? (compact ? "Watched" : "Mark unwatched") : "Mark watched"
    Button {
      Task { await space.toggle(.played, on: item) }
    } label: {
      Label(title, systemImage: watched ? "checkmark.circle.fill" : "checkmark.circle")
        .frame(minWidth: AppSize.target, minHeight: AppSize.target)
        .contentShape(.rect)
    }
    .symbolSwap(watched)
    .disabled(space.edits.contains(item.id))
    .accessibilityLabel(watched ? "Mark unwatched" : "Mark watched")
    .accessibilityIdentifier("media-watched")
    .accessibilityValue(watched ? "Watched" : "Unwatched")
  }
}

struct MediaFavoriteButton: View {
  let item: LibraryMedia
  let space: MediaSpace
  var compact = false

  var body: some View {
    let favorite = space.has(.favorite, on: item)
    FavoriteButton(selected: favorite, compact: compact) {
      Task { await space.toggle(.favorite, on: item) }
    }
    .disabled(space.edits.contains(item.id))
    .accessibilityIdentifier("media-favorite")
    .accessibilityValue(favorite ? "Favorite" : "Not a favorite")
  }
}

struct MediaLibraryName: View {
  let space: MediaSpace
  let title: String
  var body: some View {
    if let current = space.selected, space.libraries.count > 1 {
      Menu {
        ForEach(space.libraries) { library in
          Button(library.title, systemImage: library == current ? "checkmark" : "folder") {
            space.select(library)
          }
        }
      } label: {
        HStack(spacing: AppSpacing.compact) {
          Text(current.title).lineLimit(1)
          Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(AppColor.supporting)
        }.font(AppType.section).frame(minHeight: AppSize.target).contentShape(.rect)
      }.foregroundStyle(AppColor.foreground)
        .accessibilityLabel("Change library").accessibilityValue(current.title)
        .accessibilityIdentifier("media-library")
    } else {
      Text(title).font(AppType.section).accessibilityAddTraits(.isHeader)
    }
  }
}
