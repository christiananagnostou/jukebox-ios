import SwiftUI

@MainActor struct CatalogSong {
  let store: PlayerStore
  let track: MusicItem
  let selection: PlaybackSelection?
  let action: CatalogAction
  let open: (MusicItem) -> Void
  let find: (String, MusicCategory) -> Void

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
  var albumIndex: Int? = nil
  var subtitle: String? = nil
  var information: (() -> Void)? = nil
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let track = song.track
    let albumRow = albumIndex != nil
    HStack(spacing: 12) {
      Button {
        song.play(at: albumIndex ?? 0)
      } label: {
        HStack(spacing: 12) {
          if albumRow {
            Text(track.number > 0 ? String(track.number) : "—")
              .font(MusicType.support.monospacedDigit()).foregroundStyle(.secondary)
              .frame(width: 24).accessibilityIdentifier("album-track-number-" + track.id)
          } else {
            song.cover.frame(width: 40, height: 40)
          }
          VStack(alignment: .leading, spacing: 3) {
            MusicIdentityLabel(
              title: track.title,
              subtitle: subtitle ?? (albumRow ? track.artist : track.artist + " · " + track.album),
              context: .track(track.id))
            if albumRow && typeSize.isAccessibilitySize {
              MusicDurationLabel(seconds: track.duration)
                .accessibilityIdentifier("album-track-duration-" + track.id)
            }
          }.layoutPriority(1)
          Spacer(minLength: 4)
          if albumRow && !typeSize.isAccessibilitySize {
            MusicDurationLabel(seconds: track.duration).fixedSize().accessibilityIdentifier(
              "album-track-duration-" + track.id)
          }
        }.frame(minHeight: MusicCategory.songs.listRowHeight).contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Play \(track.title)")
        .accessibilityValue(
          [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: ", ")
        )
        .accessibilityIdentifier("song-" + track.id)
      CatalogSongActions(song: song, information: information)
    }
  }
}

struct CatalogSongActions: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let song: CatalogSong
  var information: (() -> Void)? = nil

  var body: some View {
    let track = song.track
    let origin = song.selection?.origin
    let perform = song.action.perform
    Menu {
      if let origin {
        DownloadAction(store: song.store, song: track, origin: origin, isCurrent: song.action.isCurrent)
      }
      Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        song.enqueue(next: true)
      }
      Button("Add to queue", systemImage: "text.badge.plus") {
        song.enqueue(next: false)
      }
      Button("Add to playlist", systemImage: "music.note.list") {
        perform { playlistPicker?.present([track], from: origin, store: song.store) }
      }
      if let information {
        Button("Track information", systemImage: "info.circle") {
          perform(information)
        }
      }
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
      } else {
        Button("Find album", systemImage: "magnifyingglass") {
          perform { song.find(track.album, .albums) }
        }
      }
      ForEach(track.artistCredits ?? []) { credit in
        Button("Artist: \(credit.name)") { perform { song.open(credit.item) } }
      }
      if track.artistCredits?.isEmpty != false {
        Button("Find artist") { perform { song.find(track.artist, .artists) } }
      }
    } label: {
      Image(systemName: "ellipsis").frame(width: 44, height: 44)
    }.accessibilityLabel("Actions for \(track.title)")
      .accessibilityIdentifier("song-actions-" + track.id).buttonStyle(MusicButtonStyle())
  }
}

struct CatalogSongCard: View {
  let song: CatalogSong

  var body: some View {
    let track = song.track
    VStack(alignment: .leading, spacing: 6) {
      Button {
        song.play()
      } label: {
        VStack(alignment: .leading, spacing: 8) {
          song.cover
          MusicIdentityLabel(title: track.title, subtitle: track.artist, context: .track(track.id))
        }.contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Play " + track.title)
        .accessibilityValue(track.artist + ", " + track.album).accessibilityIdentifier(
          "song-" + track.id)
      HStack {
        MusicDurationLabel(seconds: track.duration)
        Spacer(minLength: 0)
        CatalogSongActions(song: song)
      }
    }
  }
}
