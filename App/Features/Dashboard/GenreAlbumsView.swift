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
  private struct Page: Equatable {
    let owner: UUID
    let genre: String
    let offset: Int
  }
  private var page: Page { Page(owner: scope, genre: genre.id, offset: offset) }
  @State private var resolved: Page?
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
    let content = resolved == page && browser.scope == scope && browser.metadataIsCurrent ? albums : .loading
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          switch content {
          case .loading:
            LazyVGrid(columns: columns, alignment: .leading, spacing: AppSpacing.block) {
              ForEach(0..<6) { _ in AlbumCardSkeleton() }
            }.loadingPlaceholder("Loading albums")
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
            if case .ready(let page, _) = content, page.hasMoreGenreAlbums { pageButton("More albums", move: step) }
          }
        }.pagePadding().padding(.vertical)
      }
      .pageMargins(insets)
      .id(offset)
    }
    .themeCanvas()
    .navigationTitle(genre.name.genreTitle).pageHeader()
    .task(id: [offset, retry]) { [page] in
      guard browser.scope == scope, browser.metadataIsCurrent else { return }
      var cached = browser.cachedGenreAlbums(genre, offset: page.offset, scope: scope)
      if cached == nil, resolved == page, case .ready(let previous, _) = albums {
        cached = previous
      }
      resolved = page
      albums = cached.map { .ready($0) } ?? .loading
      do {
        let value = try await browser.genreAlbums(genre, offset: page.offset, scope: scope)
        if !Task.isCancelled, resolved == page, value != cached { albums = .ready(value) }
      } catch {
        guard !Task.isCancelled, browser.scope == scope, browser.metadataIsCurrent, resolved == page else { return }
        albums = cached.map { .ready($0, refreshFailed: true) } ?? .failed
      }
    }
  }
}
