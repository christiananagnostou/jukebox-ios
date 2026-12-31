import SwiftUI

struct MediaHome: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if space.section != .photos, space.libraries.count > 1 {
          MediaLibraryName(space: space, title: library.title).pagePadding()
        }
        if space.section == .movies {
          MediaShortcuts(space: space, library: library).padding(.bottom, AppSpacing.block)
        }
        if space.section == .books {
          BookHomeView(
            space: space, library: library, artwork: artwork,
            showLibrary: showLibrary, resume: resume, open: open)
        } else {
          PhotoHomeView(space: space, library: library, artwork: artwork,
            showLibrary: showLibrary, open: open)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, AppSpacing.detail)
    }
    .modifier(HomeScroll())
    .pageScrollEdges()
    .task { if space.section != .books { await space.loadPlaces(access) } }
    .refreshable {
      await space.open(refresh: true)
      guard space.selected == library else { return }
      await space.loadPlaces(access)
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

struct MediaHighlightLayout<Cover: View, Details: View>: View {
  var coverWidth: CGFloat = 112
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let details: () -> Details
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let vertical = type.isAccessibilitySize
    let layout = vertical
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.block))
      : AnyLayout(HStackLayout(spacing: AppSpacing.block))
    layout {
      cover().frame(width: vertical ? 124 : coverWidth)
      VStack(alignment: .leading, spacing: AppSpacing.compact, content: details)
        .frame(maxWidth: .infinity, alignment: .leading)
    }.padding(AppSpacing.block)
  }
}

private struct MediaHighlightPlaceholder: View {
  var body: some View {
    MediaHighlightLayout {
      Skeleton(radius: AppRadius.panel).aspectRatio(MediaHighlight.aspect, contentMode: .fit)
    } details: {
      Text("Featured title").font(AppType.identity)
      Text("Details").font(AppType.primary)
    }.redacted(reason: .placeholder).themePanel(radius: AppRadius.feature)
  }
}

private struct MediaHighlight: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  @State private var tone: ArtworkTone?
  static let aspect: CGFloat = 0.69

  var body: some View {
    MediaHighlightLayout {
      MediaCover(item: item, artwork: artwork, aspect: Self.aspect, radius: AppRadius.panel) { tone = $0 }
    } details: {
      if let genre = item.genres.first {
        Text(genre.genreTitle).font(AppType.secondary).foregroundStyle(AppColor.supporting)
      }
      Text(item.title).font(AppType.identity).lineLimit(3)
      Text(item.subtitle).font(AppType.primary).foregroundStyle(AppColor.supporting).lineLimit(2)
      if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
      if let overview = item.overview {
        Text(overview).font(AppType.notice).foregroundStyle(AppColor.supporting).lineLimit(3)
      }
    }
    .background {
      ArtworkToneGradient(tone: tone).background(AppColor.panel)
    }.clipShape(.rect(cornerRadius: AppRadius.feature))
  }
}
