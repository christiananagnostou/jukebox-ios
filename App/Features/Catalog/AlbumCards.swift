import SwiftUI

struct AlbumPlaybackControl: View {
  let store: PlayerStore
  let album: MusicItem
  let origin: PlaybackOrigin?
  let action: CatalogAction
  var onArtwork = false

  var body: some View {
    let preparing = store.isPreparingAlbum(album.id, origin: origin)
    Button {
      action.perform { store.playAlbum(album, origin: origin) }
    } label: {
      ArtworkPlayGlyph(preparing: preparing, onArtwork: onArtwork)
    }.buttonStyle(.plain)
      .disabled(preparing).accessibilityLabel("Play " + album.title)
      .accessibilityValue(preparing ? "Preparing" : "")
  }
}

struct AlbumCard: View {
  nonisolated static let shelfWidth: CGFloat = 146
  let store: PlayerStore
  let album: MusicItem
  let browser: MusicBrowser
  let artwork: Namespace.ID
  let open: (MusicItem, Namespace.ID?) -> Void
  let isCurrent: () -> Bool
  var subtitle: String? = nil
  private func showAlbum() {
    if isCurrent() { open(album, artwork) }
  }
  var body: some View {
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    VStack(alignment: .leading, spacing: 9) {
      ZStack(alignment: .bottomTrailing) {
        Button(action: showAlbum) {
          CatalogCover(store: store, item: album, origin: origin, cornerRadius: 14)
            .overlay {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.11), lineWidth: 0.7)
            }
            .matchedTransitionSource(id: album.id, in: artwork) {
              $0.clipShape(.rect(cornerRadius: 14))
            }
            .shadow(color: .black.opacity(0.14), radius: 6, y: 3)
        }
        .buttonStyle(MusicButtonStyle()).accessibilityLabel("Open \(album.title)")
        AlbumPlaybackControl(
          store: store, album: album, origin: origin, action: .init(isCurrent: isCurrent), onArtwork: true)
      }
      Button(action: showAlbum) {
        AlbumCardLabels(
          title: album.title, artist: subtitle ?? album.artist, context: .album(album.id))
      }.buttonStyle(MusicButtonStyle()).accessibilityIdentifier("album-caption-" + album.id)
    }
  }
}

struct AlbumShelfSkeleton: View {
  var body: some View {
    MusicCardShelf {
      ForEach(0..<3) { _ in
        VStack(alignment: .leading, spacing: 9) {
          MusicSkeleton(radius: 14).aspectRatio(1, contentMode: .fit)
          AlbumCardLabels(title: "Album title", artist: "Artist", context: .inactive)
            .redacted(reason: .placeholder)
        }.frame(width: AlbumCard.shelfWidth)
      }
    }.allowsHitTesting(false)
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading releases")
  }
}

struct CatalogAlbumRow: View {
  let store: PlayerStore
  let album: MusicItem
  let browser: MusicBrowser
  let artwork: Namespace.ID
  let action: CatalogAction
  let open: (MusicItem, Namespace.ID?) -> Void
  var subtitle: String? = nil

  var body: some View {
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    HStack(spacing: 8) {
      Button {
        action.perform { open(album, artwork) }
      } label: {
        HStack(spacing: 12) {
          CatalogCover(store: store, item: album, origin: origin)
            .frame(width: 48, height: 48)
            .matchedTransitionSource(id: album.id, in: artwork) {
              $0.clipShape(.rect(cornerRadius: MusicUI.artworkRadius))
            }
          MusicIdentityLabel(
            title: album.title, subtitle: subtitle ?? album.artist, context: .album(album.id))
          Spacer(minLength: 4)
        }.frame(minHeight: MusicCategory.albums.listRowHeight).contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open \(album.title)")
      AlbumPlaybackControl(store: store, album: album, origin: origin, action: action)
    }
  }
}
