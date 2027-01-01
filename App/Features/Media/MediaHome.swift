import SwiftUI

struct MediaHome: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.mediaCanvas) private var canvas
  @Environment(\.movieHomeLayout) private var movieLayout
  @Environment(\.photoHomeLayout) private var photoLayout
  @Environment(\.bookHomeLayout) private var bookLayout

  var body: some View {
    let visible: MediaSpace.HomeShelves = switch space.section {
    case .movies: .movies(movieLayout.visible)
    case .photos: .photos(photoLayout.visible)
    case .books: .books(bookLayout.visible)
    }
    HomeViewport(canvas: canvas, refresh: { await space.refreshHome(in: library, visible: visible) }) {
      VStack(alignment: .leading, spacing: 0) {
        if space.section != .photos, space.libraries.count > 1 {
          MediaLibraryName(space: space, title: library.title).pagePadding()
        }
        if space.section == .movies {
          MovieHomeView(
            space: space, library: library, artwork: artwork,
            showLibrary: showLibrary, resume: resume, open: open)
        } else if space.section == .books {
          BookHomeView(
            space: space, library: library, artwork: artwork,
            showLibrary: showLibrary, resume: resume, open: open)
        } else {
          PhotoHomeView(space: space, library: library, artwork: artwork,
            showLibrary: showLibrary, open: open)
        }
      }
    }
    .task { if space.section != .books { await space.loadPlaces(access) } }
  }
}

extension View {
  func loadHomeShelves(_ requests: [MediaSpace.HomeRequest], in space: MediaSpace) -> some View {
    background {
      ForEach(requests) { request in
        Color.clear.frame(width: 0, height: 0)
          .task(id: request) { await space.prepareShelf(request) }
      }
    }
  }
}

struct MediaCardPlaceholders: View {
  let width: CGFloat
  let aspect: CGFloat
  let radius: CGFloat
  var captions = true

  var body: some View {
    CardShelf {
      ForEach(0..<3) { _ in
        MediaCardPlaceholder(aspect: aspect, radius: radius, captions: captions).frame(width: width)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct MediaShelfCards: View {
  let items: ArraySlice<LibraryMedia>
  let space: MediaSpace
  let feed: MediaBrowser
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    CardShelf(snapsToCards: true) {
      ForEach(items) { item in
        let place = space.localPlace(for: item)
        let progress = item.kind == .book ? place?.bookProgress : nil
        MediaItemButton(item: item, space: space, source: feed, open: open, bookProgress: progress) {
          MediaTile(
            item: item, space: space, layout: .grid, artwork: artwork,
            position: place?.position, bookProgress: progress)
        }.frame(width: space.section.shelfWidth(type))
      }
    }
  }
}
