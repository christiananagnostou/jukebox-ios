import SwiftUI

private extension View {
  func queueListStyle() -> some View {
    listStyle(.plain)
      .accessibilityIdentifier("queue-list")
      .scrollContentBackground(.hidden)
      .scrollDismissesKeyboard(.interactively)
      .pageScrollEdges()
  }

  func queueSummary() -> some View {
    font(AppType.control).foregroundStyle(AppColor.supporting)
      .accessibilityElement(children: .combine).accessibilityIdentifier("queue-summary")
      .queueListRow(inset: AppSpacing.compact)
  }

  func queueListRow(inset: CGFloat) -> some View {
    listRowInsets(EdgeInsets(top: 3, leading: inset, bottom: 3, trailing: inset))
      .listRowBackground(Color.clear).listRowSeparator(.hidden)
  }
}

struct QueueTrash: View {
  let remove: () -> Void

  var body: some View {
    Button(role: .destructive, action: remove) {
      Image(systemName: "trash")
    }
    .accessibilityLabel("Remove from queue")
    .accessibilityIdentifier("queue-remove")
    .removalSwipeStyle()
  }
}

private extension PlayerStore {
  func queueRowAction() -> CatalogAction {
    let membership = queueContents.id
    let revision = outputRevision
    return CatalogAction(isCurrent: {
      !self.macSelected && !self.outputBusy && self.queueContents.id == membership && self.outputRevision == revision
    })
  }
}

struct QueueHistoryList: View {
  let store: PlayerStore
  let query: String
  let focusRequest: Int
  @Binding var undo: PlayerStore.UpcomingUndo?
  let onSelect: () -> Void
  @State private var result: SearchResult?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private struct Search: Equatable {
    let queue: UUID
    let text: String
  }

  private struct SearchResult {
    let search: Search
    let entries: [QueueEntry]
  }

  var body: some View {
    let contents = store.queueContents
    let revision = store.outputRevision
    let action = store.queueRowAction()
    let search = Search(
      queue: contents.id, text: query.trimmingCharacters(in: .whitespacesAndNewlines))
    let rows =
      search.text.isEmpty ? contents.entries : result?.search == search ? result?.entries : nil
    func apply(_ edit: PlayerStore.UpcomingEdit, at index: Int) {
      if let receipt = store.editQueueSong(edit, at: index, membership: contents.id, revision: revision) {
        undo = receipt
      }
    }
    return ScrollViewReader { proxy in
      List {
        QueueRestorationRows(store: store)
        if !contents.entries.isEmpty {
          QueueSummary(
            contents: contents, index: store.queueIndex,
            matches: search.text.isEmpty ? nil : rows?.count
          )
          .queueSummary()
        }
        if let rows {
          if rows.isEmpty && !store.hasRemainingQueue {
            Text("No matching songs").font(AppType.primary).foregroundStyle(AppColor.supporting)
              .queueListRow(inset: AppSpacing.compact)
          }
          ForEach(rows) { entry in
            QueueSong(store: store, entry: entry, action: action, onSelect: onSelect) { edit in
              guard action.isCurrent(), !store.hasRemainingQueue,
                let index = contents.entries.firstIndex(where: { $0.id == entry.id })
              else { return }
              if case .remove = edit, index == store.queueIndex {
                store.remove([entry.id])
              } else {
                apply(edit, at: index)
              }
            }
            .queueListRow(inset: 0)
          }
          .onMove(perform: !search.text.isEmpty || store.hasRemainingQueue || store.outputBusy ? nil : { offsets, destination in
            guard let from = offsets.first, offsets.count == 1 else { return }
            apply(.move(before: destination), at: from)
          })
        } else {
          QueueLoading()
        }
      }
      .queueListStyle()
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
        withAnimation(focusRequest == 0 || reduceMotion ? nil : AppMotion.feedback) {
          proxy.scrollTo(current.id, anchor: .center)
        }
      }
    }
  }
}

struct QueueRestorationRows: View {
  let store: PlayerStore
  var body: some View {
    let action = store.queueRowAction()
    if store.hasRemainingQueue {
      if store.queueRestoreFailed {
        Button("Retry loading saved queue") {
          guard action.isCurrent(), store.queueRestoreFailed else { return }
          store.retryQueueRestoration()
        }.disabled(store.outputBusy)
      } else {
        QueueLoading()
      }
    }
    if store.nextRequiresRetry {
      Section {
        Text("The next track couldn’t prepare. Your current track can keep playing.")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
        Button("Retry next track") { action.perform { store.retryNext() } }
          .disabled(store.outputBusy)
      }
    }
  }
}

