import SwiftUI

#if DEBUG
  #Preview("Album tracks — large type and RTL") {
    @Previewable @State var store = PlayerStore.preview()
    VStack(spacing: 0) {
      AlbumTrackSkeleton()
      ForEach(CatalogFixtures.tracks(CatalogFixtures.album(2))) { track in
        CatalogSongRow(
          song: CatalogSong(
            store: store, track: track, selection: nil, action: .init(isCurrent: { false }),
            open: { _ in }, find: { _, _ in }),
          albumIndex: track.number - 1)
      }
    }.pagePadding().background(AppColor.canvas)
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif

@MainActor struct CatalogSong {
  let store: PlayerStore
  let track: MusicItem
  let selection: PlaybackSelection?
  let action: CatalogAction
  let open: (MusicItem) -> Void
  let find: ((String, MusicCategory) -> Void)?

  var cover: CatalogCover { CatalogCover(store: store, item: track, origin: selection?.origin) }

  func play(at index: Int = 0) {
    guard let selection else { return }
    action.perform { store.playSelection(selection, startAt: index) }
  }

  func enqueue(next: Bool) {
    action.perform { store.enqueue(track, next: next, origin: selection?.origin) }
  }
}

struct CatalogSongRow: View {
  let song: CatalogSong
  var queueIndex = 0
  var albumIndex: Int? = nil
  var subtitle: String? = nil
  var information: (() -> Void)? = nil

  var body: some View {
    let track = song.track
    HStack(spacing: AppSpacing.group) {
      Button {
        song.play(at: albumIndex ?? queueIndex)
      } label: {
        if albumIndex != nil {
          AlbumTrackLabel(track: track)
        } else {
          HStack(spacing: AppSpacing.group) {
            song.cover.catalogRowArtwork(.songs)
            MusicIdentityLabel(
              title: track.title, subtitle: subtitle ?? track.artist + " · " + track.album,
              context: .track(track.id)).layoutPriority(1)
            Spacer(minLength: AppSpacing.detail)
          }.frame(minHeight: MusicCategory.songs.listRowHeight).contentShape(.rect)
        }
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Play \(track.title)")
        .accessibilityValue(
          [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: ", ")
        )
        .accessibilityIdentifier("song-" + track.id)
        .contextMenu {
          CatalogSongMenu(song: song, index: albumIndex ?? queueIndex, information: information)
        }
      CatalogSongActions(song: song, index: albumIndex ?? queueIndex, information: information)
    }
  }
}

private struct AlbumTrackLabel: View {
  let track: MusicItem?
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .caption) private var numberWidth: CGFloat = 24

  var body: some View {
    let number = track?.number ?? 1
    let id = track?.id ?? ""
    let duration = MusicDurationLabel(seconds: track?.duration ?? 180)
      .accessibilityIdentifier("album-track-duration-" + id)
    HStack(spacing: AppSpacing.group) {
      Text(number > 0 ? String(number) : "—")
        .font(AppType.secondary.monospacedDigit()).foregroundStyle(AppColor.supporting)
        .frame(width: numberWidth).accessibilityIdentifier("album-track-number-" + id)
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        MusicIdentityLabel(
          title: track?.title ?? "Track title", subtitle: track?.artist ?? "Artist",
          context: track == nil ? .inactive : .track(id))
        if typeSize.isAccessibilitySize { duration }
      }.layoutPriority(1)
      Spacer(minLength: AppSpacing.detail)
      if !typeSize.isAccessibilitySize { duration.fixedSize() }
    }.frame(minHeight: MusicCategory.songs.listRowHeight).contentShape(.rect)
  }
}

struct AlbumTrackSkeleton: View {
  var body: some View {
    AlbumTrackLabel(track: nil)
      .padding(.trailing, AppSize.target + AppSpacing.group)
      .redacted(reason: .placeholder).accessibilityHidden(true)
  }
}

struct SongArtistMenu: View {
  let artists: [MusicCredit]
  let visit: (MusicItem) -> Void

  var body: some View {
    if artists.count > 1 {
      Menu("Artists", systemImage: "person.2") { actions }
    } else {
      actions
    }
  }

  var actions: some View {
    ForEach(artists) { credit in
      Button {
        visit(credit.item)
      } label: {
        Label { Text(credit.name).lineLimit(1) } icon: { Image(systemName: "person") }
      }
    }
  }
}

struct CatalogSongActions: View {
  let song: CatalogSong
  var index = 0
  var information: (() -> Void)? = nil

  var body: some View {
    Menu {
      CatalogSongMenu(song: song, index: index, information: information)
    } label: {
      Image(systemName: AppSymbol.more).frame(width: AppSize.target, height: AppSize.target)
    }.accessibilityLabel("Actions for \(song.track.title)")
      .accessibilityIdentifier("song-actions-" + song.track.id).buttonStyle(MusicButtonStyle())
  }
}

struct CatalogSongMenu: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let song: CatalogSong
  var index = 0
  var information: (() -> Void)? = nil

  var body: some View {
    let track = song.track
    let origin = song.selection?.origin
    let perform = song.action.perform
    Section {
      if song.selection != nil {
        Button("Play", systemImage: "play.fill") { song.play(at: index) }
      }
      Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        song.enqueue(next: true)
      }
      Button("Add to queue", systemImage: "text.badge.plus") {
        song.enqueue(next: false)
      }
    }
    Section {
      if let origin {
        DownloadAction(store: song.store, song: track, origin: origin, isCurrent: song.action.isCurrent)
      }
      Button("Add to playlist", systemImage: "music.note.list") {
        perform { playlistPicker?.present([track], from: origin, store: song.store) }
      }
      if let information {
        Button("Track information", systemImage: AppSymbol.information) {
          perform(information)
        }
      }
    }
    Section {
      if let albumID = track.albumID {
        Button("Go to album", systemImage: "opticaldisc") {
          perform {
            song.open(
              MusicItem(
                id: albumID, title: track.album, artist: track.artist, album: track.album,
                duration: 0, number: 0, kind: "MusicAlbum", imageID: track.imageID,
                imageTag: track.imageTag, artistCredits: track.artistCredits))
          }
        }
      } else if let find = song.find {
        Button("Find album", systemImage: AppSymbol.search) {
          perform { find(track.album, .albums) }
        }
      }
      if let artists = track.artistCredits, !artists.isEmpty {
        SongArtistMenu(artists: artists) { artist in perform { song.open(artist) } }
      } else if let find = song.find {
        Button("Find artist", systemImage: "person") { perform { find(track.artist, .artists) } }
      }
    }
  }
}

struct CatalogSongCard: View {
  let song: CatalogSong

  var body: some View {
    let track = song.track
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Button {
        song.play()
      } label: {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          song.cover
          MusicIdentityLabel(title: track.title, subtitle: track.artist, context: .track(track.id))
        }.contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Play " + track.title)
        .accessibilityValue(track.artist + ", " + track.album).accessibilityIdentifier(
          "song-" + track.id)
        .contextMenu { CatalogSongMenu(song: song) }
      HStack {
        MusicDurationLabel(seconds: track.duration)
        Spacer(minLength: 0)
        CatalogSongActions(song: song)
      }
    }
  }
}
