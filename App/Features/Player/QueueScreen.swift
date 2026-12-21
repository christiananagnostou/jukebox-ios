import SwiftUI

private extension View {
  func queueListStyle() -> some View {
    listStyle(.plain)
      .accessibilityIdentifier("queue-list")
      .scrollContentBackground(.hidden).background(AppColor.canvas)
      .scrollDismissesKeyboard(.interactively)
      .scrollEdgeEffectStyle(.soft, for: .vertical)
  }

  func queueSummary(inset: CGFloat) -> some View {
    font(AppType.control).foregroundStyle(.secondary)
      .accessibilityElement(children: .combine).accessibilityIdentifier("queue-summary")
      .queueListRow(inset: inset)
  }

  func queueListRow(inset: CGFloat) -> some View {
    listRowInsets(EdgeInsets(top: 3, leading: inset, bottom: 3, trailing: inset))
      .listRowBackground(Color.clear).listRowSeparator(.hidden)
  }
}

struct QueueScreen: View {
  @Environment(\.playlistPicker) private var playlistPicker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.horizontalSizeClass) private var sizeClass
  private var rowInset: CGFloat { AppSpacing.pageInset(for: sizeClass) }
  let store: PlayerStore
  var standalone = false
  @State private var query = ""
  @State private var searching = false
  @State private var result: SearchResult?
  @State private var focusRequest = 0

  private struct Search: Equatable {
    let queue: UUID
    let text: String
  }

  private struct SearchResult {
    let search: Search
    let entries: [QueueEntry]
  }

  var body: some View {
    Group {
      if store.macSelected, let desktop = store.desktop {
        if let queue = desktop.remote.queue {
          DesktopQueue(desktop: desktop, store: store, queue: queue, presentation: .list(inset: rowInset))
            .id(queue.id)
        } else {
          ContentUnavailableView("Nothing queued", systemImage: "music.note")
        }
      } else {
        localQueue
      }
    }
    .navigationTitle("Queue")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if standalone {
        ToolbarItem(placement: .cancellationAction) {
          MusicSheetClose(title: "Close queue", symbol: "xmark", identifier: "close-queue")
        }.sharedBackgroundVisibility(.hidden)
      }
    }
  }

  private var localQueue: some View {
    let contents = store.queueContents
    let search = Search(
      queue: contents.id, text: query.trimmingCharacters(in: .whitespacesAndNewlines))
    let rows =
      search.text.isEmpty ? contents.entries : result?.search == search ? result?.entries : nil
    return ScrollViewReader { proxy in
      List {
        restoration
        if !contents.entries.isEmpty {
          QueueSummary(
            contents: contents, index: store.queueIndex,
            matches: search.text.isEmpty ? nil : rows?.count
          )
          .queueSummary(inset: rowInset)
        }
        if let rows {
          if rows.isEmpty && !store.hasRemainingQueue {
            if search.text.isEmpty {
              MusicEmptyState(
                title: "The queue is open", systemImage: "list.bullet",
                message: "Play an album or add a track to begin.")
            } else {
              ContentUnavailableView.search(text: search.text)
            }
          }
          ForEach(rows) { entry in
            QueueSong(store: store, entry: entry) {
              guard searching || !query.isEmpty else { return }
              searching = false
              query = ""
              focusRequest += 1
            }
            .queueListRow(inset: rowInset - AppSpacing.compact)
          }
          .onDelete { offsets in
            store.remove(Set(offsets.compactMap { rows.indices.contains($0) ? rows[$0].id : nil }))
          }
          .onMove(perform: !search.text.isEmpty || store.hasRemainingQueue ? nil : { offsets, destination in
            guard search.text.isEmpty, contents.id == store.queueContents.id,
              let from = offsets.first
            else { return }
            store.move(from: from, to: destination)
          })
        } else {
          loading
        }
      }
      .queueListStyle()
      .searchable(text: $query, isPresented: $searching, prompt: "Song, artist or album")
      .toolbar { controls(contents) }
      .task(id: search) {
        result = nil
        guard !search.text.isEmpty else { return }
        do {
          try await Task.sleep(for: .milliseconds(140))
          let matches = try await contents.search(search.text)
          try Task.checkCancellation()
          result = SearchResult(search: search, entries: matches)
        } catch { return }
      }
      .task(id: focusRequest) {
        guard let current = store.current, search.text.isEmpty else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(focusRequest == 0 || reduceMotion ? nil : .snappy) {
          proxy.scrollTo(current.id, anchor: .center)
        }
      }
    }
  }

  @ViewBuilder private var restoration: some View {
    if store.hasRemainingQueue {
      if store.queueRestoreFailed {
        Button("Retry loading saved queue") { store.retryQueueRestoration() }
      } else {
        loading
      }
    }
    if store.nextRequiresRetry {
      Section {
        Text("The next track couldn’t prepare. Your current track can keep playing.")
          .font(AppType.notice).foregroundStyle(.secondary)
        Button("Retry next track") { store.retryNext() }
      }
    }
  }

  private var loading: some View {
    ForEach(0..<3) { _ in
      PlaylistSongSkeleton().queueListRow(inset: rowInset)
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading songs")
  }

  @ToolbarContentBuilder private func controls(_ contents: QueueContents) -> some ToolbarContent {
    if store.current != nil && (contents.entries.count > 8 || !query.isEmpty) {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Go to current song", systemImage: "scope") {
          query = ""
          focusRequest += 1
        }.accessibilityIdentifier("queue-current")
      }
    }
    if !store.isOffline, !store.hasRemainingQueue, let library = contents.library {
      ToolbarItem(placement: .secondaryAction) {
        Button("Save to playlist", systemImage: "music.note.list") {
          guard contents.id == store.queueContents.id else { return }
          playlistPicker?.present(
            contents.entries.map(\.track), from: store.playbackOrigin(library: library),
            store: store)
        }
      }
    }
    ToolbarItem(placement: .primaryAction) {
      EditButton().buttonStyle(SongOrderButtonStyle())
        .disabled(store.hasRemainingQueue || !query.isEmpty || contents.entries.isEmpty)
    }.sharedBackgroundVisibility(.hidden)
  }
}

