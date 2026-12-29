import SwiftUI

struct GenreAlbumsView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let scope: UUID
  let genre: HomeGenre
  let canvas: CGRect
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  @Namespace private var artwork
  @State private var offset = 0
  private enum Albums {
    case loading, ready(CatalogPage, refreshFailed: Bool = false), failed
  }
  @State private var albums = Albums.loading
  @State private var retry = 0
  @Environment(\.dynamicTypeSize) private var typeSize

  private var columns: [GridItem] {
    [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 240 : 145))]
  }

  private func pageButton(_ title: LocalizedStringKey, move: Int) -> some View {
    Button { offset += move } label: {
      Text(title).frame(minHeight: AppSize.target).contentShape(.rect)
    }
  }

  var body: some View {
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          switch albums {
          case .loading:
            LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.block) {
              ForEach(0..<6) { _ in AlbumCardSkeleton() }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Loading albums")
          case .failed:
            RetryNotice(message: "Albums couldn’t load.") { retry += 1 }
          case .ready(let page, let refreshFailed):
            if page.items.isEmpty {
              Text("No albums on this page.").font(AppType.notice).foregroundStyle(AppColor.supporting)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.block) {
              ForEach(page.items) { album in
                AlbumCard(
                  store: store, album: album, browser: browser,
                  artwork: artwork, open: open,
                  isCurrent: { isCurrent() && browser.scope == scope && browser.metadataIsCurrent })
              }
            }
            if refreshFailed {
              RetryNotice(message: "Albums couldn’t refresh.") { retry += 1 }
            }
          }
          HStack {
            let step = CatalogQuery.batchSize
            if offset > 0 { pageButton("Previous albums", move: -step) }
            Spacer()
            if case .ready(let page, _) = albums, page.rawCount == step { pageButton("More albums", move: step) }
          }
        }.pagePadding().padding(.vertical)
      }
      .pageMargins(insets)
      .id(offset)
    }
    .themeCanvas()
    .navigationTitle(genre.name.genreTitle).pageHeader()
    .task(id: [offset, retry]) {
      let cached = browser.cachedGenreAlbums(genre, offset: offset, scope: scope)
      albums = cached.map { .ready($0) } ?? .loading
      do {
        let value = try await browser.genreAlbums(genre, offset: offset, scope: scope)
        if !Task.isCancelled, value != cached { albums = .ready(value) }
      } catch {
        guard !Task.isCancelled, browser.scope == scope else { return }
        if let page = browser.cachedGenreAlbums(genre, offset: offset, scope: scope) {
          albums = .ready(page, refreshFailed: true)
        } else {
          albums = .failed
        }
      }
    }
  }
}
