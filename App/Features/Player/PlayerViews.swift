import AVKit
import SwiftUI

private struct AudioOutputPicker: UIViewRepresentable {
  #if DEBUG && targetEnvironment(simulator)
    private final class RouteObserver: NSObject, AVRoutePickerViewDelegate {
      func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        let event = CFNotificationName("dev.jukebox.ios.fixture.presenting-routes" as CFString)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), event, nil, nil, true)
      }
    }
    private static let observer = RouteObserver()
  #endif

  func makeUIView(context: Context) -> AVRoutePickerView {
    let view = AVRoutePickerView()
    #if DEBUG && targetEnvironment(simulator)
      if ProcessInfo.processInfo.arguments.contains("--transfer-fixture") {
        view.delegate = Self.observer
      }
    #endif
    view.prioritizesVideoDevices = false
    view.tintColor = .clear
    view.activeTintColor = .clear
    view.accessibilityLabel = "Choose audio output"
    return view
  }

  func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: AVRoutePickerView, context: Context) -> CGSize? {
    guard let width = proposal.width, let height = proposal.height else { return nil }
    return CGSize(width: width, height: height)
  }
}

#if DEBUG
  extension EnvironmentValues {
    @Entry var fixtureListingGate: FixtureCatalog.ListingGate?
  }

  #Preview("Track information — waiting for song metadata") {
    @Previewable @State var content = AlbumContent(
      album: MusicItem.fixtureTracks[0], library: "fixture-music",
      service: FixtureCatalog.preview(), isCurrent: { true })
    PlayerTrackInformation(content: content, isCurrent: { true })
  }
  #Preview("Track information — failed song metadata") {
    @Previewable @State var content = AlbumContent(
      album: MusicItem.fixtureTracks[0], library: "fixture-music",
      service: OfflineCatalog([]), isCurrent: { true })
    PlayerTrackInformation(content: content, isCurrent: { true })
      .task { await content.load() }
  }
#endif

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
  @State var panel = PlayerPanel.cover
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
            appearance: appearance, recommendations: recommendations, related: related, panel: $panel)
        } else {
          MusicEmptyState(
            title: "Nothing queued", systemImage: "music.note",
            message: "Choose music to start listening."
          ).padding(AppSpacing.section)
        }
      }
      .navigationTitle("Now playing").navigationBarTitleDisplayMode(.inline)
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
              .font(AppType.control)
              .frame(minHeight: AppSize.target).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Playback devices")
            .accessibilityValue(store.macSelected ? store.outputName : "This iPhone")
            .accessibilityIdentifier("player-devices")
          } else {
            PlayerRoute()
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
      presentation = PlayerPresentation(
        entry: entry, origin: origin, revision: store.outputRevision, content: content)
      if store.isOffline { return }
      await content.load()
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
  var fullWidth = false
  @State private var destination = airPlayName()

  private static func airPlayName() -> String? {
    AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.portName
  }

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      if fullWidth {
        Text(destination ?? "AirPlay").font(AppType.control).lineLimit(1)
        Spacer()
        Image(systemName: "airplayaudio")
      } else {
        Image(systemName: "airplayaudio")
        Text(destination ?? "This iPhone").font(AppType.control).lineLimit(1)
      }
    }
    .padding(.horizontal, fullWidth ? AppSpacing.block : AppSpacing.compact)
    .frame(minHeight: fullWidth ? AppSize.sheetTarget : AppSize.target)
    .background(fullWidth ? AppColor.panel : .clear, in: .rect(cornerRadius: AppRadius.panel))
    .accessibilityHidden(true)
    .overlay {
      AudioOutputPicker()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("player-route")
        .accessibilityValue(destination ?? "This iPhone")
    }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
      destination = Self.airPlayName()
    }
  }
}

