import SwiftUI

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
      VStack(alignment: .leading, spacing: 6) {
        Text(item.title).font(.headline)
        if !item.subtitle.isEmpty { Text(item.subtitle).font(.subheadline) }
        if let overview = item.overview { Text(overview).lineLimit(4).font(.footnote) }
      }.padding().frame(maxWidth: 300, alignment: .leading)
    }
  }
}

extension MediaSection {
  var aspect: CGFloat { self == .photos || self == .games ? 1 : 2.0 / 3.0 }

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
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(MusicType.control).truncationMode(.tail)
      HStack(spacing: 6) {
        if let page {
          Text("Page \(page)").fontWeight(.medium).foregroundStyle(MusicUI.tint).layoutPriority(1)
        } else if let rating, rating > 0 {
          MediaRating(rating: rating).layoutPriority(1)
        }
        Text(subtitle)
      }.font(MusicType.secondary).foregroundStyle(.secondary)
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
      HStack(spacing: 14) {
        cover.frame(width: section == .photos ? 76 : 60)
        listCaption.frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
          .foregroundStyle(.tertiary)
      }
    } else {
      VStack(alignment: .leading, spacing: 7) {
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
      radius: layout == .wall || section == .photos && layout == .grid ? 3 : 8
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
    VStack(alignment: .leading, spacing: 4) {
      Text(item.title).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
      if !item.subtitle.isEmpty {
        Text(item.subtitle).font(MusicType.secondary).foregroundStyle(.secondary).lineLimit(2)
      }
      HStack {
        if let rating = item.rating, rating > 0 { MediaRating(rating: rating) }
        if let genre = item.genres.first { Text(genre).lineLimit(1) }
      }.font(.caption).foregroundStyle(.secondary)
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
    let gap: CGFloat = dense || photos ? 4 : 14
    let grid = GridItem(.adaptive(minimum: minimum), spacing: gap, alignment: .top)
    LazyVGrid(
      columns: [layout == .list ? GridItem(.flexible()) : grid],
      spacing: layout == .list ? 14 : dense || photos ? gap : 20
    ) {
      content()
    }.scrollTargetLayout().padding(.horizontal, layout != .list && (photos || dense) ? 6 : 16)
  }
}

struct MediaPlaceholders: View {
  let section: MediaSection
  let page: MediaTab
  let layout: MediaLayout

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if page == .home {
        MediaShelfPlaceholder(section: section, featured: true)
      } else {
        MediaGrid(section: section, layout: layout) {
          ForEach(0..<(layout == .wall ? 36 : 9), id: \.self) { _ in
            if layout == .list {
              HStack(spacing: 14) {
                MusicSkeleton().aspectRatio(section.aspect, contentMode: .fit)
                  .frame(width: section == .photos ? 76 : 60)
                labels
              }
            } else {
              VStack(alignment: .leading, spacing: 7) {
                MusicSkeleton().aspectRatio(section.aspect, contentMode: .fit)
                if section != .photos && layout != .wall { labels }
              }
            }
          }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading library")
  }

  private var labels: some View {
    VStack(alignment: .leading, spacing: 5) {
      MusicSkeleton().frame(height: 16)
      MusicSkeleton().frame(height: 12).padding(.trailing, 42)
    }
  }
}
