import SwiftUI

#if DEBUG
  #Preview("Books — Continue reading progress") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    let books = MediaSpace(section: .books, service: catalog)
    let artwork = MediaArtwork(service: catalog)
    let short = LibraryMedia(id: "coast", title: "On distant shores", kind: .book,
      format: "pdf", authors: ["A. Rowan"])
    let long = LibraryMedia(id: "crossings", title: "Long crossings", kind: .book,
      imageTag: "wide", authors: ["M. Reed"])
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      ForEach([DynamicTypeSize.large, .accessibility3], id: \.self) { type in
        HStack(alignment: .top, spacing: AppSpacing.group) {
          MediaTile(
            item: short, space: books, layout: .grid, artwork: artwork,
            bookProgress: MediaPlace(id: short.id, position: 11, pageCount: 48).bookProgress)
            .frame(width: MediaSection.books.shelfWidth(type))
          MediaTile(
            item: long, space: books, layout: .grid, artwork: artwork,
            bookProgress: MediaPlace(id: long.id, position: 1031, pageCount: 1420).bookProgress)
            .frame(width: MediaSection.books.shelfWidth(type))
        }
        .environment(\.dynamicTypeSize, type)
      }
    }
  }
  #Preview("Books — opening Home at large type") {
    MediaPlaceholders(section: .books, page: .home, layout: .grid)
      .environment(\.dynamicTypeSize, .accessibility1)
  }
  #Preview("Photos — opening in contact sheet layout, RTL") {
    MediaPlaceholders(section: .photos, page: .library, layout: .wall)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct MediaItemButton<Content: View>: View {
  let item: LibraryMedia
  let space: MediaSpace
  let source: MediaBrowser
  let open: (LibraryMedia) -> Void
  var bookProgress: BookProgress?
  var collage: PhotoCollage?
  @ViewBuilder let content: () -> Content
  @Environment(\.photoViewer) private var viewer

  private func select() {
    if item.kind == .photo {
      viewer?.open(item, in: source, space: space, collage: collage)
    } else {
      open(item)
    }
  }

  private var bookStatus: String {
    guard space.isFinishedBook(item) else { return bookProgress?.accessibilityValue ?? "" }
    guard let date = space.finishedDate(for: item) else { return "Finished, date unknown" }
    let day = date.formatted(date: .long, time: .omitted)
    return item.kind == .audioBook ? "Finished, last played \(day)" : "Finished, \(day)"
  }

  var body: some View {
    Button(action: select) {
      content().contentShape(.rect)
        .environment(\.photoFeed, ObjectIdentifier(source))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.title)
    .accessibilityValue(
      [item.kind == .audioBook ? "Audiobook" : "", item.subtitle, bookStatus,
       space.has(.favorite, on: item) ? "Favorite" : ""]
        .filter { !$0.isEmpty }.joined(separator: ", ")
    )
    .accessibilityIdentifier("media-item-" + item.id)
    .contextMenu {
      if item.kind == .photo, let viewer {
        Button("View photo", systemImage: "photo", action: select)
        Button("Photo information", systemImage: AppSymbol.information) {
          viewer.open(item, in: source, space: space, collage: collage, showInformation: true)
        }
        PhotoFolderButton(item: item, source: source)
      } else {
        Button("Open", systemImage: "arrow.up.right", action: select)
      }
      MediaFavoriteButton(item: item, space: space)
      if item.isBook {
        BookListAction(item: item, space: space, list: .wanted)
        BookListAction(item: item, space: space, list: .finished)
      }
      if MediaMark.played.allows(item.kind) { MediaWatchedButton(item: item, space: space) }
    } preview: {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        Text(item.title).font(AppType.section)
        if !item.subtitle.isEmpty { Text(item.subtitle).font(AppType.primary) }
        if let overview = item.overview { Text(overview).lineLimit(4).font(AppType.notice) }
      }.padding().frame(maxWidth: AppSize.previewWidth, alignment: .leading)
    }
    .accessibilityActions {
      PhotoFolderButton(item: item, source: source)
    }
  }
}

extension MediaSection {
  var rowCoverWidth: CGFloat { self == .photos ? 76 : 60 }
  var aspect: CGFloat { self == .photos ? 1 : 2.0 / 3.0 }

  func coverRadius(in layout: MediaLayout) -> CGFloat {
    layout == .wall || (self == .photos && layout == .grid) ? AppRadius.thumbnail : AppRadius.tile
  }

