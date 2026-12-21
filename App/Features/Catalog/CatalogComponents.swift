import SwiftUI
import UIKit

extension MusicCategory {
  var listRowHeight: CGFloat { self == .songs ? 56 : 64 }
}

extension View {
  func catalogRowArtwork(_ category: MusicCategory) -> some View {
    let side: CGFloat = category == .songs ? 40 : 48
    return frame(width: side, height: side)
  }
}

struct CatalogItemMetrics {
  let columnGap = AppSpacing.group
  let rowGap = AppSpacing.block
  let minimumWidth: CGFloat
  let rowHeight: CGFloat
  let cardDetails: CGFloat

  @MainActor init(category: MusicCategory, typeSize: DynamicTypeSize) {
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    func line(_ style: UIFont.TextStyle) -> CGFloat {
      ceil(UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight)
    }
    let title = line(.subheadline)
    let support = line(.caption2)
    minimumWidth = typeSize.isAccessibilitySize ? 188 : 104
    rowHeight = max(category.listRowHeight, title + AppSpacing.detail + support + AppSpacing.detail)
    cardDetails = switch category {
    case .artists: AppSpacing.compact + title
    case .albums:
      AppSpacing.compact
        + max(
          title + AppSpacing.detail + line(.caption1),
          UIFontMetrics(forTextStyle: .subheadline).scaledValue(
            for: AlbumCardLabels.minimumHeight, compatibleWith: traits))
    case .songs: AppSpacing.compact + title + AppSpacing.detail + support + AppSpacing.compact + max(AppSize.target, support)
    }
  }
}

struct CatalogArtistName: View {
  let title: String
  let context: MusicTextContext

  var body: some View {
    MusicOverflowText(text: title, context: context)
      .font(AppType.primary.weight(.medium)).foregroundStyle(.primary)
  }
}

struct CatalogLoadingLabels: View {
  let category: MusicCategory
  var layout: CatalogLayout = .list

  var body: some View {
    Group {
      switch (category, layout) {
      case (.artists, _):
        CatalogArtistName(title: "Artist name", context: .inactive)
      case (.albums, .grid):
        AlbumCardLabels(title: "Album title", artist: "Artist", context: .inactive)
      default:
        MusicIdentityLabel(title: "Music title", subtitle: "Artist name", context: .inactive)
      }
    }.redacted(reason: .placeholder)
  }
}

struct CatalogLoadingRows: View {
  var category: MusicCategory = .songs
  var rows = 4
  var spacing: CGFloat = AppSpacing.compact
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let metrics = CatalogItemMetrics(category: category, typeSize: typeSize)
    VStack(spacing: spacing) {
      ForEach(0..<rows, id: \.self) { _ in
        HStack(spacing: AppSpacing.group) {
          Skeleton(radius: category == .artists ? 24 : AppRadius.artwork)
            .catalogRowArtwork(category)
          CatalogLoadingLabels(category: category)
          Spacer(minLength: AppSize.target)
        }.frame(height: metrics.rowHeight)
      }
    }.accessibilityHidden(true).allowsHitTesting(false)
  }
}

struct CatalogAction {
  let isCurrent: () -> Bool
  var select: (() -> Void) -> Void = { $0() }

  func perform(_ action: () -> Void) {
    if isCurrent() { select(action) }
  }
}

