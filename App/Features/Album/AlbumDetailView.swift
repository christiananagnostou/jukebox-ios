import SwiftUI

#if DEBUG
  #Preview("Album detail — paused on track two with another album queued") {
    @Previewable @State var store: PlayerStore?
    let album = CatalogFixtures.album(0)
    Group {
      if let store, let browser = store.browser {
        BrowserShell(store: store, browser: browser, previewAlbum: album).tint(AppColor.tint)
      } else {
        ProgressView()
      }
    }
    .task {
      guard store == nil, let server = try? ServerAddress("https://fixture.invalid") else { return }
      let storage = LibraryStorage()
      let player = PlayerStore(
        storage: storage, vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
      let listener = Connection(server: server, userID: "invented-listener", username: "Demo listener")
      let tracks = CatalogFixtures.tracks(album) + CatalogFixtures.tracks(CatalogFixtures.album(1))
      let entries = tracks.map { QueueEntry($0, libraryID: "fixture-music") }
      try? await storage.save(QueueState(entries: entries, index: 1, position: 7), account: listener.id)
      await player.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
      await player.browser?.loadLibraries()
      store = player
    }
  }
#endif

struct CatalogAlbumView: View {
  let store: PlayerStore
  let canvas: CGRect
  @State private var content: AlbumContent
  @State private var informationTrack: MusicItem?
  @State private var departing = false
  let isCurrent: () -> Bool
  let open: (MusicItem) -> Void
  let find: (String, MusicCategory) -> Void
  init(
    store: PlayerStore, content: AlbumContent, canvas: CGRect, isCurrent: @escaping () -> Bool,
    open: @escaping (MusicItem) -> Void, find: @escaping (String, MusicCategory) -> Void
  ) {
    self.store = store
    self.canvas = canvas
    self.isCurrent = isCurrent
    _content = State(initialValue: content)
    self.open = open
    self.find = find
  }
  var body: some View {
    let accepted = content
    let library = accepted.authorizedLibrary
    let authorized = { library != nil && accepted.authorizedLibrary == library }
    let tracks = accepted.tracks
    let current = { !departing && isCurrent() && authorized() && accepted.tracks == tracks }
    let selection = store.playbackSelection(tracks, library: library)
    let summary = Self.albumSummary(tracks, details: accepted.album.details, loading: accepted.loading)
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          header(library: library, selection: selection, subtitle: summary.subtitle, current: current)
            .albumColumn()
            .padding(.top, insets.top + AppSpacing.block)
            .background {
              MusicArtworkBackdrop(
                store: store, item: content.album, origin: store.playbackOrigin(library: library),
                startPoint: UnitPoint(x: 0.5, y: 0.25))
            }
          VStack(alignment: .leading, spacing: AppSpacing.group) {
            details(facts: summary.facts, current: current)
            trackList(tracks: tracks, selection: selection, current: current)
          }.albumColumn()
        }.padding(.bottom, insets.bottom + AppSpacing.block)
      }
      .browseScrollMargins(insets)
      .scrollEdgeEffectHidden(true, for: .top)
      .overlay(alignment: .top) {
        LinearGradient(colors: [AppColor.canvas, .clear], startPoint: .top, endPoint: .bottom)
          .frame(height: insets.top + AppSpacing.block)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
      .accessibilityIdentifier("album-scroll")
    }
    .modifier(AlbumInteraction(departing: $departing))
    .themeCanvas()
    .navigationTitle("").pageHeader()
    .task { await content.loadWithArtistPortrait() }
    .sheet(item: $informationTrack) { track in
      MusicInformationSheet(title: "Track information", closeID: "close-track-information") {
        if authorized() {
          MusicHeroTitle(text: track.title)
          Text("Original file").font(AppType.control).foregroundStyle(AppColor.supporting)
          if content.trackInformationLoading {
            LoadingText(label: "Loading track information").frame(minHeight: AppSize.loadingRow)
          } else if let value = content.trackInformation, value.hasContent {
            MusicMetadataContent(details: nil, kind: "Audio", facts: musicTechnicalFacts(value))
          } else if let error = content.trackInformationError {
            RetryNotice(message: error) {
              Task { await content.loadTrackInformation(id: track.id) }
            }
          } else {
            Text("Jellyfin hasn’t supplied technical details for this track.")
              .font(AppType.notice).foregroundStyle(AppColor.supporting)
          }
        }
      }.task(id: track.id) { await content.loadTrackInformation(id: track.id) }
    }
  }
  private func header(
    library: String?, selection: PlaybackSelection?, subtitle: String, current: @escaping () -> Bool
  ) -> some View {
    MusicDetailHeader(
      store: store, item: content.album,
      origin: store.playbackOrigin(library: library)
    ) {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        MusicHeroTitle(text: content.album.title).accessibilityIdentifier("album-heading")
        artistIdentity(current: current)
        DownloadCaption(
          store: store, selection: selection, kind: .album, itemID: content.album.id, subtitle: subtitle
        ).frame(minHeight: AppSize.captionLine).accessibilityHidden(content.loading)
        AlbumDetailActions(store: store, content: content, selection: selection, isCurrent: current)
      }
    }
  }
  @ViewBuilder private func details(facts: [MusicFact], current: @escaping () -> Bool) -> some View {
    if let error = content.favoriteError {
      Text(error).font(AppType.notice).foregroundStyle(AppColor.supporting)
        .accessibilityIdentifier("album-favorite-error")
    }
    if !content.loading {
      MusicDetailsDisclosure(
        title: "Album details", details: content.album.details,
        facts: facts, isCurrent: current)
    } else {
      Text("Album details").font(AppType.control).frame(minHeight: AppSize.target)
        .redacted(reason: .placeholder).accessibilityHidden(true)
    }
    if let error = content.error {
      RetryNotice(message: error) { Task { await content.loadWithArtistPortrait() } }
    }
  }
  private func trackList(
    tracks: [MusicItem], selection: PlaybackSelection?, current: @escaping () -> Bool
  ) -> some View {
    LazyVStack(spacing: 0) {
      if content.loading && tracks.isEmpty {
        ForEach(0..<4) { _ in AlbumTrackSkeleton() }
      } else {
        ForEach(tracks.enumerated(), id: \.element.id) { index, track in
          CatalogSongRow(
            song: CatalogSong(
              store: store, track: track, selection: selection, action: .init(isCurrent: current),
              open: open, find: find),
            albumIndex: index, information: { informationTrack = track })
        }
        if tracks.isEmpty && !content.loading && content.error == nil {
          MusicEmptyState(
            title: "No tracks", systemImage: "music.note",
            message: "This album has no available music tracks.")
        }
      }
    }.revealAfterLoading(
      waiting: content.loading && tracks.isEmpty, populated: !tracks.isEmpty)
  }
  private func artistIdentity(current: @escaping () -> Bool) -> some View {
    let credits = content.album.artistCredits ?? []
    return HStack(spacing: AppSpacing.compact) {
      if let credit = credits.first {
        Button {
          guard current() else { return }
          open(credit.item)
        } label: {
          HStack(spacing: AppSpacing.compact) {
            CatalogCover(
              store: store, item: content.artistPortrait ?? credit.item,
              origin: store.playbackOrigin(library: content.authorizedLibrary)
            ).frame(width: AppSize.badge, height: AppSize.badge)
            Text(credit.name).font(AppType.primary).foregroundStyle(AppColor.foreground)
              .multilineTextAlignment(.leading)
          }.frame(minHeight: AppSize.target).contentShape(.rect)
        }.buttonStyle(MusicButtonStyle()).accessibilityLabel(credit.name).accessibilityHint(
          "Opens artist")
        if credits.count > 1 {
          Menu {
            SongArtistMenu(artists: Array(credits.dropFirst())) { artist in
              if current() { open(artist) }
            }.actions
          } label: {
            Text("+\(credits.count - 1)").font(AppType.secondary).frame(
              minWidth: AppSize.target, minHeight: AppSize.target)
          }.buttonStyle(MusicButtonStyle()).accessibilityLabel("More album artists")
        }
      } else {
        Button {
          guard current() else { return }
          find(content.album.artist, .artists)
        } label: {
          Label(content.album.artist, systemImage: "person.crop.circle")
            .font(AppType.primary).frame(minHeight: AppSize.target)
        }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Find artist: " + content.album.artist)
      }
      Spacer(minLength: 0)
    }
  }
  private static func albumSummary(
    _ tracks: [MusicItem], details: MusicDetails?, loading: Bool
  ) -> (subtitle: String, facts: [MusicFact]) {
    guard !loading else { return (" ", []) }
    var seconds = 0.0
    var discs = Set<Int>()
    for track in tracks {
      seconds += max(0, track.duration.isFinite ? track.duration : 0)
      if let disc = track.details?.disc { discs.insert(disc) }
    }
    let count = tracks.count
    let length = seconds > 0 ? musicClockText(seconds) : nil
    var facts = [MusicFact(title: "Tracks", value: String(count))]
    if let length { facts.append(MusicFact(title: "Length", value: length)) }
    if !discs.isEmpty { facts.append(MusicFact(title: "Discs", value: String(discs.count))) }
    let subtitle = [
      details?.releaseYear(for: "MusicAlbum").map(String.init),
      "\(count) \(count == 1 ? "track" : "tracks")", length,
    ]
    .compactMap { $0 }.joined(separator: " · ")
    return (subtitle, facts)
  }
}

