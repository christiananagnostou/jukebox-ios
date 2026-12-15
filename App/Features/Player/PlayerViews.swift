import AVKit
import SwiftUI

struct PlaybackInset: ViewModifier {
  let player: MiniPlayer?
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View {
    content.safeAreaInset(edge: .bottom, spacing: 0) {
      ZStack {
        if let player {
          player
            .frame(maxWidth: 520)
            .padding(.horizontal, 14).padding(.bottom, 6)
            .transition(reduced ? .opacity : .offset(y: 30).combined(with: .opacity))
        }
      }.animation(player == nil || reduced ? nil : .smooth(duration: 0.23), value: player != nil)
    }
  }
}

struct MiniPlayer: View {
  let store: PlayerStore
  let hide: () -> Void
  private var hideTitle: String { store.playbackRequested ? "Pause and hide player" : "Hide player" }

  var body: some View {
    HStack(spacing: 4) {
      Button {
        store.showPlayer = true
      } label: {
        HStack(spacing: 12) {
          CoverArt(data: store.playbackArtwork, demo: store.isFixture, cornerRadius: 9)
            .frame(width: 38, height: 38)
          VStack(alignment: .leading, spacing: 3) {
            MusicOverflowText(text: store.current?.track.title ?? "", context: .reading).font(
              MusicType.notice.weight(.medium)
            )
            .accessibilityIdentifier("mini-title")
            MusicOverflowText(
              text:
                store.phase.preparationMessage ?? store.current?.track.artist ?? "",
              context: .reading
            ).font(MusicType.support).foregroundStyle(.secondary).lineLimit(1)
              .accessibilityIdentifier("mini-artist")
          }
          Spacer(minLength: 0)
        }.frame(minHeight: 44).contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open now playing")
        .accessibilityValue(store.current.map { "\($0.track.title), \($0.track.artist)" } ?? "")
      Button {
        store.toggle()
      } label: {
        MusicTransportSymbol(name: store.playbackRequested ? "pause.fill" : "play.fill").frame(
          width: 44, height: 44
        )
        .foregroundStyle(.primary)
      }.buttonStyle(MusicButtonStyle(radius: 22))
        .accessibilityLabel(store.playbackRequested ? "Pause" : "Play").accessibilityIdentifier(
          "mini-toggle")
      Button {
        store.next()
      } label: {
        MusicTransportSymbol(name: "forward.end.fill").frame(width: 44, height: 44)
      }.buttonStyle(MusicButtonStyle(radius: 22)).accessibilityLabel("Next track")
    }.musicTextMotion(allowed: !store.showPlayer && !store.showQueue)
      .padding(.leading, 11).padding(.trailing, 8).padding(.vertical, 5)
      .modifier(BrowseControlGlass())
      .accessibilityElement(children: .contain).accessibilityIdentifier("mini-player")
      .accessibilityAction(named: Text(hideTitle), hide)
      .contextMenu {
        Button(hideTitle, systemImage: "chevron.down", action: hide)
      }
      .modifier(PlayerSwipe(store: store, hide: hide))
  }
}

private struct PlayerSwipe: ViewModifier {
  let store: PlayerStore
  let hide: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.2))) private var drag: CGFloat = 0
  @State private var dismissing = false
  private let exitDistance: CGFloat = 68

  func body(content: Content) -> some View {
    let position = dismissing ? exitDistance : min(exitDistance, max(-16, drag))
    content
      .offset(y: reduced ? 0 : position)
      .opacity(1 - max(0, position) / exitDistance)
      .allowsHitTesting(!dismissing)
      .highPriorityGesture(
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
          .updating($drag) { value, distance, _ in
            let shift = value.translation
            if abs(shift.height) > abs(shift.width) { distance = shift.height }
          }
          .onEnded(release))
  }

  private func release(_ value: DragGesture.Value) {
    let shift = value.translation
    guard !dismissing, abs(shift.height) > abs(shift.width) else { return }
    let projected = shift.height + value.velocity.height * 0.08
    if shift.height < -12 && projected < -32 {
      store.showPlayer = true
      return
    }
    guard shift.height > 12 && projected > 38 else { return }
    let song = store.playerContentRevision
    if store.playbackRequested { store.pause() }
    withAnimation(reduced ? .easeOut(duration: 0.12) : .smooth(duration: 0.18)) {
      dismissing = true
    } completion: {
      guard store.playerContentRevision == song, !store.playbackRequested else {
        dismissing = false
        return
      }
      hide()
    }
  }
}

