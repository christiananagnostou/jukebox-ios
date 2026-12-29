import SwiftUI

#if DEBUG
  #Preview("Songs — hold an artist highlight or tap More") {
    QueuePreview(.artist).preferredColorScheme(.dark)
  }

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
    guard let origin = selection?.origin else { return }
    action.perform { store.enqueue(track, next: next, origin: origin) }
  }
}

struct CatalogSongRow: View {
  let song: CatalogSong
  var queueIndex = 0
  var albumIndex: Int? = nil
  var subtitle: String? = nil
  var information: (() -> Void)? = nil
  @Environment(\.playlistPicker) private var playlistPicker

  var body: some View {
    let track = song.track
    let actions = CatalogSongActions(
      song: song, playlistPicker: playlistPicker, index: albumIndex ?? queueIndex, information: information)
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
      }
      .musicMenu { actions.commands }
      .accessibilityLabel("Play \(track.title)")
      .accessibilityValue([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: ", "))
      .accessibilityIdentifier("song-" + track.id)
      actions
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

  private var artistsOnly: [MusicCommand] {
    artists.map { credit in
      MusicCommand(credit.name, systemImage: "person") { visit(credit.item) }
    }
  }

  var commands: [MusicCommand] {
    artists.count > 1 ? [MusicCommand("Artists", systemImage: "person.2", children: artistsOnly)] : artistsOnly
  }

  var actions: some View { MusicCommands(items: artistsOnly) }

  var body: some View { MusicCommands(items: commands) }
}

struct CatalogSongActions: View {
  let song: CatalogSong
  let playlistPicker: PlaylistPicker?
  var index = 0
  var information: (() -> Void)? = nil

  var body: some View {
    Menu {
      MusicCommands(items: commands)
    } label: {
      Image(systemName: AppSymbol.more).frame(width: AppSize.target, height: AppSize.target)
    }.accessibilityLabel("Actions for \(song.track.title)")
      .accessibilityIdentifier("song-actions-" + song.track.id).musicMenuStyle()
  }

  var commands: [MusicCommand] {
    let track = song.track
    let perform = song.action.perform
    var groups: [MusicCommand] = []
    var options: [MusicCommand] = []
    if let origin = song.selection?.origin {
      groups.append(MusicCommand(section: [
        MusicCommand("Play", systemImage: "play.fill") { song.play(at: index) },
        MusicCommand("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
          song.enqueue(next: true)
        },
        MusicCommand("Add to queue", systemImage: "text.badge.plus") { song.enqueue(next: false) },
      ]))
      options = DownloadAction(
        store: song.store, song: track, origin: origin, isCurrent: song.action.isCurrent
      ).commands
      if let playlistPicker {
        options.append(MusicCommand("Add to playlist", systemImage: "music.note.list") {
          perform { playlistPicker.present([track], from: origin, store: song.store) }
        })
      }
    }
    if let information {
      options.append(MusicCommand("Track information", systemImage: AppSymbol.information) {
        perform(information)
      })
    }
    if !options.isEmpty { groups.append(MusicCommand(section: options)) }
    let links = destinations
    if !links.isEmpty { groups.append(MusicCommand(section: links)) }
    return groups
  }

  private var destinations: [MusicCommand] {
    let track = song.track
    let perform = song.action.perform
    var links: [MusicCommand] = []
    if let albumID = track.albumID {
      links.append(MusicCommand("Go to album", systemImage: "opticaldisc") {
        perform {
          song.open(
            MusicItem(
              id: albumID, title: track.album, artist: track.artist, album: track.album,
              duration: 0, number: 0, kind: "MusicAlbum", imageID: track.imageID,
              imageTag: track.imageTag, artistCredits: track.artistCredits))
        }
      })
    } else if let find = song.find {
      links.append(MusicCommand("Find album", systemImage: AppSymbol.search) {
        perform { find(track.album, .albums) }
      })
    }
    if let artists = track.artistCredits, !artists.isEmpty {
      let menu = SongArtistMenu(artists: artists) { artist in perform { song.open(artist) } }
      links += menu.commands
    } else if let find = song.find {
      links.append(MusicCommand("Find artist", systemImage: "person") {
        perform { find(track.artist, .artists) }
      })
    }
    return links
  }
}

struct CatalogSongCard: View {
  let song: CatalogSong
  @Environment(\.playlistPicker) private var playlistPicker

  var body: some View {
    let track = song.track
    let actions = CatalogSongActions(song: song, playlistPicker: playlistPicker)
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Button {
        song.play()
      } label: {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          song.cover
          MusicIdentityLabel(title: track.title, subtitle: track.artist, context: .track(track.id))
        }.contentShape(.rect)
      }
      .musicMenu { actions.commands }
      .accessibilityLabel("Play " + track.title)
      .accessibilityValue(track.artist + ", " + track.album)
      .accessibilityIdentifier("song-" + track.id)
      HStack {
        MusicDurationLabel(seconds: track.duration)
        Spacer(minLength: 0)
        actions
      }
    }
  }
}