  func shelfWidth(_ type: DynamicTypeSize) -> CGFloat {
    type.isAccessibilitySize ? 188 : self == .photos ? 154 : 124
  }
}

struct MediaRating: View {
  let rating: Double

  var body: some View {
    Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
      .font(AppType.secondary).foregroundStyle(AppColor.supporting)
      .accessibilityLabel("Rating \(rating.formatted()) out of 10")
  }
}

struct BookPageLabel: View {
  let progress: BookProgress

  var body: some View {
    ViewThatFits(in: .horizontal) {
      Text(progress.pageLabel)
      if let count = progress.pageCount { Text("\(progress.page)/\(count)") }
    }
    .lineLimit(1).minimumScaleFactor(0.8)
    .accessibilityElement(children: .ignore).accessibilityLabel(progress.pageLabel)
  }
}

struct MediaCardCaption: View {
  let title: String
  let subtitle: String
  var bookProgress: BookProgress?
  var rating: Double?
  var body: some View {
    VStack(alignment: .leading, spacing: bookProgress == nil ? AppSpacing.detail : 2) {
      Text(title).font(AppType.control).truncationMode(.tail)
      if let bookProgress {
        BookPageLabel(progress: bookProgress).font(AppType.secondary).foregroundStyle(AppColor.tint)
      }
      HStack(spacing: AppSpacing.compact) {
        if bookProgress == nil, let rating, rating > 0 {
          MediaRating(rating: rating).layoutPriority(1)
        }
        Text(subtitle)
      }.font(AppType.secondary).foregroundStyle(AppColor.supporting)
    }
    .lineLimit(1, reservesSpace: true)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct MediaTile: View {
  let item: LibraryMedia
  let space: MediaSpace
  let layout: MediaLayout
  let artwork: MediaArtwork
  private var section: MediaSection { space.section }
  var position: Double?
  var bookProgress: BookProgress?
  private var finished: Bool { space.isFinishedBook(item) }

  var body: some View {
    if layout == .list {
      HStack(spacing: AppSpacing.group) {
        cover.frame(width: section.rowCoverWidth)
        listCaption.frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
          .foregroundStyle(.tertiary)
      }
    } else {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        cover.fixedSize(horizontal: false, vertical: true)
        if layout != .wall && (section != .photos || position != nil) {
          MediaCardCaption(
            title: item.title, subtitle: item.subtitle, bookProgress: finished ? nil : bookProgress, rating: item.rating)
        }
      }
    }
  }

  private var cover: some View {
    MediaCover(
      item: item, artwork: artwork, aspect: section.aspect,
      radius: section.coverRadius(in: layout)
    )
    .overlay(alignment: .bottomLeading) {
      if item.kind == .audioBook || item.kind == .video {
        Image(systemName: item.kind.symbol).font(.caption.bold()).foregroundStyle(AppColor.onArtwork)
          .padding(AppSpacing.inset).background(AppColor.artworkBadge, in: .circle).padding(AppSpacing.inset)
      }
    }
    .overlay(alignment: finished ? .topLeading : .topTrailing) {
      if item.isBook, space.has(.favorite, on: item) {
        Image(systemName: "heart.fill").font(AppType.secondary).foregroundStyle(AppColor.onArtwork)
          .padding(AppSpacing.inset).background(AppColor.artworkBadge, in: .circle).padding(AppSpacing.inset)
      }
    }
    .overlay(alignment: .topTrailing) {
      if finished || (MediaMark.played.allows(item.kind) && space.has(.played, on: item)) {
        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
          .foregroundStyle(AppColor.onArtwork, AppColor.artworkBadge).padding(AppSpacing.inset)
          .accessibilityLabel(finished ? "Finished" : "Watched")
      }
    }
    .overlay(alignment: .bottom) {
      if item.kind == .book {
        if !finished, let fraction = bookProgress?.fraction {
          ProgressView(value: fraction)
            .progressViewStyle(.linear)
            .tint(AppColor.playbackTint)
            .background(.regularMaterial, in: .capsule)
            .environment(\.colorScheme, .light)
            .padding(AppSpacing.inset)
            .accessibilityHidden(true)
        }
      } else if !finished, let fraction = MediaResumePoint(position ?? item.resume, duration: item.duration).fraction,
        fraction > 0
      {
        GeometryReader { frame in
          Capsule().fill(AppColor.onArtwork).frame(width: frame.size.width * fraction)
        }.frame(height: AppSize.progressBar).background(AppColor.artworkTrack, in: .capsule).padding(AppSpacing.inset)
      }
    }
  }

  private var listCaption: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(item.title).font(AppType.section).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      if !item.subtitle.isEmpty {
        Text(item.subtitle).font(AppType.secondary).foregroundStyle(AppColor.supporting).lineLimit(2)
      }
      if !finished, let bookProgress {
        BookPageLabel(progress: bookProgress).font(AppType.secondary).foregroundStyle(AppColor.supporting)
      }
      HStack {
        if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
        if let genre = item.genres.first { Text(genre.genreTitle).lineLimit(1) }
      }.font(AppType.secondary).foregroundStyle(AppColor.supporting)
    }.multilineTextAlignment(.leading)
  }
}

