import SwiftUI

extension MusicCategory {
  var listRowHeight: CGFloat { self == .songs ? 56 : 64 }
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

struct MusicShelfCard: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let item: MusicItem
  let artwork: Namespace.ID
  let open: (MusicItem, Namespace.ID?) -> Void
  let isCurrent: () -> Bool

  var body: some View {
    if item.kind == "MusicAlbum" {
      AlbumCard(
        store: store, album: item, browser: browser,
        artwork: artwork,
        open: open, isCurrent: isCurrent)
    } else if item.kind == "MusicArtist" {
      HomeTile(
        title: item.title, subtitle: nil, actionLabel: "Open " + item.title,
        action: { if isCurrent() { open(item, nil) } }
      ) {
        CatalogCover(store: store, item: item, origin: store.playbackOrigin(library: browser.authorizedLibrary))
          .clipShape(.circle)
      }
    } else {
      let selection = store.playbackSelection([item], library: browser.authorizedLibrary)
      HomeTile(
        title: item.title, subtitle: item.artist, actionLabel: "Play " + item.title,
        action: {
          if isCurrent(), let selection { store.playSelection(selection) }
        }
      ) {
        CatalogCover(store: store, item: item, origin: selection?.origin)
          .overlay(alignment: .bottomTrailing) {
            ArtworkPlayGlyph(onArtwork: true).allowsHitTesting(false)
          }
      }
    }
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
        CatalogCover(store: store, item: artist, origin: origin).frame(
          width: 48, height: 48)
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