struct CatalogCover: View {
  let store: PlayerStore
  let item: MusicItem
  let origin: PlaybackOrigin?
  let cornerRadius: CGFloat
  init(
    store: PlayerStore, item: MusicItem, origin: PlaybackOrigin?,
    cornerRadius: CGFloat = AppRadius.artwork
  ) {
    self.store = store
    self.item = item
    self.origin = origin
    self.cornerRadius = cornerRadius
  }
  #if DEBUG
    private var measuresPlayerSurface = false
    func measuredPlayerArtwork() -> Self {
      var copy = self
      copy.measuresPlayerSurface = true
      return copy
    }
  #endif
  private func artwork(_ data: Data?) -> CoverArt {
    var result = CoverArt(
      data: data,
      demo: store.isFixture && item.imageTag != nil && item.kind != "Playlist"
        && !item.id.hasSuffix("5"),
      fallbackTitle: item.title, cornerRadius: cornerRadius)
    #if DEBUG
      if measuresPlayerSurface { result = result.measuredPlayerArtwork() }
    #endif
    return result
  }
  private struct Input: Equatable {
    let image: String?
    let tag: String?
    let origin: PlaybackOrigin?
  }
  @State private var displayed: ArtworkCache.Display?
  var body: some View {
    let input = Input(image: item.imageID, tag: item.imageTag, origin: origin)
    let data = origin.flatMap { store.cover(item, origin: $0) }
    Group {
      if item.kind == "MusicArtist" {
        Circle().fill(AppColor.placeholder).aspectRatio(1, contentMode: .fit)
          .overlay {
            if let data {
              CoverArt(data: data, demo: false).clipShape(.circle)
            } else {
              Image(systemName: "person.fill").font(.system(size: 28)).foregroundStyle(.secondary)
            }
          }.clipShape(.circle).accessibilityHidden(true)
      } else {
        artwork(data)
          .hueRotation(
            .degrees(
              data == nil && store.isFixture && item.kind != "Playlist"
                ? Double(item.id.utf8.reduce(0) { ($0 + Int($1)) % 90 }) : 0)
          )
          .overlay {
            RoundedRectangle(cornerRadius: cornerRadius)
              .strokeBorder(AppColor.border, lineWidth: 1).allowsHitTesting(false)
          }
      }
    }.task(id: input) {
      displayed = nil
      guard let origin, !Task.isCancelled else { return }
      let cover = await store.displayCover(item, origin: origin)
      if !Task.isCancelled { displayed = cover }
    }.onDisappear { displayed = nil }
  }
}
struct LibraryStatus: View {
  let browser: MusicBrowser
  var body: some View {
    if let error = browser.libraryError {
      RetryNotice(message: error) { Task { await browser.loadLibraries() } }
    } else if browser.loadingLibraries {
      LoadingText(label: "Loading music libraries").frame(minHeight: 80)
    } else if browser.libraries.isEmpty {
      MusicEmptyState(
        title: "No music libraries", systemImage: "music.note",
        message: "Check Music library access for this account in Jellyfin.")
    }
  }
}

struct MusicDetailHeader<Identity: View>: View {
  let store: PlayerStore
  let item: MusicItem
  let origin: PlaybackOrigin?
  let identity: Identity
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize
  init(
    store: PlayerStore, item: MusicItem, origin: PlaybackOrigin?,
    @ViewBuilder identity: () -> Identity
  ) {
    self.store = store
    self.item = item
    self.origin = origin
    self.identity = identity()
  }
  var body: some View {
    Group {
      if sizeClass == .regular && !typeSize.isAccessibilitySize {
        HStack(alignment: .center, spacing: AppSpacing.section) {
          artwork.frame(width: 216)
          identity.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(alignment: .leading, spacing: AppSpacing.block) {
          artwork.frame(width: 216)
            .frame(maxWidth: .infinity)
          identity.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.padding(.top, AppSpacing.detail)
  }
  private var artwork: some View { CatalogCover(store: store, item: item, origin: origin) }
}

struct MusicHeroTitle: View {
  let text: String
  @ScaledMetric(relativeTo: .title3) private var size = 22.0
  var body: some View {
    Text(text).font(.system(size: size, weight: .semibold))
      .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
  }
}

struct MusicArtworkBackdrop: View {
  let store: PlayerStore
  let item: MusicItem
  let origin: PlaybackOrigin?
  var startPoint: UnitPoint = .top
  var body: some View {
    ArtworkToneGradient(tone: store.coverTone(item, origin: origin), startPoint: startPoint)
      .visualEffect { gradient, geometry in
        let gap = max(0, geometry.frame(in: .scrollView(axis: .vertical)).minY)
        return gradient.scaleEffect(x: 1, y: 1 + gap / max(1, geometry.size.height), anchor: .bottom)
      }
  }
}

struct CatalogArtistRow: View {
  let store: PlayerStore
  let artist: MusicItem
  let origin: PlaybackOrigin?
  let open: () -> Void
  var subtitle: String? = nil
  var body: some View {
    Button(action: open) {
      HStack(spacing: AppSpacing.group) {
        CatalogCover(store: store, item: artist, origin: origin).catalogRowArtwork(.artists)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          CatalogArtistName(title: artist.title, context: .artist(artist.id))
          if let subtitle { Text(subtitle).font(AppType.support).foregroundStyle(.secondary) }
        }
        Spacer(minLength: 4)
      }.frame(minHeight: MusicCategory.artists.listRowHeight).contentShape(.rect)
    }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open artist \(artist.title)")
      .accessibilityIdentifier("artist-" + artist.id)
  }
}