private struct QueueSummary: View {
  let contents: QueueContents
  let index: Int
  let matches: Int?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack {
      if let matches {
        Text(matches == 1 ? "1 match" : "\(matches) matches")
          .changingCount(matches)
      } else {
        Text("Song \(index + 1) of \(contents.entries.count)")
          .changingCount(index + 1)
          .animation(reduceMotion ? nil : AppMotion.feedback, value: contents.entries.count)
        Spacer()
        if let seconds = contents.duration {
          let units: Set<Duration.UnitsFormatStyle.Unit> =
            seconds < 3600 ? [.minutes, .seconds] : [.hours, .minutes]
          Text(
            Duration.seconds(seconds).formatted(
              .units(allowed: units, width: .abbreviated, maximumUnitCount: 2))
          )
          .accessibilityLabel("Total duration")
          .accessibilityValue(listeningTime(seconds) ?? "")
        }
      }
    }
  }
}

private struct QueueSongLabel<Artwork: View>: View {
  let title: String
  let artist: String
  let duration: Double
  var currentPhase: PlayerPhase?
  var context: MusicTextContext = .browsing
  @ViewBuilder let artwork: () -> Artwork
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      artwork().frame(width: AppSize.trackCover, height: AppSize.trackCover)
        .overlay {
          if let currentPhase {
            Image(systemName: currentPhase.requestsPlayback ? "waveform" : "pause.fill")
              .symbolSwap(currentPhase.requestsPlayback)
              .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(.black.opacity(0.52), in: .rect(cornerRadius: AppRadius.artwork))
          }
        }.accessibilityHidden(true)
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(title).font(AppType.primary).fixedSize(horizontal: false, vertical: true)
          if !artist.isEmpty { Text(artist).font(AppType.notice).foregroundStyle(.secondary) }
          MusicDurationLabel(seconds: duration)
        }.frame(maxWidth: .infinity, alignment: .leading)
      } else {
        MusicIdentityLabel(title: title, subtitle: artist, current: currentPhase != nil, context: context)
        MusicDurationLabel(seconds: duration)
      }
    }
    .padding(AppSpacing.compact)
    .background(currentPhase != nil ? AppColor.tint.opacity(0.12) : .clear, in: .rect(cornerRadius: AppRadius.panel))
    .contentShape(.rect)
  }
}

struct QueueSong: View {
  let store: PlayerStore
  let entry: QueueEntry
  var onSelect: (() -> Void)? = nil

  var body: some View {
    let current = entry.id == store.current?.id
    Button {
      store.select(entry.id)
      onSelect?()
    } label: {
      QueueSongLabel(
        title: entry.track.title, artist: entry.track.artist, duration: entry.track.duration,
        currentPhase: current ? store.phase : nil, context: .occurrence(entry.id)
      ) {
        CatalogCover(
          store: store, item: entry.track, origin: store.playbackOrigin(library: entry.libraryID)
        )
      }
    }
    .buttonStyle(MusicButtonStyle(radius: AppRadius.panel))
    .accessibilityValue(current ? store.phase.accessibilityDescription : "Queued")
    .contextMenu {
      if let origin = store.playbackOrigin(library: entry.libraryID) {
        DownloadAction(store: store, song: entry.track, origin: origin) {
          store.queueContents.entries.contains { $0.id == entry.id }
        }
      }
      if !current {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
          store.moveNext(entry.id)
        }
      }
      Button("Remove from queue", systemImage: "minus.circle", role: .destructive) {
        store.remove([entry.id])
      }
    }
  }
}

@MainActor @Observable private final class QueueArtworkBatches {
  private let size = 16
  @ObservationIgnored private var rows = Set<Int>()
  private var active = Set<Int>()

  func setVisible(_ visible: Bool, at index: Int) {
    if visible { rows.insert(index) } else { rows.remove(index) }
    let batches = Set(rows.map { $0 / size })
    if active != batches { active = batches }
  }

