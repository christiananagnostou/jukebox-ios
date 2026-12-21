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
private enum PlayerDestination: Hashable {
  case queue
}

struct PlayerScreen: View {
  let store: PlayerStore
  var related: ((MusicItem, PlaybackOrigin) -> Void)? = nil
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var presentation: PlayerPresentation?
  @State private var showLyrics = false
  @State private var devices = false
  var body: some View {
    NavigationStack {
      GeometryReader { geometry in
        let horizontal = geometry.size.width > 540 && !typeSize.isAccessibilitySize
        let compact = horizontal && geometry.size.height < 430
        let contentInset: CGFloat = compact ? 12 : 24
        let artSize = horizontal
          ? min(320, max(96, geometry.size.height - (compact ? 96 : 48)), geometry.size.width * 0.4)
          : min(358, geometry.size.width - 2 * contentInset,
            max(164, geometry.size.height * (store.macSelected && geometry.size.height < 650 ? 0.38 : 0.46)))
        ScrollView {
          if let entry = store.outputEntry {
            let revision = store.outputRevision
            let origin = store.playbackOrigin(library: entry.libraryID)
            let details = presentation?.isCurrent(store) == true ? presentation : nil
            let track = details?.content.album ?? entry.track
            let artwork = track.imageID == entry.track.imageID && track.imageTag == entry.track.imageTag
              ? entry.track : track
            let current = {
              store.outputRevision == revision && store.playbackOrigin(library: entry.libraryID) == origin
            }
            let open: (MusicItem) -> Void = { item in
              guard current(), let origin else { return }
              related?(item, origin)
            }
            VStack(alignment: .leading, spacing: AppSpacing.section) {
              let arrangement =
                horizontal
                ? AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.section))
                : AnyLayout(VStackLayout(spacing: AppSpacing.block))
              arrangement {
                VStack(spacing: 10) {
                  CatalogCover(store: store, item: artwork, origin: origin, cornerRadius: 16)
                    #if DEBUG
                      .measuredPlayerArtwork()
                    #endif
                    .frame(width: max(96, artSize), height: max(96, artSize))
                    .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("player-artwork")
                  if compact {
                    PlayerUtilities(store: store, presentation: details, showLyrics: $showLyrics)
                  }
                }.frame(maxWidth: .infinity)
                VStack(spacing: compact ? 6 : 14) {
                  HStack(alignment: .top, spacing: AppSpacing.compact) {
                    PlayerIdentity(
                      track: track, related: related == nil || origin == nil ? nil : open
                    )
                    if let details, !store.isOffline {
                      MusicFavoriteAction(
                        content: details.content, identifier: "player-favorite", isCurrent: current)
                        .background(.primary.opacity(0.06), in: .circle)
                        .padding(.top, AppSpacing.compact)
                    } else {
                      Color.clear.frame(width: AppSize.target, height: AppSize.target)
                    }
                  }
                  if let error = details?.content.favoriteError {
                    Text(error).font(AppType.notice).foregroundStyle(.secondary)
                  }
                  PlayerProgress(store: store, occurrence: entry.id, isCurrent: current).id(revision)
                  PlayerTransport(store: store, isCurrent: current)
                  if store.macSelected {
                    if store.desktop?.access == nil {
                      Text("Mac unavailable. Check Playback devices.").font(AppType.notice)
                    }
                  } else {
                    PlayerFailureNotice(store: store, isCurrent: current)
                  }
                  if !compact {
                    PlayerUtilities(store: store, presentation: details, showLyrics: $showLyrics)
                  }
                }.frame(maxWidth: .infinity)
              }
              .frame(minHeight: max(0, geometry.size.height - 2 * contentInset))
              .padding(.bottom, geometry.safeAreaInsets.bottom + contentInset)
              LazyVStack(alignment: .leading, spacing: AppSpacing.section) {
                if let details {
                  PlayerArtistShelf(store: store, presentation: details, open: related == nil ? nil : open)
                }
                PlayerQueuePreview(store: store, isCurrent: current)
              }.id(revision)
            }.padding(contentInset).frame(
              maxWidth: horizontal ? 900 : 540
            )
            .frame(maxWidth: .infinity)
          } else {
            MusicEmptyState(
              title: "Nothing queued", systemImage: "music.note",
              message: "Choose music to start listening."
            )
            .padding(AppSpacing.section)
          }
        }.accessibilityIdentifier("player-scroll")
      }.toolbarBackground(.hidden, for: .navigationBar).navigationTitle(store.macSelected ? "On " + store.outputName : "Now playing")
        .navigationBarTitleDisplayMode(.inline).toolbar {
          ToolbarItem(placement: .cancellationAction) {
            MusicSheetClose(
              title: "Close now playing", symbol: "chevron.down", identifier: "close-player")
          }.sharedBackgroundVisibility(.hidden)
          if store.desktop != nil {
            ToolbarItem(placement: .topBarTrailing) {
              Button("Playback devices", systemImage: "laptopcomputer.and.iphone") {
                devices = true
              }
              .accessibilityIdentifier("player-devices")
            }.sharedBackgroundVisibility(.hidden)
          }
          ToolbarItem(placement: .topBarTrailing) {
            if let presentation, presentation.isCurrent(store) {
              PlayerMore(store: store, presentation: presentation, related: related)
                .id(presentation.revision)
            }
          }.sharedBackgroundVisibility(.hidden)
        }.symbolEffectsRemoved(reduceMotion)
        .navigationDestination(for: PlayerDestination.self) { destination in
          switch destination {
          case .queue: QueueScreen(store: store)
          }
        }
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
    .onChange(of: store.macSelected) { if store.macSelected { showLyrics = false } }
    .sheet(isPresented: $showLyrics) {
      PlayerLyricsSheet(store: store, presentation: presentation)
    }
    .presentationDetents([.large])
    .presentationContentInteraction(.resizes)
    .presentationDragIndicator(.visible)
    .presentationBackground {
      ZStack {
        AppColor.canvas
        if let presentation, presentation.isCurrent(store) {
          MusicArtworkBackdrop(
            store: store, item: presentation.content.album, origin: presentation.origin)
        } else if let entry = store.outputEntry {
          MusicArtworkBackdrop(
            store: store, item: entry.track, origin: store.playbackOrigin(library: entry.libraryID))
        }
      }
    }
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
private enum PlayerUtility: String, Identifiable {
  case route, quality, lyrics, queue
  var id: Self { self }
}
private struct PlayerUtilityLabel: View {
  let title: String
  let symbol: String
  var body: some View {
    VStack(spacing: 0) {
      Image(systemName: symbol).font(.system(size: 19)).frame(height: AppSize.target)
      Text(title).font(AppType.secondary.weight(.medium)).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity).contentShape(.rect)
  }
}
private struct PlayerUtilities: View {
  let store: PlayerStore
  let presentation: PlayerPresentation?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var showLyrics: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  private var hasLyrics: Bool {
    if store.isOffline { return false }
    guard let content = presentation?.content, !content.loading else {
      return store.current?.track.hasLyrics == true
    }
    return content.lyricsAvailable
  }
  private var utilities: [PlayerUtility] {
    if store.macSelected { return [.queue] }
    return hasLyrics
      ? [.route, .quality, .lyrics, .queue] : [.route, .quality, .queue]
  }
  var body: some View {
    Group {
      if typeSize.isAccessibilitySize && !store.macSelected {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: AppSpacing.block) {
          controls
        }
      } else {
        HStack(alignment: .top, spacing: 0) { controls }
      }
    }.buttonStyle(.plain).foregroundStyle(AppColor.supporting)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: utilities)
      .accessibilityElement(children: .contain).accessibilityIdentifier("player-utilities")
  }
  private var controls: some View {
    ForEach(utilities) { utility in
      Group {
        switch utility {
        case .route:
          VStack(spacing: 0) {
            AudioOutputPicker().frame(width: AppSize.target, height: AppSize.target)
            Text("Route").font(AppType.secondary.weight(.medium))
          }.frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain).accessibilityIdentifier("player-route")
        case .quality:
          if let entry = store.current, let library = entry.libraryID,
            store.downloads?.contains(entry.track, library: library) == true {
            PlayerUtilityLabel(title: "Saved", symbol: "checkmark.circle.fill")
              .accessibilityLabel("Downloaded original").accessibilityIdentifier("player-downloaded")
          } else {
            QualityMenu(store: store, isCurrent: { presentation?.isCurrent(store) == true })
          }
        case .lyrics:
          Button {
            guard presentation?.isCurrent(store) == true else { return }
            showLyrics = true
          } label: {
            PlayerUtilityLabel(title: "Lyrics", symbol: "quote.bubble")
          }
          .accessibilityIdentifier("player-lyrics")
        case .queue:
          NavigationLink(value: PlayerDestination.queue) {
            PlayerUtilityLabel(title: "Queue", symbol: "list.bullet")
          }
          .accessibilityIdentifier("player-queue")
        }
      }.frame(maxWidth: .infinity).transition(.opacity)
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
      PlayerUtilityLabel(title: "Quality", symbol: "waveform.path")
    }.buttonStyle(.plain)
      .accessibilityLabel("Streaming quality: \(store.streamQuality.title)")
      .accessibilityIdentifier("player-quality")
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
private struct PlayerQueuePreview: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      HStack {
        Text("Up next").font(AppType.section)
        Spacer(minLength: 8)
        NavigationLink("View queue", value: PlayerDestination.queue)
          .font(AppType.control)
          .frame(minHeight: AppSize.target).accessibilityIdentifier("player-view-queue")
      }
      if store.macSelected, let desktop = store.desktop {
        if let queue = desktop.remote.queue, !queue.upNext.isEmpty || queue.hasMore {
          DesktopQueue(desktop: desktop, store: store, queue: queue, presentation: .preview)
            .id(queue.id)
        } else {
          Text("End of queue").font(AppType.notice).foregroundStyle(.secondary)
        }
      } else {
        phoneQueue
      }
    }.buttonStyle(MusicButtonStyle()).accessibilityIdentifier("player-queue-preview")
  }

  @ViewBuilder private var phoneQueue: some View {
    let upcoming = store.queueContents.entries.dropFirst(store.queueIndex + 1).prefix(2)
    if store.repeatMode == .one {
      Text("Repeating this track").font(AppType.notice).foregroundStyle(.secondary)
    } else if upcoming.isEmpty {
      Text(store.repeatMode == .all ? "The queue repeats at the end" : "End of queue")
        .font(AppType.notice).foregroundStyle(.secondary)
    } else {
      ForEach(upcoming) { entry in
        QueueSong(store: store, entry: entry)
          .disabled(!isCurrent())
          .accessibilityIdentifier("player-up-next-" + entry.id.uuidString)
      }
    }
    if store.nextRequiresRetry {
      Button("Retry next track") {
        guard isCurrent() else { return }
        store.retryNext()
      }
      .font(AppType.control).frame(minHeight: AppSize.target)
    }
  }
}
private struct PlayerMore: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let store: PlayerStore
  let presentation: PlayerPresentation
  let related: ((MusicItem, PlaybackOrigin) -> Void)?
  @State private var showInformation = false
  @State private var saveAudio = false
  var body: some View {
    let current = { presentation.isCurrent(store) }
    Menu {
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
      Menu {
        ForEach([15, 30, 60], id: \.self) { minutes in
          Button("\(minutes) minutes") {
            guard current() else { return }
            store.setSleepTimer(minutes: minutes)
          }
        }
        Button("Off") {
          guard current() else { return }
          store.setSleepTimer(minutes: nil)
        }
      } label: {
        Label(
          store.sleepTimerDeadline.map {
            "Sleep timer · " + musicClockText(max(0, $0.timeIntervalSinceNow))
          } ?? "Sleep timer", systemImage: "moon.zzz")
      }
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
    } label: {
      MusicUtilityLabel(title: "More player actions", symbol: "ellipsis", secondary: true)
    }
    .buttonStyle(MusicButtonStyle()).accessibilityIdentifier("player-more")
    .modifier(SaveSongSheet(store: store, entry: presentation.entry, preparing: $saveAudio))
    .sheet(isPresented: $showInformation) {
      MusicInformationSheet(title: "Track information", closeID: "close-player-information") {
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
}
private struct PlayerIdentity: View {
  let track: MusicItem
  let related: ((MusicItem) -> Void)?
  @Environment(\.dynamicTypeSize) private var typeSize

  private var credits: [MusicCredit] {
    if let artists = track.artistCredits, !artists.isEmpty { return artists }
    return track.artist.isEmpty ? [] : [MusicCredit(id: "", name: track.artist)]
  }

  var body: some View {
    let artists = credits
    let stacked = typeSize.isAccessibilitySize || artists.count > 2
    let arrangement = stacked
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    VStack(alignment: .leading, spacing: 0) {
      if let related {
        Button { related(track) } label: { title }
          .accessibilityLabel((track.albumID == nil ? "Find album for " : "Open album for ") + track.title)
          .accessibilityIdentifier("player-open-album")
      } else {
        title
      }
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
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var title: some View {
    Text(track.title).textSwap(track.title).font(.title2.weight(.bold))
      .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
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
