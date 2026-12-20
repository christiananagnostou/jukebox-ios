import SwiftUI

struct MusicFavoritesView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let open: (MusicItem, Namespace.ID?) -> Void
  let search: (String, MusicCategory) -> Void
  let isCurrent: () -> Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Namespace private var artwork

  var body: some View {
    let state = browser.shelves[.favorites] ?? HomeShelfState()
    let grid = store.catalogLayout == .grid
    let column = grid ? GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 145), spacing: 14)
      : GridItem(.flexible())
    ScrollView {
      VStack(spacing: MusicUI.group) {
        if state.items.isEmpty {
          if state.loading {
            MusicBrowseSkeleton(category: .albums, layout: store.catalogLayout)
          } else if state.error == nil {
            MusicEmptyState(
              title: "No favorites yet", systemImage: "heart",
              message: "Tap the heart on an album or in Now Playing to save it here.")
          }
        } else {
          LazyVGrid(columns: [column], alignment: .leading, spacing: grid ? 18 : 8) {
            ForEach(state.items) { item in
              if item.id == state.items.last?.id {
                entry(item, grid: grid).task(id: browser.nextFavoriteOffset) {
                  if isCurrent(), !Task.isCancelled { browser.moreFavorites(after: item.id) }
                }
              } else {
                entry(item, grid: grid)
              }
            }
          }
        }
        if state.error != nil {
          RetryNotice(message: "Couldn’t load favorites.") {
            if isCurrent() { browser.loadShelf(.favorites, force: true) }
          }
        }
      }
      .musicPagePadding().padding(.vertical)
    }
    .background(MusicUI.canvas)
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .navigationTitle("Favorites").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        CatalogLayoutButton(store: store)
      }.sharedBackgroundVisibility(.hidden)
    }
    .accessibilityIdentifier("library-favorites")
    .task(id: browser.shelves[.favorites] == nil) {
      if isCurrent() { browser.loadShelf(.favorites) }
    }
    .refreshable { if isCurrent() { await browser.refreshFavorites() } }
  }

  @ViewBuilder private func entry(_ item: MusicItem, grid: Bool) -> some View {
    let action = CatalogAction(isCurrent: isCurrent)
    if grid {
      MusicShelfCard(
        store: store, browser: browser, item: item, artwork: artwork,
        open: open, isCurrent: isCurrent)
    } else if item.kind == "MusicAlbum" {
      CatalogAlbumRow(
        store: store, album: item, browser: browser, artwork: artwork, action: action, open: open)
    } else {
      CatalogSongRow(song: CatalogSong(
        store: store, track: item, selection: store.playbackSelection([item], library: browser.authorizedLibrary),
        action: action, open: { open($0, nil) }, find: search))
    }
  }
}