private struct JacketSlot: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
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
  @Environment(\.layoutDirection) private var direction
  @Binding var panel: PlayerPanel
  @FocusState private var searchFocus: Bool
  @State private var position = ScrollPosition()
  @State private var atTop = true

  private var track: MusicItem { presentation?.content.album ?? entry.track }

  private var canReadLyrics: Bool {
    guard !store.macSelected, !store.isOffline else { return false }
    guard let content = presentation?.content, !content.loading else {
      return entry.track.hasLyrics ?? (panel == .lyrics)
    }
    return content.offersLyrics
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

  private func nextAlbum(_ boundary: AlbumBoundary?) -> NextAlbumCard? {
    guard let boundary, !store.isOffline, let browser = store.browser else { return nil }
    let scope = browser.scope
    return NextAlbumCard(
      store: store, boundary: boundary, recommendations: recommendations,
      isCurrent: {
        current() && store.browser === browser && browser.metadataIsCurrent(scope: scope, library: boundary.origin.library)
      },
      open: { item, _ in related?(item, boundary.origin) })
  }

  var body: some View {
    let boundary = store.albumBoundary(origin: origin, recommendations: recommendations)
    let album = nextAlbum(boundary)
    ScrollView {
      VStack(spacing: 0) {
        controls(album, boundary: boundary).containerRelativeFrame(.vertical)
        if let presentation, !store.isOffline, !searchFocus {
          let suggestion = album != nil && boundary?.queued == nil
          if suggestion || !presentation.content.relatedAlbums.isEmpty {
            VStack(spacing: AppSpacing.section) {
              if suggestion { album }
              PlayerArtistShelf(store: store, presentation: presentation, related: related)
                .padding(.horizontal, AppSpacing.section)
            }
            .frame(maxWidth: 960)
            .padding(.top, AppSize.target)
            .padding(.bottom, AppSpacing.section)
          }
        }
      }
    }
    .background { PlayerPull(enabled: panel == .cover && atTop) { store.showPlayer = false } }
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.hidden)
    .scrollPosition($position)
    .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top <= 1 }
      action: { _, top in atTop = top }
    .accessibilityIdentifier("player-scroll")
    .onChange(of: panel) { position.scrollTo(edge: .top) }
    .onChange(of: searchFocus) {
      if searchFocus { position.scrollTo(edge: .top) }
    }
    .onChange(of: canReadLyrics) {
      if !canReadLyrics && panel == .lyrics { panel = .cover }
    }
    .task(id: lyricRequest) {
      guard let request = lyricRequest, request == store.outputRevision else { return }
      await presentation?.content.loadLyrics()
    }
    .task(id: presentation?.content.loading == false ? presentation?.revision : nil) {
      guard let presentation, !presentation.content.loading, !store.isOffline, presentation.isCurrent(store) else { return }
      await presentation.content.loadRelatedAlbums()
    }
  }

  private func controls(_ album: NextAlbumCard?, boundary: AlbumBoundary?) -> some View {
    GeometryReader { bounds in
      let wide = bounds.size.width > 540 && (bounds.size.height < 430 || !typeSize.isAccessibilitySize)
      let compact = wide && bounds.size.height < 430
      let layout = wide
        ? AnyLayout(HStackLayout(spacing: AppSpacing.section))
        : AnyLayout(VStackLayout(spacing: AppSpacing.detail))
      layout {
        VStack(spacing: AppSpacing.compact) {
          if panel == .cover { artworkSlot }
          if !wide { identity(compact: panel != .cover).padding(.horizontal, AppSpacing.section) }
          switch panel {
          case .cover: EmptyView()
          case .lyrics:
            PlayerLyricsPanel(store: store, presentation: presentation)
          case .queue:
            PlayerQueuePanel(store: store, nextAlbum: album, searchFocus: $searchFocus)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-stage")
        VStack(spacing: compact ? 0 : AppSpacing.compact) {
          if wide { identity(compact: compact || panel != .cover) }
          PlayerProgress(store: store, occurrence: entry.id, boundary: boundary, isCurrent: current)
          PlayerTransport(store: store, isCurrent: current)
          if store.macSelected {
            if store.desktop?.access == nil {
              Text("Mac unavailable. Check Playback devices.").font(AppType.notice)
            }
          } else {
            PlayerFailureNotice(store: store, isCurrent: current)
          }
          PlayerPanelPicker(selection: $panel, appearance: appearance, hasLyrics: canReadLyrics)
            .padding(.top, compact ? AppSpacing.compact : AppSpacing.block)
        }
        .padding(.horizontal, wide ? AppSpacing.group : AppSpacing.section)
        .padding(.bottom, compact ? 0 : AppSpacing.compact)
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
        .frame(height: searchFocus && !wide ? 0 : nil)
        .clipped()
        .accessibilityHidden(searchFocus && !wide)
        .allowsHitTesting(!searchFocus || wide)
      }
      .frame(maxWidth: wide ? 960 : 540)
      .frame(maxWidth: .infinity)
      .overlayPreferenceValue(JacketSlot.self) { slot in
        if let slot {
          let frame = bounds[slot]
          PlayerJacket(
            store: store, track: track, origin: origin, slot: frame,
            style: panel != .cover ? .thumbnail : appearance == .immersive ? .immersive : .sleeve)
            .allowsHitTesting(false)
          if panel == .cover, appearance == .immersive, let lyrics = presentation?.content.lyrics,
            lyrics.synchronized {
            LiveLyric(store: store, lyrics: lyrics) { panel = .lyrics }
              .padding(.horizontal, AppSpacing.section)
              .padding(.bottom, AppSpacing.compact)
              .frame(width: frame.width, height: frame.height, alignment: .bottom)
              .position(x: frame.midX, y: frame.midY)
          }
        }
      }
    }
  }

  private var artworkSlot: some View {
    Color.clear
      .anchorPreference(key: JacketSlot.self, value: .bounds) { $0 }
      .contentShape(.rect)
      .onTapGesture {
        openRelated?(track)
      }
      .gesture(CoverSwipe { distance in
        guard current(), !store.outputBusy else { return }
        store.advanceOutput(forward: direction == .leftToRight ? distance < 0 : distance > 0)
      })
      .accessibilityHidden(true)
  }

  private func identity(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: AppSpacing.group) {
        if panel != .cover {
          Button { panel = .cover } label: {
            Color.clear.frame(width: 56, height: 56)
              .anchorPreference(key: JacketSlot.self, value: .bounds) { $0 }
              .contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Show now playing")
          .accessibilityIdentifier("player-thumbnail")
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
  let presentation: PlayerPresentation
  var body: some View {
    Menu {
      Picker(
        "Streaming quality",
        selection: Binding(
          get: { store.streamQuality },
          set: {
            guard presentation.isCurrent(store) else { return }
            store.quality($0)
          })
      ) {
        let content = presentation.content
        let original = content.trackInformation?.bitRate ?? content.album.details?.sourceBitRate
        ForEach(StreamQuality.allCases) { quality in
          Text(quality.menuTitle(originalBitRate: original)).tag(quality)
        }
      }
    } label: {
      Label("Quality · " + store.streamQuality.title, systemImage: "waveform.path")
    }.accessibilityIdentifier("player-quality")
  }
}

struct PlayerArtistShelf: View {
  let store: PlayerStore
  let presentation: PlayerPresentation
  let related: ((MusicItem, PlaybackOrigin) -> Void)?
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
                    related?(album, presentation.origin)
                  } label: {
                    CatalogCover(store: store, item: album, origin: presentation.origin)
                  }
                  .buttonStyle(MusicButtonStyle()).disabled(related == nil)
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
                  Text(String(year)).font(AppType.secondary).foregroundStyle(.secondary)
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
          QualityMenu(store: store, presentation: presentation)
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
      Button("Export to Files", systemImage: "square.and.arrow.up") {
        if current() { saveAudio = true }
      }.accessibilityIdentifier("player-save-file")
    }
    PlayerSleepMenu(store: store, presentation: presentation, recommendations: recommendations)
    if let related {
      Button("Go to album", systemImage: "opticaldisc") {
        guard current() else { return }
        related(presentation.content.album, presentation.origin)
      }
      SongArtistMenu(artists: presentation.content.album.artistCredits ?? []) { artist in
        if current() { related(artist, presentation.origin) }
      }
    }
  }

  private func information(_ presentation: PlayerPresentation) -> some View {
    PlayerTrackInformation(content: presentation.content, isCurrent: { presentation.isCurrent(store) })
      .id(ObjectIdentifier(presentation.content))
  }
}

private struct PlayerTrackInformation: View {
  let content: AlbumContent
  let isCurrent: () -> Bool
  #if DEBUG
    @Environment(\.fixtureListingGate) private var gate
  #endif

  var body: some View {
    let ready = !content.loading && content.error == nil ? content.tracks.first?.id : nil
    MusicInformationSheet(title: "Track information", closeID: "close-player-information") {
      if isCurrent() {
        MusicHeroTitle(text: content.album.title)
        Text("Original file").font(AppType.control).foregroundStyle(.secondary)
        if let error = content.error {
          RetryNotice(message: error) {
            Task { if isCurrent() { await content.load() } }
          }
        } else if let ready, let error = content.trackInformationError {
          RetryNotice(message: error) {
            Task { if isCurrent() { await content.loadTrackInformation(id: ready) } }
          }
        } else if ready != nil, let info = content.trackInformation {
          if info.hasContent {
            MusicMetadataContent(details: nil, kind: "Audio", facts: musicTechnicalFacts(info))
          } else {
            Text("Jellyfin hasn’t supplied technical details for this track.").font(AppType.notice)
          }
        } else {
          LoadingText(label: "Loading track details").frame(minHeight: 80)
            .accessibilityIdentifier("player-information-loading")
        }
        MusicMetadataContent(details: content.album.details, kind: "Audio", isCurrent: isCurrent)
      }
    }
    #if DEBUG
      .simultaneousGesture(TapGesture(count: 2).onEnded { gate?.release() }, isEnabled: gate != nil)
    #endif
    .task(id: ready) {
      guard let ready, !Task.isCancelled, isCurrent() else { return }
      await content.loadTrackInformation(id: ready)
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
        Button { related(track) } label: { albumLink }
          .accessibilityLabel((track.albumID == nil ? "Find album for " : "Open album for ") + track.title)
          .accessibilityIdentifier("player-open-album")
      } else {
        albumLink
      }
      if !compact { artistLinks }
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var artistLinks: some View {
    let artists = credits
    HStack(spacing: AppSpacing.compact) {
      if artists.count > 1, let related {
        ViewThatFits(in: .horizontal) {
          if artists.count == 2 { artistButtons(artists).fixedSize() }
          Menu {
            SongArtistMenu(artists: artists, visit: related).actions
          } label: {
            HStack(spacing: AppSpacing.detail) {
              artistName(artists[0].name)
              Text("+\(artists.count - 1)").font(AppType.secondary)
              Image(systemName: "chevron.down").font(.caption)
            }
          }
          .accessibilityLabel("Artists, " + artists.map(\.name).joined(separator: ", "))
          .accessibilityIdentifier("player-artists")
        }
      } else {
        artistButtons(artists)
      }
      if !typeSize.isAccessibilitySize, artists.count == 1, !track.album.isEmpty {
        Text("·").foregroundStyle(.secondary).accessibilityHidden(true)
        album
      }
    }
    if typeSize.isAccessibilitySize || artists.count != 1 { album }
  }

  private func artistButtons(_ artists: [MusicCredit]) -> some View {
    HStack(spacing: AppSpacing.compact) {
      ForEach(artists) { credit in
        if credit.id != artists.first?.id {
          Text("&").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        if let related {
          Button { related(credit.item) } label: { artistName(credit.name) }
            .accessibilityLabel((credit.id.isEmpty ? "Find artist " : "Open artist ") + credit.name)
            .accessibilityIdentifier(credit.id.isEmpty ? "player-find-artist" : "player-artist-" + credit.id)
        } else {
          artistName(credit.name)
        }
      }
    }
  }

  private var albumLink: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(track.title).textSwap(track.title).font(compact ? AppType.section : .title.weight(.bold))
        .lineLimit(compact ? 1 : 2)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("player-title")
      if compact {
        if !track.artist.isEmpty {
          Text(track.artist).font(AppType.notice).lineLimit(1).foregroundStyle(AppColor.supporting)
        }
        if !track.album.isEmpty {
          Text(track.album).font(AppType.secondary).lineLimit(1).foregroundStyle(.secondary)
            .accessibilityIdentifier("player-album-context")
        }
      }
    }
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: compact ? .leading : .bottomLeading)
    .contentShape(.rect)
  }

  private func artistName(_ name: String) -> some View {
    Text(name).textSwap(name).font(AppType.control)
      .lineLimit(1)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .leading)
      .contentShape(.rect)
  }

  @ViewBuilder private var album: some View {
    if !track.album.isEmpty {
      Text(track.album).textSwap(track.album).font(AppType.primary).foregroundStyle(AppColor.supporting)
        .lineLimit(1)
        .accessibilityIdentifier("player-album-context")
    }
  }
}