struct MediaGrid<Content: View>: View {
  let section: MediaSection
  let layout: MediaLayout
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let dense = layout == .wall
    let photos = section == .photos
    let minimum: CGFloat =
      dense ? (photos ? 54 : 74) : photos ? 100 : type.isAccessibilitySize ? 230 : 144
    let gap = dense || photos ? AppSpacing.detail : AppSpacing.group
    let grid = GridItem(.adaptive(minimum: minimum), spacing: gap, alignment: .top)
    LazyVGrid(
      columns: [layout == .list ? GridItem(.flexible()) : grid],
      spacing: layout == .list ? AppSpacing.group : dense || photos ? gap : AppSpacing.block
    ) {
      content()
    }.scrollTargetLayout().pagePadding()
  }
}

struct MediaCardPlaceholder: View {
  let aspect: CGFloat
  let radius: CGFloat
  let captions: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Skeleton(radius: radius).aspectRatio(aspect, contentMode: .fit)
        .fixedSize(horizontal: false, vertical: true)
      if captions {
        MediaCardCaption(title: "Sample title", subtitle: "Details").redacted(reason: .placeholder)
      }
    }
  }
}

struct MediaGridPlaceholder: View {
  let section: MediaSection
  let layout: MediaLayout

  var body: some View {
    MediaGrid(section: section, layout: layout) {
      ForEach(0..<(layout == .wall ? 36 : 9), id: \.self) { _ in
        if layout == .list {
          HStack(spacing: AppSpacing.group) {
            Skeleton(radius: section.coverRadius(in: layout)).aspectRatio(section.aspect, contentMode: .fit)
              .frame(width: section.rowCoverWidth)
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              Text("Sample title").font(AppType.section)
              Text("Details").font(AppType.secondary)
            }.redacted(reason: .placeholder).frame(maxWidth: .infinity, alignment: .leading)
          }
        } else {
          MediaCardPlaceholder(
            aspect: section.aspect, radius: section.coverRadius(in: layout),
            captions: section != .photos && layout != .wall)
        }
      }
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading library")
  }
}

struct MediaPlaceholders: View {
  let section: MediaSection
  let page: MediaTab
  let layout: MediaLayout

  @Environment(\.mediaCanvas) private var canvas
  @FocusState private var focused: Bool

  var body: some View {
    if page == .home {
      HomeViewport(canvas: canvas) {
        VStack(alignment: .leading, spacing: 0) {
          switch section {
          case .movies: MovieHomeLoading()
          case .photos: PhotoHomeLoading()
          case .books: BookHomeLoading()
          }
        }
      }
    } else {
      MediaScrollView(page: page) {
        if page == .library {
          MediaGridPlaceholder(section: section, layout: layout)
        } else {
          if section == .books { BookCreditLoading().pagePadding() }
          SearchIndexLoading(section: section).pagePadding()
        }
      }
      .scrollDisabled(true)
      .browseBar {
        if page == .search {
          MediaSearchField(
            title: "Search \(section.rawValue.lowercased())", text: .constant(""), focused: $focused
          ).browseToolbar.disabled(true).accessibilityHidden(true)
        } else {
          BrowseToolbar {
            LibraryControlGroup {
              PageActionLabel(title: "Favorites", symbol: "heart")
              PageActionLabel.filter("Sort and filter", active: false)
              MediaLayoutControl(layout: .constant(layout), section: section)
            }.disabled(true).accessibilityHidden(true)
          }
          LibraryControlRow {
            switch section {
            case .photos: PhotoCategories(selection: .all) { _ in }
            case .books: BookCategories(selection: .all) { _ in }
            case .movies:
              Text(section.rawValue).font(AppType.section).pageControlLabel()
              Spacer(minLength: 0)
            }
          }.disabled(true).accessibilityHidden(true)
        }
      }
    }
  }
}
