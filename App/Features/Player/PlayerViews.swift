import AVKit
import SwiftUI

struct AudioOutputPicker: UIViewRepresentable {
  func makeUIView(context: Context) -> AVRoutePickerView {
    let view = AVRoutePickerView()
    view.prioritizesVideoDevices = false
    view.tintColor = UIColor(AppColor.supporting)
    view.activeTintColor = UIColor(AppColor.tint)
    view.accessibilityLabel = "Choose audio output"
    return view
  }
  func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
struct PlayerPresentation {
  let entry: QueueEntry
  let origin: PlaybackOrigin
  let revision: UUID
  let content: AlbumContent
  @MainActor func isCurrent(_ store: PlayerStore) -> Bool {
    !store.macSelected && store.outputRevision == revision
      && store.playbackOrigin(library: origin.library) == origin
  }
}

struct PlayerScreen: View {
  let store: PlayerStore
  var discovery: DiscoveryFeed?
  var related: ((MusicItem, PlaybackOrigin) -> Void)?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @AppStorage(PlayerAppearance.storageKey) private var appearance: PlayerAppearance = .sleeve
  @State private var presentation: PlayerPresentation?
  @State private var devices = false

  private var details: PlayerPresentation? {
    presentation?.isCurrent(store) == true ? presentation : nil
  }

  private var recommendations: AlbumRecommendations {
    if case .ready(let music)? = discovery?.content { return music.recommendations }
    return .empty
  }

  var body: some View {
    NavigationStack {
      Group {
        if let entry = store.outputEntry {
          PlayerStage(
            store: store, entry: entry, revision: store.outputRevision,
            origin: store.playbackOrigin(library: entry.libraryID), presentation: details,
            appearance: appearance, recommendations: recommendations, related: related)
        } else {
          MusicEmptyState(
            title: "Nothing queued", systemImage: "music.note",
            message: "Choose music to start listening."
          ).padding(AppSpacing.section)
        }
      }
      .navigationTitle("Now playing").navigationBarTitleDisplayMode(.inline)
      .navigationDestination(for: PlayerQueuePanel.Destination.self) { destination in
        QueueScreen(store: store, search: destination == .search)
      }
      .toolbarBackground(.hidden, for: .navigationBar)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          MusicSheetClose(
            title: "Close now playing", symbol: "chevron.down", identifier: "close-player")
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .principal) {
          if store.desktop != nil {
            Button {
              devices = true
            } label: {
              HStack(spacing: AppSpacing.compact) {
                Image(systemName: store.macSelected ? "laptopcomputer" : "iphone")
                Text(store.macSelected ? store.outputName : "This iPhone").lineLimit(1)
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(.secondary)
              }
              .font(.subheadline.weight(.semibold))
              .frame(minHeight: AppSize.target).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Playback devices")
            .accessibilityValue(store.macSelected ? store.outputName : "This iPhone")
            .accessibilityIdentifier("player-devices")
          } else {
            HStack(spacing: 0) {
              PlayerRoute()
              Text("This iPhone").font(.subheadline.weight(.semibold)).lineLimit(1)
            }
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          if let entry = store.outputEntry {
            PlayerMore(store: store, entry: entry, presentation: details, recommendations: recommendations, related: related,
              appearance: $appearance)
              .id(store.outputRevision)
          }
        }.sharedBackgroundVisibility(.hidden)
      }.symbolEffectsRemoved(reduceMotion)
    }
    .sheet(isPresented: $devices) {
      if let desktop = store.desktop {
        DesktopConnectionView(desktop: desktop, store: store)
          .environment(\.dynamicTypeSize, typeSize)
      }
    }
    .task(id: store.outputRevision) {
      guard !store.macSelected, !Task.isCancelled, let entry = store.current,
        let origin = store.playbackOrigin(library: entry.libraryID),
        let content = store.playerContent(occurrence: entry.id)
      else {
        presentation = nil
        return
      }
      let value = PlayerPresentation(
        entry: entry, origin: origin, revision: store.outputRevision, content: content)
      presentation = value
      if store.isOffline { return }
      await content.load()
      guard !Task.isCancelled, value.isCurrent(store) else { return }
      await content.loadRelatedAlbums()
    }
    .presentationDetents([.large])
    .presentationContentInteraction(.resizes)
    .presentationDragIndicator(.visible)
    .presentationBackground {
      ZStack {
        AppColor.canvas
        if let entry = store.outputEntry {
          let item = details?.content.album ?? entry.track
          ArtworkToneGradient(tone: store.coverTone(item, origin: store.playbackOrigin(library: entry.libraryID)))
        }
      }
    }
  }
}

struct PlayerRoute: View {
  var body: some View {
    AudioOutputPicker().frame(width: AppSize.target, height: AppSize.target)
      .accessibilityIdentifier("player-route")
  }
}

private struct PlayerStage: View {
  let store: PlayerStore
  let entry: QueueEntry
  let revision: UUID
  let origin: PlaybackOrigin?
  let presentation: PlayerPresentation?
  let appearance: PlayerAppearance
  let recommendations: AlbumRecommendations
  let related: ((MusicItem, PlaybackOrigin) -> Void)?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var panel = PlayerPanel.cover

