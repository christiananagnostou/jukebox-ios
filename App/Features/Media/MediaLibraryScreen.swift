import SwiftUI

struct MediaLibraryScreen: View {
  @Bindable var space: MediaSpace
  let page: MediaTab
  let store: PlayerStore
  let artwork: MediaArtwork
  let focused: FocusState<Bool>.Binding
  let showLibrary: () -> Void
  @Binding var route: Route?
  var player: MiniPlayer?
  @Namespace private var photos
  @State private var addingPhotos = false

  struct Route: Hashable {
    let item: LibraryMedia
    let shelf: MediaShelf?
  }

  private var browser: MediaBrowser { page == .search ? space.search : space.library }

  var body: some View {
    Group {
      switch space.phase {
      case .idle, .opening:
        MediaPlaceholders(
          section: space.section, page: page,
          layout: page == .search ? space.searchLayout : space.layout)
      case .failed(let message):
        ContentUnavailableView {
          Label("Can’t open \(space.section.rawValue)", systemImage: space.section.symbol)
        } description: {
          Text(message)
        } actions: {
          Button("Retry") { Task { await space.open(refresh: true) } }
        }
      case .empty:
        ContentUnavailableView {
          Label(
            "No \(space.section.rawValue.lowercased()) library", systemImage: space.section.symbol)
        } description: {
          Text("This account has no matching library on Jellyfin.")
        } actions: {
          Button("Refresh") { Task { await space.open(refresh: true) } }
        }
      case .ready:
        if let library = space.selected {
          Group {
            if page == .home {
              MediaHome(
                space: space, library: library, artwork: artwork, access: store.mediaStorage,
                showLibrary: showLibrary
              ) { item, shelf in
                route = Route(item: item, shelf: shelf)
              }
            } else if let request = space.request(for: page) {
              MediaResultsView(
                space: space, browser: browser, page: page, request: request, artwork: artwork,
                layout: page == .search ? $space.searchLayout : $space.layout,
                anchor: page == .search ? $space.searchAnchor : $space.libraryAnchor,
                focused: focused
              ) { item in
                focused.wrappedValue = false
                route = Route(item: item, shelf: nil)
              }
            }
          }.id(library.id)
        }
      }
    }
    .environment(\.photoGrid, photos)
    .background(MusicUI.canvas)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if space.section == .photos, page != .search, space.phase == .ready {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Add photos", systemImage: "plus") { addingPhotos = true }
            .accessibilityIdentifier("photo-add")
        }
      }
    }
    .sheet(isPresented: $addingPhotos) {
      PhotoImportSheet(space: space)
    }
    .task { await space.open() }
    .onChange(of: space.selected) { route = nil }
    .navigationDestination(item: $route) { target in
      let item = target.item
      if space.libraries.contains(where: { $0.id == item.libraryID }) {
        detail(item, source: target.shelf.flatMap { space.shelves[$0] } ?? browser)
      }
    }
    .navigationDestination(for: MediaGroup.self) { group in
      if space.libraries.contains(group.request.library),
        group.request.sources.isEmpty || group.request.sources == space.libraries
      {
        MediaGroupView(group: group, space: space, artwork: artwork, detail: detail)
          .environment(\.photoGrid, photos)
          .modifier(PlaybackInset(player: player))
      }
    }
    .alert(
      "Jellyfin",
      isPresented: Binding(
        get: { space.notice != nil }, set: { if !$0 { space.notice = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(space.notice ?? "")
    }
  }
  @ViewBuilder private func detail(_ item: LibraryMedia, source: MediaBrowser) -> some View {
    switch item.kind {
    case .photo:
      PhotoGallery(browser: source, artwork: artwork, initial: item, space: space, grid: photos)
    case .book:
      BookReader(item: item, artwork: artwork, access: store.mediaStorage)
        .toolbar { MediaFavoriteAction(item: item, space: space) }
    case .audioBook, .movie, .video:
      MediaDetail(
        item: item, artwork: artwork, access: store.mediaStorage, store: store, space: space)
    }
  }
}

private struct MediaGroupView<Detail: View>: View {
  let group: MediaGroup
  let space: MediaSpace
  let artwork: MediaArtwork
  let detail: (LibraryMedia, MediaBrowser) -> Detail
  @State private var feed: MediaBrowser?
  @State private var selected: LibraryMedia?

  var body: some View {
    ScrollView {
      if let folder = group.request.folder {
        FolderLinks(space: space, artwork: artwork, parent: folder.id).musicPagePadding()
      }
      if let feed {
        if case .failed(let message) = feed.phase {
          RetryNotice(message: message) { Task { await feed.retry() } }
        } else if feed.phase == .opening && feed.items.isEmpty {
          MediaPlaceholders(section: space.section, page: .library, layout: .grid)
        } else if feed.items.isEmpty && !hasChildren {
          ContentUnavailableView("No matches", systemImage: space.section.symbol)
        }
        MediaGrid(section: space.section, layout: .grid) {
          ForEach(feed.items) { item in
            MediaItemButton(item: item, space: space, source: feed, open: { selected = $0 }) {
              MediaTile(item: item, space: space, layout: .grid, artwork: artwork)
            }
          }
          if let next = feed.nextOffset, feed.phase == .ready || feed.phase == .loadingMore {
            MusicSkeleton().frame(height: 50).task(id: next) { await feed.more() }
          }
        }
      }
    }
    .navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let folder = group.request.folder {
        ToolbarItem(placement: .topBarTrailing) {
          PhotoFolderPin(space: space, folder: folder)
        }
      }
    }
    .task(id: MediaLoad(request: group.request, refresh: feed?.refreshToken ?? 0)) {
      let source = feed ?? space.groupBrowser(for: group.request.library)
      if feed == nil { feed = source }
      await source.prepare(group.request)
    }
    .navigationDestination(item: $selected) { item in
      if let feed { detail(item, feed) }
    }
  }

  private var hasChildren: Bool {
    guard let folder = group.request.folder else { return false }
    return space.folders?.children(of: folder.id).isEmpty == false
  }
}

