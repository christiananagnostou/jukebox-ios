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
  let columnGap: CGFloat = 12
  let rowGap: CGFloat = 18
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
    rowHeight = max(category.listRowHeight, title + 4 + support + 4)
    cardDetails = switch category {
    case .artists: 8 + title
    case .albums:
      9
        + max(
          title + 3 + line(.caption1),
          UIFontMetrics(forTextStyle: .subheadline).scaledValue(
            for: AlbumCardLabels.minimumHeight, compatibleWith: traits))
    case .songs: 8 + title + 4 + support + 6 + max(MusicUI.target, support)
    }
  }
}

struct CatalogLoadingLabels: View {
  let category: MusicCategory
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      MusicSkeleton().frame(maxWidth: 190).frame(height: 12)
      if category != .artists {
        MusicSkeleton().frame(maxWidth: 130).frame(height: 10)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct CatalogLoadingRows: View {
  var category: MusicCategory = .songs
  var rows = 4
  var spacing: CGFloat = 8
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let metrics = CatalogItemMetrics(category: category, typeSize: typeSize)
    VStack(spacing: spacing) {
      ForEach(0..<rows, id: \.self) { _ in
        HStack(spacing: 12) {
          MusicSkeleton(radius: category == .artists ? 24 : MusicUI.artworkRadius)
            .catalogRowArtwork(category)
          CatalogLoadingLabels(category: category)
          Spacer(minLength: MusicUI.target)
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

struct MusicCardShelf<Cards: View>: View {
  @ViewBuilder let cards: () -> Cards

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(alignment: .top, spacing: 14, content: cards).musicPagePadding()
    }.scrollIndicators(.hidden)
  }
}

struct CatalogCover: View {
  let store: PlayerStore
  let item: MusicItem
  let origin: PlaybackOrigin?
  let cornerRadius: CGFloat
  init(
    store: PlayerStore, item: MusicItem, origin: PlaybackOrigin?,
    cornerRadius: CGFloat = MusicUI.artworkRadius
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
    let item: MusicItem
    let origin: PlaybackOrigin?
  }
  var body: some View {
    let input = Input(item: item, origin: origin)
    let data = origin.flatMap { store.cover(item, origin: $0) }
    Group {
      if item.kind == "MusicArtist" {
        Circle().fill(MusicUI.placeholder).aspectRatio(1, contentMode: .fit)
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
              .strokeBorder(MusicUI.border, lineWidth: 1).allowsHitTesting(false)
          }
      }
    }.task(id: input) {
      guard let origin = input.origin else { return }
      await store.loadCover(input.item, origin: origin)
    }
  }
}
struct LibraryStatus: View {
  let browser: MusicBrowser
  var body: some View {
    if let error = browser.libraryError {
      RetryNotice(message: error) { Task { await browser.loadLibraries() } }
    } else if browser.loadingLibraries {
      MusicLoadingText(label: "Loading music libraries").frame(minHeight: 80)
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
        HStack(alignment: .center, spacing: 24) {
          artwork.frame(width: 216)
          identity.frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        VStack(alignment: .leading, spacing: 16) {
          artwork.frame(width: 216)
            .frame(maxWidth: .infinity)
          identity.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.padding(.top, 4)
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
      HStack(spacing: 12) {
        CatalogCover(store: store, item: artist, origin: origin).catalogRowArtwork(.artists)
        VStack(alignment: .leading, spacing: 3) {
          MusicOverflowText(text: artist.title, context: .artist(artist.id))
            .font(MusicType.primary.weight(.medium)).foregroundStyle(.primary)
          if let subtitle { Text(subtitle).font(MusicType.support).foregroundStyle(.secondary) }
        }
        Spacer(minLength: 4)
      }.frame(minHeight: MusicCategory.artists.listRowHeight).contentShape(.rect)
    }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open artist \(artist.title)")
      .accessibilityIdentifier("artist-" + artist.id)
  }
}