  private var track: MusicItem { presentation?.content.album ?? entry.track }

  private var canReadLyrics: Bool {
    guard !store.macSelected, !store.isOffline else { return false }
    guard let content = presentation?.content, !content.loading else { return entry.track.hasLyrics == true }
    return content.lyricsAvailable || content.lyricsError != nil
  }
  private var lyricRequest: UUID? {
    guard let content = presentation?.content, content.lyricsAvailable,
      (appearance == .immersive || panel == .lyrics || content.lyricsLoading) else { return nil }
    return revision
  }

  private func current() -> Bool {
    store.outputRevision == revision && store.playbackOrigin(library: entry.libraryID) == origin
  }

  private var openRelated: ((MusicItem) -> Void)? {
    guard let related, let origin else { return nil }
    return { item in
      guard current() else { return }
      related(item, origin)
    }
  }

  var body: some View {
    GeometryReader { bounds in
      let wide = bounds.size.width > 540 && !typeSize.isAccessibilitySize
      let compact = wide && bounds.size.height < 430
      let layout = wide
        ? AnyLayout(HStackLayout(spacing: AppSpacing.section))
        : AnyLayout(VStackLayout(spacing: AppSpacing.detail))
      layout {
        Group {
          switch panel {
          case .cover:
            coverPage(wide: wide)
              .ignoresSafeArea(.container, edges: appearance == .immersive && !wide ? .top : [])
          case .lyrics, .queue:
            VStack(spacing: AppSpacing.compact) {
              if !wide { identity(compact: true).padding(.horizontal, AppSpacing.section) }
              if panel == .lyrics {
                PlayerLyricsPanel(store: store, presentation: presentation)
              } else {
                PlayerQueuePanel(store: store, recommendations: recommendations, related: related)
              }
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduced ? nil : AppMotion.feedback, value: panel)
        VStack(spacing: compact ? 0 : AppSpacing.compact) {
          if wide { identity(compact: compact) }
          PlayerProgress(store: store, occurrence: entry.id, recommendations: recommendations, isCurrent: current)
          PlayerTransport(store: store, isCurrent: current)
          if store.macSelected {
            if store.desktop?.access == nil {
              Text("Mac unavailable. Check Playback devices.").font(AppType.notice)
            }
          } else {
            PlayerFailureNotice(store: store, isCurrent: current)
          }
          PlayerPanelPicker(selection: $panel, appearance: appearance, hasLyrics: canReadLyrics)
            .padding(.top, compact ? 0 : AppSpacing.compact)
        }
        .padding(.horizontal, wide ? AppSpacing.group : AppSpacing.section)
        .padding(.bottom, compact ? 0 : AppSpacing.compact)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: wide ? 960 : 540)
      .frame(maxWidth: .infinity)
    }
    .onChange(of: store.macSelected) {
      if panel == .lyrics && store.macSelected { panel = .cover }
    }
    .task(id: lyricRequest) {
      guard let request = lyricRequest, request == store.outputRevision else { return }
      await presentation?.content.loadLyrics()
    }
  }

  private func coverPage(wide: Bool) -> some View {
    GeometryReader { viewport in
      ScrollView(.vertical) {
        VStack(spacing: AppSpacing.section) {
          VStack(spacing: AppSpacing.compact) {
            PlayerJacket(
              store: store, track: track, origin: origin, appearance: appearance,
              lyrics: presentation?.content.lyrics, openAlbum: openRelated, openLyrics: { panel = .lyrics },
              advance: { forward in
                guard current(), !store.outputBusy else { return }
                store.advanceOutput(forward: forward)
              })
              .frame(minHeight: 120)
            if !wide { identity(compact: false).padding(.horizontal, AppSpacing.section) }
          }
          .frame(minHeight: viewport.size.height, idealHeight: viewport.size.height)
          if let presentation {
            PlayerArtistShelf(store: store, presentation: presentation, open: openRelated)
              .padding(.horizontal, AppSpacing.section)
          }
        }
      }
      .scrollIndicators(.hidden)
      .accessibilityIdentifier("player-scroll")
    }
  }

  private func identity(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: AppSpacing.group) {
        if compact {
          CatalogCover(store: store, item: track, origin: origin)
            .frame(width: AppSize.sheetTarget, height: AppSize.sheetTarget)
        }
        PlayerIdentity(
          track: track, related: openRelated, compact: compact)
        if let presentation, !store.isOffline {
          MusicFavoriteAction(
            content: presentation.content, identifier: "player-favorite", isCurrent: current)
        } else if !store.macSelected, !store.isOffline {
          Color.clear.frame(width: AppSize.target, height: AppSize.target)
        }
      }
      if let error = presentation?.content.favoriteError {
        Text(error).font(AppType.notice).foregroundStyle(.secondary)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }
}

private struct PlayerTransport: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  @State private var modeChanged = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    HStack(spacing: 0) {
      if !store.macSelected {
        Button {
          guard isCurrent() else { return }
          let previous = store.shuffleEnabled
          store.toggleShuffle()
          if previous != store.shuffleEnabled { modeChanged.toggle() }
        } label: {
          modeIcon("shuffle", enabled: store.shuffleEnabled)
        }.accessibilityLabel("Shuffle queue").accessibilityValue(store.shuffleEnabled ? "On" : "Off")
          .accessibilityIdentifier("player-shuffle")
      }
      Button {
        guard isCurrent() else { return }
        store.advanceOutput(forward: false)
      } label: {
        MusicTransportSymbol(name: "backward.end.fill", size: 24)
          .frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
      }.accessibilityLabel("Previous track").accessibilityIdentifier("player-previous")
      Button {
        guard isCurrent() else { return }
        store.toggleOutput()
      } label: {
        MusicTransportSymbol(name: store.outputRequested ? "pause.fill" : "play.fill", size: 25)
          .offset(x: store.outputRequested ? 0 : 1)
          .frame(width: 64, height: 64).foregroundStyle(AppColor.onTint)
          .background(AppColor.tint, in: .circle).contentShape(.circle)
      }.accessibilityLabel(store.outputRequested ? "Pause" : "Play")
        .accessibilityIdentifier("player-toggle")
      Button {
        guard isCurrent() else { return }
        store.advanceOutput(forward: true)
      } label: {
        MusicTransportSymbol(name: "forward.end.fill", size: 24)
          .frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
      }.accessibilityLabel("Next track").accessibilityIdentifier("player-next")
      if !store.macSelected {
        Button {
          guard isCurrent() else { return }
          let previous = store.repeatMode
          store.setRepeatMode(previous == .off ? .all : previous == .all ? .one : .off)
          if previous != store.repeatMode { modeChanged.toggle() }
        } label: {
          modeIcon(store.repeatMode == .one ? "repeat.1" : "repeat", enabled: store.repeatMode != .off)
        }.accessibilityLabel("Repeat").accessibilityValue(store.repeatMode.rawValue)
          .accessibilityIdentifier("player-repeat")
      }
    }.foregroundStyle(.primary).buttonStyle(.plain).disabled(store.outputBusy)
      .selectionHaptic(trigger: modeChanged)
  }