extension View {
  fileprivate func albumColumn() -> some View {
    pagePadding().frame(maxWidth: AppSize.wideContent, alignment: .leading).frame(maxWidth: .infinity)
  }
}

private struct AlbumInteraction: ViewModifier {
  @Binding var departing: Bool

  func body(content: Content) -> some View {
    content.allowsHitTesting(!departing)
      .background { AlbumDeparture(departing: $departing).frame(width: 0, height: 0) }
  }
}

private struct AlbumDeparture: UIViewControllerRepresentable {
  @Binding var departing: Bool

  func makeUIViewController(context: Context) -> Observer { Observer() }
  func updateUIViewController(_ observer: Observer, context: Context) { observer.departing = $departing }

  final class Observer: UIViewController {
    var departing: Binding<Bool>?

    override func viewWillAppear(_ animated: Bool) {
      super.viewWillAppear(animated)
      departing?.wrappedValue = false
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      guard let transition = navigationController?.transitionCoordinator,
        transition.presentationStyle == .none else { return }
      departing?.wrappedValue = true
      transition.notifyWhenInteractionChanges { [weak self] context in
        if context.isCancelled { self?.departing?.wrappedValue = false }
      }
    }
  }
}

private struct AlbumDetailActions: View {
  @Environment(\.playlistPicker) private var playlistPicker
  let store: PlayerStore
  let content: AlbumContent
  let selection: PlaybackSelection?
  let isCurrent: () -> Bool
  var body: some View {
    let album = content.album
    let command = AlbumCommand(album, store: store, origin: selection?.origin)
    let preparing = store.isPreparingAlbum(album.id, origin: selection?.origin)
    HStack(spacing: AppSpacing.detail) {
      MusicFavoriteAction(content: content, identifier: "album-favorite", isCurrent: isCurrent)
      Button {
        guard isCurrent(), let selection else { return }
        store.shuffleSelection(selection)
      } label: {
        Image(systemName: "shuffle").frame(width: AppSize.target, height: AppSize.target)
      }.disabled(selection == nil || content.loading).accessibilityLabel("Shuffle album")
        .accessibilityIdentifier("album-shuffle")
      Menu {
        if let selection {
          DownloadAction(
            store: store, selection: selection, kind: .album, itemID: content.album.id,
            title: content.album.title, isCurrent: isCurrent)
        }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
          guard isCurrent(), let selection else { return }
          store.enqueueSelection(selection, next: true)
        }
        Button("Add to playlist", systemImage: "music.note.list") {
          guard isCurrent(), let selection else { return }
          playlistPicker?.present(selection.items, from: selection.origin, store: store)
        }
        Button("Add to queue", systemImage: "text.badge.plus") {
          guard isCurrent(), let selection else { return }
          store.enqueueSelection(selection, next: false)
        }
      } label: {
        Image(systemName: AppSymbol.more).frame(width: AppSize.target, height: AppSize.target)
      }.disabled(selection == nil || content.loading).accessibilityLabel("Album actions")
        .accessibilityIdentifier("album-actions")
      Spacer(minLength: AppSpacing.detail)
      Button {
        guard isCurrent(), !content.loading, let selection, content.album.id == album.id else { return }
        command.perform(album, store: store, origin: selection.origin, selection: selection)
      } label: {
        PlaybackActionLabel(playing: command.playing, preparing: preparing)
          .background(AppColor.tint, in: .capsule).foregroundStyle(AppColor.onTint)
      }.disabled(selection == nil || content.loading || preparing || store.outputBusy)
      .accessibilityLabel(command.playing ? "Pause album" : "Play album")
      .accessibilityValue(command != .play && !command.playing ? "Resume" : "")
      .accessibilityIdentifier("album-play")
    }.buttonStyle(MusicButtonStyle())
  }
}
