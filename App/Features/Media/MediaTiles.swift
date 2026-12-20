import SwiftUI

#if DEBUG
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
  @ViewBuilder let content: () -> Content
  @Environment(\.photoViewer) private var viewer

  private func select() {
    if item.kind == .photo {
      viewer?.open(item, in: source, space: space)
    } else {
      open(item)
    }
  }

  var body: some View {
    Button(action: select) {
      content().contentShape(.rect)
        .environment(\.photoFeed, ObjectIdentifier(source))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(item.title)
    .accessibilityValue(
      [item.subtitle, space.has(.favorite, on: item) ? "Favorite" : ""]
        .filter { !$0.isEmpty }.joined(separator: ", ")
    )
    .accessibilityIdentifier("media-item-" + item.id)
    .contextMenu {
      Button("Open", systemImage: "arrow.up.right", action: select)
      MediaFavoriteButton(item: item, space: space)
      if MediaMark.played.allows(item.kind) { MediaWatchedButton(item: item, space: space) }
    } preview: {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        Text(item.title).font(AppType.section)
        if !item.subtitle.isEmpty { Text(item.subtitle).font(AppType.primary) }
        if let overview = item.overview { Text(overview).lineLimit(4).font(AppType.notice) }
      }.padding().frame(maxWidth: 300, alignment: .leading)
    }
  }
}

extension MediaSection {
  var rowCoverWidth: CGFloat { self == .photos ? 76 : 60 }
  var aspect: CGFloat { self == .photos || self == .games ? 1 : 2.0 / 3.0 }

  func coverRadius(in layout: MediaLayout) -> CGFloat {
    layout == .wall || (self == .photos && layout == .grid) ? AppRadius.thumbnail : AppRadius.tile
  }

  func shelfWidth(_ type: DynamicTypeSize) -> CGFloat {
    type.isAccessibilitySize ? 188 : self == .photos ? 154 : 130
  }
}

struct MediaRating: View {
  let rating: Double

  var body: some View {
    Label(rating.formatted(.number.precision(.fractionLength(1))), systemImage: "star.fill")
      .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      .accessibilityLabel("Rating \(rating.formatted()) out of 10")
  }
}

struct MediaCardCaption: View {
  let title: String
  let subtitle: String
  var page: Int?
  var rating: Double?
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(title).font(AppType.control).truncationMode(.tail)
      HStack(spacing: AppSpacing.compact) {
        if let page {
          Text("Page \(page)").fontWeight(.medium).foregroundStyle(AppColor.tint).layoutPriority(1)
        } else if let rating, rating > 0 {
          MediaRating(rating: rating).layoutPriority(1)
        }
        Text(subtitle)
      }.font(AppType.secondary).foregroundStyle(.secondary)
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

  var body: some View {
    if layout == .list {
      HStack(spacing: AppSpacing.group) {
        cover.frame(width: section.rowCoverWidth)
        listCaption.frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
          .foregroundStyle(.tertiary)
      }
    } else {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        cover.fixedSize(horizontal: false, vertical: true)
        if layout != .wall && (section != .photos || position != nil) {
          MediaCardCaption(
            title: item.title, subtitle: item.subtitle, page: page, rating: item.rating)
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
        Image(systemName: item.kind.symbol).font(.caption.bold()).foregroundStyle(.white)
          .padding(6).background(.black.opacity(0.65), in: .circle).padding(5)
      }
    }
    .overlay(alignment: .topTrailing) {
      if MediaMark.played.allows(item.kind), space.has(.played, on: item) {
        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
          .foregroundStyle(.white, .black.opacity(0.6)).padding(6)
      }
    }
    .overlay(alignment: .bottom) {
      if let fraction = MediaResumePoint(position ?? item.resume, duration: item.duration).fraction,
        fraction > 0
      {
        GeometryReader { frame in
          Capsule().fill(.white).frame(width: frame.size.width * fraction)
        }.frame(height: 4).background(.black.opacity(0.55), in: .capsule).padding(6)
      }
    }
  }

  private var page: Int? {
    guard item.kind == .book, let position, position > 0, position < Double(Int.max) else {
      return nil
    }
    return Int(position) + 1
  }

  private var listCaption: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(item.title).font(AppType.section).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      if !item.subtitle.isEmpty {
        Text(item.subtitle).font(AppType.secondary).foregroundStyle(.secondary).lineLimit(2)
      }
      HStack {
        if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
        if let genre = item.genres.first { Text(genre).lineLimit(1) }
      }.font(AppType.secondary).foregroundStyle(.secondary)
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

  var body: some View {
    if section == .games {
      GameShelfPlaceholder(page: page)
    } else {
      library
    }
  }

  private var library: some View {
    VStack(alignment: .leading, spacing: 0) {
      if page == .home {
        if section != .photos {
          HStack(spacing: AppSpacing.compact) {
            ForEach(0..<3) { _ in
              Skeleton(radius: AppSize.target / 2).frame(height: AppSize.target)
            }
          }.pagePadding().padding(.bottom, AppSpacing.block)
        }
        MediaShelfPlaceholder(section: section, featured: true)
      } else {
        Skeleton(radius: AppSize.target / 2).frame(height: AppSize.target)
          .pagePadding().padding(.bottom, AppSpacing.compact)
        MediaGridPlaceholder(section: section, layout: layout)
      }
    }
    .padding(.top, AppSpacing.detail)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading library")
  }
}