struct AudioOutputPicker: UIViewRepresentable {
  func makeUIView(context: Context) -> AVRoutePickerView {
    let view = AVRoutePickerView()
    view.prioritizesVideoDevices = false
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
    store.playerContentRevision == revision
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
  var body: some View {
    NavigationStack {
      GeometryReader { geometry in
        let horizontal = geometry.size.width > 540 && !typeSize.isAccessibilitySize
        let compact = horizontal && geometry.size.height < 430
        let contentInset: CGFloat = compact ? 12 : 24
        let artSize = horizontal ? min(200, max(96, geometry.size.height - 100)) :
          min(340, max(0, geometry.size.width - 2 * contentInset), max(190, geometry.size.height * 0.45))
        ScrollView {
          if let presentation, presentation.isCurrent(store) {
            let content = presentation.content
            let current = { presentation.isCurrent(store) }
            let open: (MusicItem) -> Void = { item in
              guard current() else { return }
              related?(item, presentation.origin)
            }
            VStack(alignment: .leading, spacing: MusicUI.section) {
              let arrangement =
                horizontal
                ? AnyLayout(HStackLayout(alignment: .center, spacing: 24))
                : AnyLayout(VStackLayout(spacing: 18))
              arrangement {
                VStack(spacing: 10) {
                  CatalogCover(store: store, item: content.album, origin: presentation.origin, cornerRadius: 14)
                    #if DEBUG
                      .measuredPlayerArtwork()
                    #endif
                    .frame(width: max(96, artSize), height: max(96, artSize))
                    .shadow(color: .black.opacity(0.13), radius: 14, y: 8)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("player-artwork")
                  if compact {
                    PlayerUtilities(store: store, presentation: presentation, showLyrics: $showLyrics)
                  }
                }.frame(maxWidth: .infinity)
                VStack(spacing: compact ? 6 : 12) {
                  HStack(alignment: .top, spacing: 8) {
                    PlayerIdentity(
                      track: content.album, related: related == nil ? nil : open, isCurrent: current
                    )
                    MusicFavoriteAction(
                      content: content, identifier: "player-favorite", isCurrent: current)
                  }
                  if let error = content.favoriteError {
                    Text(error).font(MusicType.notice).foregroundStyle(.secondary)
                  }
                  PlayerProgress(
                    store: store, occurrence: presentation.entry.id, isCurrent: current
                  )
                  .id(presentation.revision)
                  PlayerTransport(store: store, isCurrent: current)
                  PlayerPreparationStatus(store: store, isCurrent: current)
                  if !compact {
                    PlayerUtilities(store: store, presentation: presentation, showLyrics: $showLyrics)
                  }
                }.frame(maxWidth: .infinity)
              }
              .frame(minHeight: geometry.size.height, alignment: .top)
              PlayerArtistShelf(
                store: store, presentation: presentation, open: related == nil ? nil : open
              )
              .padding(.top, 12)
              PlayerQueuePreview(store: store, isCurrent: current)
            }.id(presentation.revision).padding(contentInset).frame(
              maxWidth: horizontal ? 900 : 540
            )
            .frame(maxWidth: .infinity)
          } else if let current = store.current {
            VStack(spacing: 18) {
              CoverArt(data: store.playbackArtwork, demo: store.isFixture, cornerRadius: 14)
                .frame(width: artSize, height: artSize)
              MusicIdentityLabel(title: current.track.title, subtitle: current.track.artist)
              MusicSkeleton().frame(height: 8)
            }.padding(contentInset)
          } else {
            MusicEmptyState(
              title: "Nothing queued", systemImage: "music.note",
              message: "Choose music to start listening."
            )
            .padding(24)
          }
        }.accessibilityIdentifier("player-scroll")
      }.toolbarBackground(.hidden, for: .navigationBar).navigationTitle("Now playing")
        .navigationBarTitleDisplayMode(.inline).toolbar {
          ToolbarItem(placement: .cancellationAction) {
            MusicSheetClose(
              title: "Close now playing", symbol: "chevron.down", identifier: "close-player")
          }.sharedBackgroundVisibility(.hidden)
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
        .task(id: store.playerContentRevision) {
          let revision = store.playerContentRevision
          guard !Task.isCancelled, let entry = store.current,
            let origin = store.playbackOrigin(library: entry.libraryID),
            let content = store.playerContent(occurrence: entry.id)
          else {
            presentation = nil
            return
          }
          let value = PlayerPresentation(
            entry: entry, origin: origin, revision: revision, content: content)
          guard value.isCurrent(store) else { return }
          presentation = value
          await content.load()
          guard !Task.isCancelled, value.isCurrent(store) else { return }
          await content.loadRelatedAlbums()
        }
    }
    .sheet(isPresented: $showLyrics) {
      PlayerLyricsSheet(store: store, presentation: presentation)
    }
    .presentationDetents([.large])
    .presentationContentInteraction(.resizes)
    .presentationDragIndicator(.visible)
    .presentationBackground {
      ZStack {
        MusicUI.canvas
        if let presentation, presentation.isCurrent(store) {
          MusicArtworkBackdrop(
            store: store, item: presentation.content.album, origin: presentation.origin)
        }
      }
    }
  }
}
private struct PlayerTransport: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  var body: some View {
    HStack(spacing: 0) {
      Button {
        guard isCurrent() else { return }
        store.toggleShuffle()
      } label: {
        MusicTransportSymbol(name: "shuffle", size: 18).frame(maxWidth: .infinity, minHeight: 44)
          .foregroundStyle(store.shuffleEnabled ? MusicUI.tint : .secondary)
      }.accessibilityLabel("Shuffle queue").accessibilityValue(store.shuffleEnabled ? "On" : "Off")
        .accessibilityIdentifier("player-shuffle")
      Button {
        guard isCurrent() else { return }
        store.previous()
      } label: {
        MusicTransportSymbol(name: "backward.end.fill").frame(maxWidth: .infinity, minHeight: 44)
      }.accessibilityLabel("Previous track").accessibilityIdentifier("player-previous")
      Button {
        guard isCurrent() else { return }
        store.toggle()
      } label: {
        MusicTransportSymbol(name: store.playbackRequested ? "pause.fill" : "play.fill", size: 24)
          .frame(width: 56, height: 56).foregroundStyle(MusicUI.onTint)
          .background(MusicUI.tint, in: .circle).frame(maxWidth: .infinity)
      }.accessibilityLabel(store.playbackRequested ? "Pause" : "Play")
        .accessibilityIdentifier("player-toggle")
      Button {
        guard isCurrent() else { return }
        store.next()
      } label: {
        MusicTransportSymbol(name: "forward.end.fill").frame(maxWidth: .infinity, minHeight: 44)
      }.accessibilityLabel("Next track").accessibilityIdentifier("player-next")
      Button {
        guard isCurrent() else { return }
        store.setRepeatMode(
          store.repeatMode == .off ? .all : store.repeatMode == .all ? .one : .off)
      } label: {
        MusicTransportSymbol(name: store.repeatMode == .one ? "repeat.1" : "repeat", size: 18)
          .frame(maxWidth: .infinity, minHeight: 44)
          .foregroundStyle(store.repeatMode == .off ? .secondary : MusicUI.tint)
      }.accessibilityLabel("Repeat").accessibilityValue(store.repeatMode.rawValue)
        .accessibilityIdentifier("player-repeat")
    }.foregroundStyle(.primary).buttonStyle(MusicButtonStyle(radius: 28))
  }
}
private struct PlayerPreparationStatus: View {
  let store: PlayerStore
  let isCurrent: () -> Bool
  var body: some View {
    if isCurrent(), store.phase == .failed {
      RetryNotice(message: "Playback stopped. Try this track again.") {
        guard isCurrent(), store.phase == .failed else { return }
        store.play()
      }.accessibilityIdentifier("player-playback-retry")
    } else {
      Text(store.phase.preparationMessage ?? PlayerPhase.preparing.accessibilityDescription)
        .font(MusicType.support).foregroundStyle(.secondary)
        .opacity(store.phase.preparationMessage == nil ? 0 : 1)
        .accessibilityHidden(store.phase.preparationMessage == nil)
        .accessibilityIdentifier("player-preparation-status")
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
    VStack(spacing: 5) {
      Image(systemName: symbol).font(.system(size: 19)).frame(height: 28)
      Text(title).font(MusicType.support).fixedSize(horizontal: false, vertical: true)
    }.frame(maxWidth: .infinity, minHeight: 60).contentShape(.rect)
  }
}
private struct PlayerUtilities: View {
  let store: PlayerStore
  let presentation: PlayerPresentation
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Binding var showLyrics: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  private var utilities: [PlayerUtility] {
    presentation.content.lyricsAvailable
      ? [.route, .quality, .lyrics, .queue] : [.route, .quality, .queue]
  }
  var body: some View {
    Group {
      if typeSize.isAccessibilitySize {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
          controls
        }
      } else {
        HStack(alignment: .top, spacing: 0) { controls }
      }
    }.buttonStyle(MusicButtonStyle()).foregroundStyle(.primary)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: utilities)
      .accessibilityElement(children: .contain).accessibilityIdentifier("player-utilities")
  }
  private var controls: some View {
    ForEach(utilities) { utility in
      Group {
        switch utility {
        case .route:
          VStack(spacing: 0) {
            AudioOutputPicker().frame(width: 44, height: 44)
            Text("Route").font(MusicType.support)
          }.frame(maxWidth: .infinity, minHeight: 60)
            .accessibilityElement(children: .contain).accessibilityIdentifier("player-route")
        case .quality:
          QualityMenu(store: store, compact: true, isCurrent: { presentation.isCurrent(store) })
        case .lyrics:
          Button {
            guard presentation.isCurrent(store) else { return }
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
struct QualityMenu: View {
  let store: PlayerStore
  var compact = false
  var isCurrent: () -> Bool = { true }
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
      if compact {
        PlayerUtilityLabel(title: "Quality", symbol: "waveform.path")
      } else {
        HStack(spacing: 6) {
          Label(store.streamQuality.title, systemImage: "waveform.path")
          Image(systemName: "chevron.up.chevron.down").font(.caption2)
        }.font(MusicType.control).frame(minHeight: 44).padding(.horizontal, 10)
      }
    }.buttonStyle(MusicButtonStyle(radius: 8))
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
      VStack(alignment: .leading, spacing: 12) {
        Text("More from " + artist.name).font(MusicType.section)
          .accessibilityIdentifier("player-artist-shelf-heading")
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 12) {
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
                    store: store, browser: nil, album: album, onArtwork: true,
                    acceptedOrigin: presentation.origin,
                    isCurrent: { presentation.isCurrent(store) }
                  )
                  .accessibilityIdentifier("player-album-play-" + album.id)
                }.frame(width: 120, height: 120)
                Text(album.title).font(MusicType.secondary.weight(.medium)).lineLimit(2)
                  .frame(maxWidth: .infinity, alignment: .leading)
                if let year = album.details?.releaseYear(for: "MusicAlbum") {
                  Text(String(year)).font(MusicType.support).foregroundStyle(.secondary)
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
    let upcoming = Array(store.queueContents.entries.dropFirst(store.queueIndex + 1).prefix(2))
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Up next").font(MusicType.section)
        Spacer(minLength: 8)
        NavigationLink("View queue", value: PlayerDestination.queue)
          .font(MusicType.control)
          .frame(minHeight: 44).accessibilityIdentifier("player-view-queue")
      }
      if store.repeatMode == .one {
        Text("Repeating this track").font(MusicType.notice).foregroundStyle(.secondary)
      } else if upcoming.isEmpty {
        Text(store.repeatMode == .all ? "The queue repeats at the end" : "End of queue")
          .font(MusicType.notice).foregroundStyle(.secondary)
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
        .font(MusicType.control).frame(minHeight: 44)
      }
    }.buttonStyle(MusicButtonStyle()).accessibilityIdentifier("player-queue-preview")
  }
}
private struct PlayerMore: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let store: PlayerStore
  let presentation: PlayerPresentation
  let related: ((MusicItem, PlaybackOrigin) -> Void)?
  @State private var showInformation = false
  var body: some View {
    let current = { presentation.isCurrent(store) }
    Menu {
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
    .sheet(isPresented: $showInformation) {
      MusicInformationSheet(title: "Track information", closeID: "close-player-information") {
        if current() {
          let content = presentation.content
          MusicHeroTitle(text: content.album.title)
          Text("Original file").font(MusicType.control).foregroundStyle(.secondary)
          if content.trackInformationLoading {
            MusicLoadingText(label: "Loading track details").frame(minHeight: 80)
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
              MusicType.notice)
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
  let track: MusicItem?
  let related: ((MusicItem) -> Void)?
  let isCurrent: () -> Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let track, let related {
        Button {
          guard isCurrent() else { return }
          related(track)
        } label: {
          title.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }.buttonStyle(MusicButtonStyle()).accessibilityLabel(
          (track.albumID == nil ? "Find album for " : "Open album for ") + track.title
        ).accessibilityIdentifier("player-open-album")
        if let credits = track.artistCredits, !credits.isEmpty {
          ForEach(credits) { credit in
            Button {
              guard isCurrent() else { return }
              related(credit.item)
            } label: {
              MusicOverflowText(text: credit.name, context: .reading).font(MusicType.primary)
                .foregroundStyle(MusicUI.tint).frame(
                  maxWidth: .infinity, minHeight: 44, alignment: .leading
                ).contentShape(.rect)
            }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open artist " + credit.name)
              .accessibilityIdentifier("player-artist-" + credit.id)
          }
        } else if !track.artist.isEmpty {
          Button {
            guard isCurrent() else { return }
            related(
              MusicItem(
                id: "", title: track.artist, artist: track.artist, album: "", duration: 0,
                number: 0, kind: "MusicArtist", imageID: nil, imageTag: nil))
          } label: {
            MusicOverflowText(text: track.artist, context: .reading).font(MusicType.primary)
              .foregroundStyle(MusicUI.tint).frame(
                maxWidth: .infinity, minHeight: 44, alignment: .leading
              ).contentShape(.rect)
          }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Find artist " + track.artist)
            .accessibilityIdentifier("player-find-artist")
        }
      } else {
        title
        MusicOverflowText(text: track?.artist ?? "", context: .reading).font(MusicType.primary)
          .foregroundStyle(.secondary)
      }
      if let album = track?.album, !album.isEmpty {
        Text(album).font(MusicType.support).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(
            "player-album-context")
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private var title: some View {
    MusicHeroTitle(text: track?.title ?? "Nothing queued").foregroundStyle(.primary)
      .accessibilityIdentifier("player-title")
  }
}
