import SwiftUI

struct MediaLibraryScreen: View {
  @Bindable var space: MediaSpace
  let page: MediaTab
  let store: PlayerStore
  let artwork: MediaArtwork
  let focused: FocusState<Bool>.Binding
  let showLibrary: () -> Void
  @Binding var route: Route?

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
    .background(MusicUI.canvas)
    .navigationBarTitleDisplayMode(.inline)
    .task { await space.open() }
    .onChange(of: space.selected) { route = nil }
    .navigationDestination(item: $route) { target in
      let item = target.item
      if item.libraryID == space.selected?.id {
        switch item.kind {
        case .photo:
          let source = target.shelf.flatMap { space.shelves[$0] } ?? browser
          PhotoGallery(browser: source, artwork: artwork, initial: item, space: space)
        case .book:
          BookReader(item: item, service: space.service, access: store.mediaStorage)
            .toolbar { MediaFavoriteAction(item: item, space: space) }
        case .audioBook, .movie, .video:
          MediaDetail(item: item, artwork: artwork, access: store.mediaStorage, store: store)
            .toolbar { MediaFavoriteAction(item: item, space: space) }
        }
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

  var body: some View {
    let watched = space.has(.played, on: item)
    Button(
      watched ? "Mark unwatched" : "Mark watched",
      systemImage: watched ? "checkmark.circle.fill" : "checkmark.circle"
    ) {
      Task { await space.toggle(.played, on: item) }
    }
    .disabled(space.edits.contains(item.id))
    .accessibilityIdentifier("media-watched")
    .accessibilityValue(watched ? "Watched" : "Unwatched")
  }
}

struct MediaFavoriteButton: View {
  let item: LibraryMedia
  let space: MediaSpace

  var body: some View {
    let favorite = space.has(.favorite, on: item)
    Button(
      favorite ? "Remove from favorites" : "Add to favorites",
      systemImage: favorite ? "heart.fill" : "heart"
    ) {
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