  private func modeIcon(_ symbol: String, enabled: Bool) -> some View {
    MusicTransportSymbol(name: symbol, size: 19)
      .frame(maxWidth: .infinity, minHeight: AppSize.target)
      .foregroundStyle(enabled ? AppColor.tint : AppColor.supporting)
      .overlay(alignment: .bottom) {
        Circle().fill(AppColor.tint).frame(width: 4, height: 4)
          .scaleEffect(enabled || reduced ? 1 : 0.5)
          .opacity(enabled ? 1 : 0)
      }
      .animation(reduced ? nil : AppMotion.feedback, value: enabled)
      .contentShape(.rect)
  }
}
private struct PlayerFailureNotice: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  var body: some View {
    if isCurrent(), store.phase == .failed {
      RetryNotice(message: "Playback stopped. Try this track again.") {
        guard isCurrent(), store.phase == .failed else { return }
        store.play()
      }.accessibilityIdentifier("player-playback-retry")
    }
  }
}

private struct QualityMenu: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  var body: some View {
    Menu {
      Picker(
        "Streaming quality",
        selection: Binding(
          get: { store.streamQuality },
          set: {
            guard isCurrent() else { return }
            store.quality($0)
          })
      ) { ForEach(StreamQuality.allCases) { Text($0.title).tag($0) } }
    } label: {
      Label("Streaming quality: " + store.streamQuality.title, systemImage: "waveform.path")
    }.accessibilityIdentifier("player-quality")
  }
}