private struct QueueLoading: View {
  var body: some View {
    ForEach(0..<3) { _ in
      PlaylistSongSkeleton().queueListRow(inset: 0)
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading songs")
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
              .foregroundStyle(AppColor.onArtwork).frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(AppColor.artworkTrack, in: .rect(cornerRadius: AppRadius.artwork))
          }
        }.accessibilityHidden(true)
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(title).font(AppType.primary).fixedSize(horizontal: false, vertical: true)
          if !artist.isEmpty { Text(artist).font(AppType.notice).foregroundStyle(AppColor.supporting) }
          MusicDurationLabel(seconds: duration)
        }.frame(maxWidth: .infinity, alignment: .leading)
      } else {
        MusicIdentityLabel(title: title, subtitle: artist, current: currentPhase != nil, context: context)
        MusicDurationLabel(seconds: duration)
      }
    }
    .padding(AppSpacing.compact)
    .background(currentPhase != nil ? AppColor.highlight : .clear, in: .rect(cornerRadius: AppRadius.panel))
    .contentShape(.rect)
  }
}

private struct QueueSong: View {
  let store: PlayerStore
  let entry: QueueEntry
  let action: CatalogAction
  let onSelect: () -> Void
  let edit: (PlayerStore.UpcomingEdit) -> Void

  var body: some View {
    let current = entry.id == store.current?.id
    let editable = !store.hasRemainingQueue && !store.outputBusy
    Button {
      action.perform {
        store.select(entry.id)
        onSelect()
      }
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
    .musicMenu {
      var commands: [MusicCommand] = []
      if let origin = store.playbackOrigin(library: entry.libraryID) {
        commands = DownloadAction(store: store, song: entry.track, origin: origin) {
          action.isCurrent() && store.queueContents.entries.contains { $0.id == entry.id }
        }.commands
      }
      if editable {
        let next = store.queueIndex + 1
        let entries = store.queueContents.entries
        if !current, !entries.indices.contains(next) || entries[next].id != entry.id {
          commands.append(MusicCommand("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
            edit(.move(before: next))
          })
        }
        commands.append(MusicCommand("Remove from queue", systemImage: "trash", destructive: true) {
          edit(.remove)
        })
      }
      return commands
    }
    .accessibilityValue(current ? store.phase.accessibilityDescription : "Queued")
    .accessibilityIdentifier("queue-song-" + entry.track.id)
    .swipeActions(allowsFullSwipe: false) {
      if editable { QueueTrash { edit(.remove) } }
    }
    .disabled(store.outputBusy)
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
  let desktop: LinkedDesktop
  let store: PlayerStore
  let queue: DesktopPlayback.Queue
  @State private var pages = DesktopQueuePages()
  @State private var artwork = QueueArtworkBatches()
  @State private var tracks: [String: VerifiedTrack] = [:]

  private var isCurrent: Bool {
    store.desktop === desktop && store.macSelected && desktop.remote.queue?.id == queue.id
  }

  var body: some View {
    let rows = pages.entries.isEmpty ? queue.upNext : pages.entries
    let ids = artwork.ids(in: rows, access: desktop.access)
    List {
      if rows.isEmpty && !queue.hasMore {
        Text("End of queue").font(AppType.notice).foregroundStyle(AppColor.supporting)
          .queueListRow(inset: 0)
      }
      ForEach(rows.enumerated(), id: \.element.id) { index, item in
        upcoming(item, index: index)
          .accessibilityIdentifier("desktop-next-\(index)")
          .queueListRow(inset: 0)
      }
      if queue.hasMore {
        switch pages.phase {
        case .more:
          PlaylistSongSkeleton().queueListRow(inset: AppSpacing.compact)
            .task(id: pages.entries.count) { await pages.load(queue, from: desktop) }
        case .failed:
          Button("Try loading more songs again") { pages.retry() }
            .queueListRow(inset: AppSpacing.compact)
        case .complete: EmptyView()
        }
      }
    }
    .queueListStyle()
    .task(id: ids) { await resolveArtwork(ids) }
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

  private func row(_ entry: DesktopPlayback.Entry) -> some View {
    QueueSongLabel(
      title: entry.title, artist: entry.artist ?? "", duration: Double(entry.durationMs ?? 0) / 1000
    ) {
      if let song = desktop.access?.song(entry), let track = tracks[playlistTrackKey(song.itemId)] {
        CatalogCover(store: store, item: track.track, origin: store.playbackOrigin(library: track.library))
      } else {
        CoverArt(data: nil, demo: false, fallbackTitle: entry.title)
      }
    }
  }
}
