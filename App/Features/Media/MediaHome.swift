import SwiftUI

struct MediaHome: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let showLibrary: () -> Void
  let open: (LibraryMedia) -> Void

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        if space.section != .photos, space.libraries.count > 1 {
          MediaLibraryName(space: space, title: library.title).musicPagePadding()
        }
        if space.section != .photos { MediaShortcuts(space: space, library: library) }
        ForEach(space.homeShelves) { shelf in
          if let request = space.homeQuery(shelf),
            let feed = space.shelves[shelf]
          {
            MediaHomeShelf(
              space: space, shelf: shelf, feed: feed, request: request,
              artwork: artwork, showLibrary: showLibrary, open: open)
            if space.section == .photos, shelf == .rediscover {
              PhotoHomeLinks(space: space, library: library, artwork: artwork, showLibrary: showLibrary)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 8)
    }
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .task { await space.loadPlaces(access) }
    .refreshable {
      await space.open(refresh: true)
      guard space.selected == library else { return }
      await space.loadPlaces(access)
    }
  }
}

struct MediaShelfPlaceholder: View {
  let section: MediaSection
  let featured: Bool
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Recently added").font(.title3.bold()).frame(minHeight: 44)
        .redacted(reason: .placeholder).musicPagePadding()
      if featured && section == .photos {
        MusicSkeleton(radius: 20).aspectRatio(1.55, contentMode: .fit).musicPagePadding()
      } else {
        if featured {
          MusicSkeleton(radius: 18).frame(height: 194).musicPagePadding()
        }
        MediaCardPlaceholders(
          width: section.shelfWidth(type), aspect: section.aspect,
          radius: section == .photos ? 3 : 8, captions: section != .photos)
      }
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading \(section.rawValue)")
  }
}

struct MediaCardPlaceholders: View {
  let width: CGFloat
  let aspect: CGFloat
  let radius: CGFloat
  var captions = true

  var body: some View {
    ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: 12) {
        ForEach(0..<3) { _ in
          VStack(alignment: .leading, spacing: 7) {
            MusicSkeleton(radius: radius).aspectRatio(aspect, contentMode: .fit)
            if captions {
              MediaCardCaption(title: "Sample title", subtitle: "Details")
                .redacted(reason: .placeholder)
            }
          }.frame(width: width)
        }
      }.musicPagePadding()
    }.scrollIndicators(.hidden).allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct MediaHomeShelf: View {
  let space: MediaSpace
  let shelf: MediaShelf
  let feed: MediaBrowser
  let request: MediaQuery
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.dynamicTypeSize) private var type

  private var allQuery: MediaQuery {
    var query = request
    query.limit = MediaPage.size
    return query
  }

  private var title: String {
    switch shelf {
    case .local: "Continue here"
    case .resume: "In progress"
    case .newest: "Recently added"
    case .favorites: "Favorites"
    case .unwatched: "Unwatched"
    case .recordings: "Audiobooks"
    case .videos: "Videos"
    case .rediscover: space.section == .books ? "From the stacks" : "Rediscover"
    }
  }

  var body: some View {
    let rows = space.homeRows(shelf)
    let collage = space.section == .photos && shelf == .rediscover
    let featuredShelf = space.section == .movies ? shelf == .newest : shelf == .rediscover
    let waiting = (featuredShelf || shelf == .newest) && rows.isEmpty && feed.phase == .opening
    VStack(alignment: .leading, spacing: 12) {
      if case .failed(let message) = feed.phase {
        RetryNotice(message: "\(title) · \(message)") {
          Task { await feed.retry() }
        }.musicPagePadding().padding(.bottom, 12)
      }
      if rows.isEmpty {
        if waiting {
          MediaShelfPlaceholder(section: space.section, featured: featuredShelf)
        } else if collage, feed.phase == .ready {
          ContentUnavailableView("No photos yet", systemImage: "photo",
            description: Text("Use the plus button to add photos."))
        } else if shelf == .newest, feed.phase == .ready, feed.items.isEmpty {
          ContentUnavailableView(
            "Library empty", systemImage: space.section.symbol,
            description: Text("Pull down to refresh."))
        }
      } else {
        HStack {
          Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("media-shelf-\(shelf)")
          Spacer()
          if shelf == .rediscover {
            Button {
              Task { await feed.reload(request) }
            } label: {
              MusicUtilityLabel(
                title: space.section == .books ? "Suggest another book" : "Shuffle photos",
                symbol: "shuffle")
            }.disabled(feed.phase == .opening).accessibilityIdentifier("media-reshuffle")
          } else if !request.sources.isEmpty || space.section == .photos && shelf != .local {
            NavigationLink(value: MediaGroup(title: title, request: allQuery)) {
              Text("See all").font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
          } else if shelf != .local, shelf != .resume || space.places.isEmpty {
            Button {
              space.configure(allQuery, on: .library)
              showLibrary()
            } label: {
              Label("See all", systemImage: "chevron.right").labelStyle(.titleOnly)
                .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }.accessibilityLabel("See all \(title.lowercased())")
              .accessibilityIdentifier("media-all-\(shelf)")
          }
        }.musicPagePadding()
        if collage {
          PhotoHighlights(items: rows, space: space, feed: feed, artwork: artwork, open: open)
            .musicPagePadding()
        } else if featuredShelf, let featured = rows.first {
          MediaItemButton(item: featured, space: space, source: feed, open: open) {
            MediaHighlight(item: featured, artwork: artwork)
          }.musicPagePadding()
        }
        let rest = rows.dropFirst(featuredShelf ? 1 : 0)
        if !collage && !rest.isEmpty {
          ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
              ForEach(rest) { item in
                MediaItemButton(item: item, space: space, source: feed, open: open) {
                  MediaTile(
                    item: item, space: space, layout: .grid, artwork: artwork,
                    position: space.places.first(where: { $0.id == item.id })?.position)
                }.frame(width: space.section.shelfWidth(type))
              }
            }.scrollTargetLayout().musicPagePadding()
          }.scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden)
        }
      }
    }
    .padding(.bottom, waiting || !rows.isEmpty ? 20 : 0)
    .revealAfterLoading(waiting: waiting, populated: !rows.isEmpty)
    .task(id: MediaLoad(request: request, refresh: feed.refreshToken)) {
      await feed.prepare(request)
    }
  }
}

private struct MediaHighlight: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  @State private var tone: ArtworkTone?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let vertical = type.isAccessibilitySize
    let layout =
      vertical
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
      : AnyLayout(HStackLayout(spacing: 16))
    layout {
      MediaCover(item: item, artwork: artwork, aspect: 0.69, radius: 10) { tone = $0 }
        .frame(width: vertical ? 124 : 112)
      VStack(alignment: .leading, spacing: 7) {
        if let genre = item.genres.first {
          Text(genre).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        Text(item.title).font(.title2.bold()).lineLimit(3)
        Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
        if let overview = item.overview {
          Text(overview).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(16).background {
      ArtworkToneGradient(tone: tone).background(MusicUI.panel)
    }.clipShape(.rect(cornerRadius: 18))
  }
}