private struct PlayerArtistShelf: View {
  let store: PlayerStore
  let presentation: PlayerPresentation
  let open: ((MusicItem) -> Void)?
  var body: some View {
    let content = presentation.content
    if let artist = content.relatedArtist, !content.relatedAlbums.isEmpty {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        Text("More from " + artist.name).font(AppType.section)
          .accessibilityIdentifier("player-artist-shelf-heading")
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: AppSpacing.group) {
            ForEach(content.relatedAlbums) { album in
              VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                  Button {
                    guard presentation.isCurrent(store) else { return }
                    open?(album)
                  } label: {
                    CatalogCover(store: store, item: album, origin: presentation.origin)
                  }
                  .buttonStyle(MusicButtonStyle()).disabled(open == nil)
                  .accessibilityLabel("Open " + album.title)
                  .accessibilityIdentifier("player-album-open-" + album.id)
                  AlbumPlaybackControl(
                    store: store, album: album, origin: presentation.origin,
                    action: .init(isCurrent: { presentation.isCurrent(store) }), onArtwork: true
                  )
                  .accessibilityIdentifier("player-album-play-" + album.id)
                }.frame(width: 120, height: 120)
                Text(album.title).font(AppType.secondary.weight(.medium)).lineLimit(2)
                  .frame(maxWidth: .infinity, alignment: .leading)
                if let year = album.details?.releaseYear(for: "MusicAlbum") {
                  Text(String(year)).font(AppType.support).foregroundStyle(.secondary)
                }
              }.frame(width: 120).accessibilityElement(children: .contain)
            }
          }
        }.scrollIndicators(.hidden).accessibilityIdentifier("player-artist-albums")
      }
    }
  }
}

private struct PlayerSleepMenu: View {
  let store: PlayerStore
  let presentation: PlayerPresentation
  let recommendations: AlbumRecommendations

  private var title: String {
    switch store.sleepTimerEnd {
    case .song: return "Sleep timer · End of song"
    case .album: return "Sleep timer · End of album"
    case nil:
      guard let deadline = store.sleepTimerDeadline else { return "Sleep timer" }
      return "Sleep timer · " + musicClockText(max(0, deadline.timeIntervalSinceNow))
    }
  }

  private var current: Bool { presentation.isCurrent(store) && !store.outputBusy }

  var body: some View {
    Menu(title, systemImage: "moon.zzz") {
      Button("End of this song") {
        guard current else { return }
        store.setSleepTimer(endOfSong: presentation.entry.id)
      }
      if let album = store.albumBoundary(origin: presentation.origin, recommendations: recommendations) {
        Button("End of this album") {
          guard current else { return }
          store.setSleepTimer(endOfAlbum: album, occurrence: presentation.entry.id)
        }
      }
      ForEach([15, 30, 60], id: \.self) { minutes in
        Button("\(minutes) minutes") {
          guard current else { return }
          store.setSleepTimer(minutes: minutes)
        }
      }
      Button("Off") {
        guard current else { return }
        store.setSleepTimer(minutes: nil)
      }
    }
    .disabled(!current)
  }
}

