import SwiftUI

struct MediaHome: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let showLibrary: () -> Void
  var resume: ((LibraryMedia) -> Void)?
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
        ForEach(space.homeShelves) { shelf in
          if let request = space.homeQuery(shelf),
            let feed = space.shelves[shelf]
          {
            MediaHomeShelf(
              space: space, shelf: shelf, feed: feed, request: request,
              artwork: artwork, showLibrary: showLibrary, open: { item in
                if shelf == .local, item.kind == .book, let resume { resume(item) }
                else { open(item) }
              })
            if space.section == .photos, shelf == .rediscover {
              PhotoHomeLinks(space: space, library: library, artwork: artwork, showLibrary: showLibrary)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, AppSpacing.detail)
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
  private var title: String {
    guard featured else { return "Recently added" }
    return section == .movies ? "Recently added" : section == .books ? "From the stacks" : "Rediscover"
  }
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ShelfTitle(title: title, showsChevron: false).redacted(reason: .placeholder).pagePadding()
      if featured && section == .photos {
        Skeleton(radius: AppRadius.feature).aspectRatio(PhotoHighlights.aspect, contentMode: .fit)
          .pagePadding()
      } else {
        if featured {
          MediaHighlightPlaceholder().pagePadding()
        }
        if !featured || section == .movies {
          MediaCardPlaceholders(
            width: section.shelfWidth(type), aspect: section.aspect,
            radius: section.coverRadius(in: .grid), captions: section != .photos)
            .padding(.top, featured ? AppSpacing.group : 0)
        }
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
    CardShelf {
      ForEach(0..<3) { _ in
        MediaCardPlaceholder(aspect: aspect, radius: radius, captions: captions).frame(width: width)
      }
    }.allowsHitTesting(false).accessibilityHidden(true)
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
    if space.section == .books {
      switch shelf {
      case .local, .resume: return MediaQuery(library: request.library, bookTab: .reading)
      case .recordings: return MediaQuery(library: request.library, bookTab: .audio)
      case .wanted: return MediaQuery(library: request.library, bookTab: .wanted)
      case .finished: return MediaQuery(library: request.library, bookTab: .finished)
      default: break
      }
    }
    query.limit = MediaPage.size
    return query
  }

  private var title: String {
    switch shelf {
    case .local:
      space.section == .books && space.homeRows(shelf).allSatisfy { $0.kind == .book }
        ? "Continue reading" : "Continue here"
    case .resume: "In progress"
    case .newest: "Recently added"
    case .favorites: "Favorites"
    case .wanted: BookTab.wanted.rawValue
    case .finished: BookTab.finished.rawValue
    case .unwatched: "Unwatched"
    case .recordings: "Audiobooks"
    case .videos: "Videos"
    case .rediscover: space.section == .books ? "From the stacks" : "Rediscover"
    }
  }

  @ViewBuilder private var heading: some View {
    let label = ShelfTitle(title: title).accessibilityIdentifier("media-shelf-\(shelf)")
    let seeAll = "See all \(title.lowercased())"
    if shelf == .rediscover {
      HStack(spacing: AppSpacing.compact) {
        ShelfTitle(title: title, showsChevron: false)
          .accessibilityIdentifier("media-shelf-\(shelf)")
        Button {
          Task { await feed.reload(request) }
        } label: {
          MusicUtilityLabel(
            title: space.section == .books ? "Suggest another book" : "Shuffle photos",
            symbol: "shuffle")
        }.disabled(feed.phase == .opening).accessibilityIdentifier("media-reshuffle")
      }
    } else if !request.sources.isEmpty || space.section == .photos && shelf != .local {
      NavigationLink(value: MediaGroup(title: title, request: allQuery)) { label }
        .accessibilityLabel(seeAll).accessibilityIdentifier("media-all-\(shelf)")
    } else if space.section == .books || (shelf != .local && (shelf != .resume || space.places.isEmpty)) {
      Button {
        space.configure(allQuery, on: .library)
        showLibrary()
      } label: { label }
      .accessibilityLabel(seeAll).accessibilityIdentifier("media-all-\(shelf)")
    } else {
      ShelfTitle(title: title, showsChevron: false).accessibilityIdentifier("media-shelf-\(shelf)")
    }
  }

  var body: some View {
    let rows = space.homeRows(shelf)
    let collage = space.section == .photos && shelf == .rediscover
    let continuing = space.section == .books && shelf == .local
    let featuredShelf = continuing || (space.section == .movies ? shelf == .newest : shelf == .rediscover)
    let waiting = (featuredShelf || shelf == .newest) && rows.isEmpty && feed.phase == .opening
    VStack(alignment: .leading, spacing: 0) {
      if case .failed(let message) = feed.phase {
        RetryNotice(message: "\(title) · \(message)") {
          Task { await feed.retry() }
        }.pagePadding().padding(.bottom, AppSpacing.block)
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
        heading.buttonStyle(.plain).pagePadding()
        if collage {
          PhotoHighlights(items: rows, space: space, feed: feed, artwork: artwork, open: open)
            .pagePadding()
        } else if featuredShelf, let featured = rows.first {
          let progress = featured.kind == .book ? space.localPlace(for: featured)?.bookProgress : nil
          MediaItemButton(item: featured, space: space, source: feed, open: open, bookProgress: progress) {
            MediaHighlight(item: featured, artwork: artwork, progress: progress)
          }.pagePadding()
        }
        let rest = rows.dropFirst(featuredShelf ? 1 : 0)
        if !collage && !rest.isEmpty {
          CardShelf(snapsToCards: true) {
            ForEach(rest) { item in
              let place = space.localPlace(for: item)
              let progress = item.kind == .book ? place?.bookProgress : nil
              MediaItemButton(item: item, space: space, source: feed, open: open, bookProgress: progress) {
                MediaTile(
                  item: item, space: space, layout: .grid, artwork: artwork,
                  position: place?.position, bookProgress: progress)
              }.frame(width: space.section.shelfWidth(type))
            }
          }.padding(.top, featuredShelf ? AppSpacing.group : 0)
        }
      }
    }
    .padding(.bottom, waiting || !rows.isEmpty ? AppSpacing.block : 0)
    .revealAfterLoading(waiting: waiting, populated: !rows.isEmpty)
    .task(id: MediaLoad(request: request, refresh: feed.refreshToken)) {
      await feed.prepare(request)
    }
  }
}

private struct MediaHighlightLayout<Cover: View, Details: View>: View {
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let details: () -> Details
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let vertical = type.isAccessibilitySize
    let layout = vertical
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.block))
      : AnyLayout(HStackLayout(spacing: AppSpacing.block))
    layout {
      cover().frame(width: vertical ? 124 : 112)
      VStack(alignment: .leading, spacing: AppSpacing.compact, content: details)
        .frame(maxWidth: .infinity, alignment: .leading)
    }.padding(AppSpacing.block)
  }
}