  func ids(in entries: [DesktopPlayback.Entry], access: TransferAccess?) -> Set<String> {
    guard let access else { return [] }
    return Set(active.flatMap { batch in
      entries.dropFirst(batch * size).prefix(size).compactMap {
        access.song($0).map { playlistTrackKey($0.itemId) }
      }
    })
  }
}

struct DesktopQueue: View {
  enum Presentation {
    case list(inset: CGFloat), preview
  }
  let desktop: LinkedDesktop
  let store: PlayerStore
  let queue: DesktopPlayback.Queue
  let presentation: Presentation
  @State private var pages = DesktopQueuePages()
  @State private var artwork = QueueArtworkBatches()
  @State private var tracks: [String: VerifiedTrack] = [:]

  private var isCurrent: Bool {
    store.desktop === desktop && store.macSelected && desktop.remote.queue?.id == queue.id
  }

  private var entries: [DesktopPlayback.Entry] {
    switch presentation {
    case .preview: Array(queue.upNext.prefix(2))
    case .list: pages.entries.isEmpty ? queue.upNext : pages.entries
    }
  }

  var body: some View {
    let rows = entries
    let ids = artwork.ids(in: rows, access: desktop.access)
    Group {
      switch presentation {
      case .preview:
        VStack(spacing: AppSpacing.compact) {
          ForEach(rows.enumerated(), id: \.element.id) { index, item in
            upcoming(item, index: index).accessibilityIdentifier("player-up-next-\(index)")
          }
        }
      case .list(let inset):
        List {
          HStack {
            Text(desktop.remote.playing ? "Playing on \(store.outputName)" : "Paused on \(store.outputName)")
            Spacer()
            if !rows.isEmpty && (!queue.hasMore || pages.phase == .complete) {
              Text("\(rows.count) up next")
            }
          }.queueSummary(inset: inset)
          let phase: PlayerPhase = desktop.remote.playing ? .playing : .paused
          row(queue.current, currentPhase: phase)
            .accessibilityElement(children: .combine)
            .accessibilityValue(phase.accessibilityDescription)
            .accessibilityIdentifier("desktop-current")
            .queueListRow(inset: inset - AppSpacing.compact)
          ForEach(rows.enumerated(), id: \.element.id) { index, item in
            upcoming(item, index: index)
              .accessibilityIdentifier("desktop-next-\(index)")
              .queueListRow(inset: inset - AppSpacing.compact)
          }
          if queue.hasMore {
            switch pages.phase {
            case .more:
              PlaylistSongSkeleton().queueListRow(inset: inset)
                .task(id: pages.entries.count) { await pages.load(queue, from: desktop) }
            case .failed:
              Button("Try loading more songs again") { pages.retry() }
                .queueListRow(inset: inset)
            case .complete: EmptyView()
            }
          }
        }.queueListStyle()
      }
    }.task(id: ids) { await resolveArtwork(ids) }
  }

  private func upcoming(_ item: DesktopPlayback.Entry, index: Int) -> some View {
    Button {
      guard isCurrent, desktop.access?.song(item) != nil else { return }
      desktop.send(.playEntry(item.id), player: store)
    } label: { row(item) }
      .buttonStyle(MusicButtonStyle(radius: AppRadius.panel))
      .disabled(store.outputBusy || desktop.access?.song(item) == nil)
      .accessibilityValue("Queued")
      .onAppear { artwork.setVisible(true, at: index) }
      .onDisappear { artwork.setVisible(false, at: index) }
  }

  private func resolveArtwork(_ ids: Set<String>) async {
    guard !Task.isCancelled, isCurrent else { return }
    var known = tracks.filter { ids.contains($0.key) }
    if let current = desktop.remote.current, let library = current.libraryID {
      let key = playlistTrackKey(current.track.id)
      if ids.contains(key) { known[key] = VerifiedTrack(track: current.track, library: library) }
    }
    tracks = known
    let missing = ids.subtracting(known.keys)
    guard !missing.isEmpty, let access = desktop.access,
      let catalog = store.transferCatalog,
      let resolved = try? await catalog.verifiedTracks(ids: missing.sorted()),
      !Task.isCancelled, isCurrent,
      desktop.access?.matches(server: access.serverId, user: access.userId) == true else { return }
    for result in resolved where result.track.kind == "Audio" {
      let key = playlistTrackKey(result.track.id)
      if missing.contains(key) { known[key] = result }
    }
    tracks = known
  }

  private func row(_ entry: DesktopPlayback.Entry, currentPhase: PlayerPhase? = nil) -> some View {
    QueueSongLabel(
      title: entry.title, artist: entry.artist ?? "", duration: Double(entry.durationMs ?? 0) / 1000,
      currentPhase: currentPhase
    ) {
      if currentPhase != nil, let current = desktop.remote.current {
        CatalogCover(store: store, item: current.track, origin: store.playbackOrigin(library: current.libraryID))
      } else if let song = desktop.access?.song(entry), let track = tracks[playlistTrackKey(song.itemId)] {
        CatalogCover(store: store, item: track.track, origin: store.playbackOrigin(library: track.library))
      } else {
        CoverArt(data: nil, demo: false, fallbackTitle: entry.title)
      }
    }
  }
}