private struct PlayerMore: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let store: PlayerStore
  let entry: QueueEntry
  let presentation: PlayerPresentation?
  let recommendations: AlbumRecommendations
  let related: ((MusicItem, PlaybackOrigin) -> Void)?
  @Binding var appearance: PlayerAppearance
  @State private var showInformation = false
  @State private var saveAudio = false

  var body: some View {
    Menu {
      PlayerAppearancePicker(selection: $appearance)
      if let presentation {
        if let library = entry.libraryID, store.downloads?.contains(entry.track, library: library) == true {
          Label("Downloaded original", systemImage: "checkmark.circle.fill")
            .accessibilityIdentifier("player-downloaded")
        } else if !store.isOffline {
          QualityMenu(store: store, isCurrent: { presentation.isCurrent(store) })
        }
        trackActions(presentation)
      }
    } label: {
      MusicUtilityLabel(title: "More player actions", symbol: "ellipsis")
    }
    .buttonStyle(MusicButtonStyle()).accessibilityIdentifier("player-more")
    .modifier(SaveSongSheet(store: store, entry: entry, preparing: $saveAudio))
    .sheet(isPresented: $showInformation) {
      if let presentation { information(presentation) }
    }
  }

  @ViewBuilder private func trackActions(_ presentation: PlayerPresentation) -> some View {
    let current = { presentation.isCurrent(store) }
    if !store.isOffline {
      DownloadAction(
        store: store, song: presentation.entry.track, origin: presentation.origin, isCurrent: current)
      Button("Track information", systemImage: "info.circle") {
        guard current() else { return }
        showInformation = true
      }
      Button("Add to playlist", systemImage: "music.note.list") {
        if current() {
          playlistPicker?.present(
            [presentation.entry.track], from: presentation.origin, store: store)
        }
      }
    }
    if store.canDownloadOriginal {
      Button("Save audio to Files", systemImage: "arrow.down.to.line") {
        if current() { saveAudio = true }
      }.accessibilityIdentifier("player-save-file")
    }
    PlayerSleepMenu(store: store, presentation: presentation, recommendations: recommendations)
    if let related {
      Button("Go to album", systemImage: "opticaldisc") {
        guard current() else { return }
        related(presentation.content.album, presentation.origin)
      }
      ForEach(presentation.content.album.artistCredits ?? []) { credit in
        Button("Artist: " + credit.name) {
          guard current() else { return }
          related(credit.item, presentation.origin)
        }
      }
    }
  }

  private func information(_ presentation: PlayerPresentation) -> some View {
    let current = { presentation.isCurrent(store) }
    return MusicInformationSheet(title: "Track information", closeID: "close-player-information") {
      if current() {
        let content = presentation.content
        MusicHeroTitle(text: content.album.title)
        Text("Original file").font(AppType.control).foregroundStyle(.secondary)
        if content.trackInformationLoading {
          LoadingText(label: "Loading track details").frame(minHeight: 80)
        } else if let info = content.trackInformation, info.hasContent {
          MusicMetadataContent(details: nil, kind: "Audio", facts: musicTechnicalFacts(info))
        } else if let error = content.trackInformationError {
          RetryNotice(message: error) {
            Task {
              guard !Task.isCancelled, current() else { return }
              await content.loadTrackInformation(id: presentation.entry.track.id)
            }
          }
        } else {
          Text("Jellyfin hasn’t supplied technical details for this track.").font(
            AppType.notice)
        }
        MusicMetadataContent(details: content.album.details, kind: "Audio", isCurrent: current)
      }
    }.task {
      guard !Task.isCancelled, current() else { return }
      await presentation.content.loadTrackInformation(id: presentation.entry.track.id)
    }
  }
}

private struct PlayerIdentity: View {
  let track: MusicItem
  let related: ((MusicItem) -> Void)?
  let compact: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  private var credits: [MusicCredit] {
    if let artists = track.artistCredits, !artists.isEmpty { return artists }
    return track.artist.isEmpty ? [] : [MusicCredit(id: "", name: track.artist)]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let related {
        Button { related(track) } label: { title }
          .accessibilityLabel((track.albumID == nil ? "Find album for " : "Open album for ") + track.title)
          .accessibilityIdentifier("player-open-album")
      } else {
        title
      }
      if compact {
        Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: "  ·  "))
          .font(AppType.secondary).lineLimit(1).foregroundStyle(AppColor.supporting)
      } else {
        artistLinks
      }
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var artistLinks: some View {
    let artists = credits
    let stacked = typeSize.isAccessibilitySize || artists.count > 2
    let arrangement = stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    arrangement {
      ForEach(artists) { credit in
        if let related {
          Button { related(credit.item) } label: {
            artistName(credit.name)
          }
          .accessibilityLabel((credit.id.isEmpty ? "Find artist " : "Open artist ") + credit.name)
          .accessibilityIdentifier(credit.id.isEmpty ? "player-find-artist" : "player-artist-" + credit.id)
        } else {
          artistName(credit.name)
        }
      }
      if !stacked, artists.count == 1, !track.album.isEmpty {
        Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
        album
      }
    }
    if stacked || artists.count != 1 { album }
  }

  private var title: some View {
    Text(track.title).textSwap(track.title).font(compact ? .headline : .title.weight(.bold))
      .lineLimit(compact ? 1 : (typeSize.isAccessibilitySize ? nil : 2))
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .bottomLeading)
      .contentShape(.rect).accessibilityAddTraits(.isHeader)
      .accessibilityIdentifier("player-title")
  }

  private func artistName(_ name: String) -> some View {
    Text(name).textSwap(name).font(AppType.control)
      .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .leading)
      .contentShape(.rect)
  }

  @ViewBuilder private var album: some View {
    if !track.album.isEmpty {
      Text(track.album).textSwap(track.album).font(AppType.primary).foregroundStyle(AppColor.supporting)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        .accessibilityIdentifier("player-album-context")
    }
  }
}