private struct MediaHighlightPlaceholder: View {
  var body: some View {
    MediaHighlightLayout {
      Skeleton(radius: 10).aspectRatio(MediaHighlight.aspect, contentMode: .fit)
    } details: {
      Text("Featured title").font(AppType.identity)
      Text("Details").font(AppType.primary)
    }.redacted(reason: .placeholder).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
  }
}

private struct MediaHighlight: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  var progress: BookProgress?
  @State private var tone: ArtworkTone?
  static let aspect: CGFloat = 0.69

  var body: some View {
    MediaHighlightLayout {
      MediaCover(item: item, artwork: artwork, aspect: Self.aspect, radius: 10) { tone = $0 }
    } details: {
      if let genre = item.genres.first {
        Text(genre).font(AppType.secondary).foregroundStyle(.secondary)
      }
      Text(item.title).font(AppType.identity).lineLimit(3)
      Text(item.subtitle).font(AppType.primary).foregroundStyle(.secondary).lineLimit(2)
      if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
      if let progress {
        if let value = progress.fraction {
          ProgressView(value: value).tint(.primary)
        }
        Label(progress.pageLabel, systemImage: "book").font(AppType.control)
      } else if let overview = item.overview {
        Text(overview).font(AppType.notice).foregroundStyle(.secondary).lineLimit(3)
      }
    }
    .background {
      ArtworkToneGradient(tone: tone).background(AppColor.panel)
    }.clipShape(.rect(cornerRadius: AppRadius.feature))
  }
}