struct MediaFavoriteAction: ToolbarContent {
  let item: LibraryMedia
  let space: MediaSpace
  var body: some ToolbarContent {
    ToolbarItem(placement: .topBarTrailing) {
      MediaFavoriteButton(item: item, space: space)
    }
    if MediaMark.played.allows(item.kind) {
      ToolbarItem(placement: .topBarTrailing) {
        MediaWatchedButton(item: item, space: space)
      }
    }
  }
}

struct MediaWatchedButton: View {
  let item: LibraryMedia
  let space: MediaSpace
  var compact = false

  var body: some View {
    let watched = space.has(.played, on: item)
    Button(
      compact
        ? (watched ? "Watched" : "Mark watched") : (watched ? "Mark unwatched" : "Mark watched"),
      systemImage: watched ? "checkmark.circle.fill" : "checkmark.circle"
    ) {
      Task { await space.toggle(.played, on: item) }
    }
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
    Button(
      compact
        ? (favorite ? "Favorited" : "Favorite")
        : (favorite ? "Remove from favorites" : "Add to favorites"),
      systemImage: favorite ? "heart.fill" : "heart"
    ) {
      Task { await space.toggle(.favorite, on: item) }
    }
    .disabled(space.edits.contains(item.id))
    .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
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
        HStack(spacing: 6) {
          Text(current.title).lineLimit(1)
          Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(
            .secondary)
        }.font(.headline).frame(minHeight: 44).contentShape(.rect)
      }.foregroundStyle(.primary)
        .accessibilityLabel("Change library").accessibilityValue(current.title)
        .accessibilityIdentifier("media-library")
    } else {
      Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
  }
}
