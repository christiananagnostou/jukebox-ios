import SwiftUI

#if DEBUG
  #Preview("Queue — the only song removed") {
    @Previewable @State var store = PlayerStore.preview()
    @Previewable @State var undo: PlayerStore.UpcomingUndo?
    VStack {
      if store.current == nil {
        EmptyPlayerQueue(store: store, undo: undo)
      } else {
        PlayerScreen(store: store, panel: .queue)
      }
    }
    .task {
      await store.enterFixture(service: FixtureCatalog.preview())
      await store.browser?.loadLibraries()
      store.enqueue(CatalogFixtures.tracks(CatalogFixtures.album(0))[0], next: false)
      undo = store.editQueueSong(
        .remove, at: 0, membership: store.queueContents.id, revision: store.outputRevision)
    }
  }

  #Preview("Queue — three albums on a short phone") {
    @Previewable @State var store = PlayerStore.preview()
    PlayerScreen(store: store, related: { _, _ in }, panel: .queue)
      .frame(width: 375, height: 667)
      .preferredColorScheme(.dark)
      .task {
        await store.enterFixture(service: FixtureCatalog.preview())
        await store.browser?.loadLibraries()
        let songs = [0, 1, 2].flatMap { CatalogFixtures.tracks(CatalogFixtures.album($0)) }
        store.playItems(songs, startAt: 1, library: "fixture-music")
        store.pause()
      }
  }
#endif

struct EmptyPlayerQueue: View {
  let store: PlayerStore
  let undo: PlayerStore.UpcomingUndo?

  var body: some View {
    VStack(spacing: AppSpacing.compact) {
      MusicEmptyState(
        title: "Nothing queued", systemImage: "music.note",
        message: "Choose music to start listening."
      ).fixedSize(horizontal: false, vertical: true)
      QueueUndoButton(store: store, undo: undo)
    }.padding(AppSpacing.section)
  }
}

private struct QueueUndoButton: View {
  let store: PlayerStore
  let undo: PlayerStore.UpcomingUndo?

  var body: some View {
    if let undo, store.canUndoUpcoming(undo) {
      Button {
        store.undoUpcoming(undo)
      } label: {
        Label("Undo", systemImage: "arrow.uturn.backward")
          .font(AppType.control).padding(.horizontal, AppSpacing.group)
          .frame(minHeight: AppSize.accessory)
          .background(AppColor.subdued, in: .capsule)
          .frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Undo queue edit").accessibilityIdentifier("queue-edit-undo")
      .disabled(store.outputBusy)
    }
  }
}

struct PlayerQueuePanel: View {
  let store: PlayerStore
  let nextAlbum: NextAlbumCard?
  let searchFocus: FocusState<Bool>.Binding
  @Binding var undo: PlayerStore.UpcomingUndo?
  @Environment(\.playlistPicker) private var playlistPicker
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var expanded = true
  @State private var showHistory = false
  @State private var searching = false
  @State private var query = ""
  @State private var focusRequest = 0
  @State private var editMode = EditMode.inactive

  var body: some View {
    VStack(spacing: 0) {
      header
      if store.macSelected {
        if let desktop = store.desktop, let queue = desktop.remote.queue {
          DesktopQueue(desktop: desktop, store: store, queue: queue).id(queue.id)
        } else {
          ContentUnavailableView("Nothing queued", systemImage: "music.note")
        }
      } else if showHistory || searching {
        QueueHistoryList(store: store, query: query, focusRequest: focusRequest, undo: $undo) {
          guard searching else { return }
          showHistory = true
          closeSearch()
          focusRequest += 1
        }
      } else {
        upcoming
      }
    }
    .environment(\.editMode, $editMode)
    .padding(.horizontal, AppSpacing.section)
    .onChange(of: store.outputRevision) { expanded = true }
    .selectionHaptic(trigger: showHistory)
    .onChange(of: store.macSelected) {
      closeSearch()
      showHistory = false
      editMode = .inactive
    }
  }

  private func closeSearch() {
    searchFocus.wrappedValue = false
    searching = false
    query = ""
  }

  private var heading: String { showHistory ? "All songs" : "Up next" }

  private var header: some View {
    HStack(spacing: AppSpacing.compact) {
      if searching, !store.macSelected {
        MediaSearchField(title: "Song, artist or album", identifier: "queue-search-field",
          text: $query, focused: searchFocus)
          .onAppear { searchFocus.wrappedValue = true }
        Button(action: closeSearch) {
          Image(systemName: AppSymbol.close)
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .accessibilityLabel("Close search")
        .accessibilityIdentifier("queue-search-close")
      } else if store.macSelected || editMode.isEditing {
        Text(heading).font(AppType.section).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 0)
        if editMode.isEditing {
          Button { editMode = .inactive } label: {
            Text("Done").font(AppType.control)
              .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
          }
          .accessibilityIdentifier("queue-reorder-done")
        }
      } else {
        actions
        Spacer(minLength: 0)
        QueueUndoButton(store: store, undo: undo)
      }
    }
    .buttonStyle(.plain)
    .frame(minHeight: AppSize.target)
  }

  private var actions: some View {
    let contents = store.queueContents
    return Menu {
      Button(showHistory ? "Show up next" : "Show all songs", systemImage: showHistory ? "music.note.list" : "clock") {
        showHistory.toggle()
      }
      .accessibilityIdentifier("queue-history")
      if showHistory, contents.entries.count > 8 {
        Button("Go to current song", systemImage: "waveform") { focusRequest += 1 }
          .accessibilityIdentifier("queue-current")
      }
      if contents.entries.count > 1 {
        Button("Search queue", systemImage: AppSymbol.search) { searching = true }
          .accessibilityIdentifier("queue-search")
      }
      if !store.hasRemainingQueue, !contents.entries.isEmpty {
        Divider()
        if contents.entries.count > 1 {
          Button("Reorder songs", systemImage: "arrow.up.arrow.down") {
            showHistory = true
            editMode = .active
          }
          .disabled(store.outputBusy)
          .accessibilityIdentifier("queue-reorder")
        }
        if !store.isOffline, let library = contents.library, let playlistPicker {
          Button("Save to playlist", systemImage: "music.note.list") {
            guard !store.macSelected, contents.id == store.queueContents.id else { return }
            playlistPicker.present(contents.entries.map(\.track),
              from: store.playbackOrigin(library: library), store: store)
          }
          .accessibilityIdentifier("queue-save")
        }
      }
    } label: {
      HStack(spacing: AppSpacing.inset) {
        Text(heading).font(AppType.section).lineLimit(1)
        Image(systemName: "chevron.down").font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting)
      }
      .frame(minHeight: AppSize.target).contentShape(.rect)
    }
    .menuStyle(.button)
    .accessibilityLabel(heading)
    .accessibilityHint("Queue options")
    .accessibilityIdentifier("queue-actions")
  }

  private var upcoming: some View {
    let contents = store.queueContents
    let revision = store.outputRevision
    let card = nextAlbum.flatMap {
      $0.boundary.membership == contents.id && $0.boundary.range.contains(store.queueIndex) ? $0 : nil
    }
    let start = min(store.queueIndex + 1, contents.entries.count)
    let runs = contents.runs.drop { $0.range.upperBound <= start }
    return List {
      Group {
        QueueRestorationRows(store: store)
        if store.repeatMode == .one {
          Text("Repeating this track").font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        ForEach(runs) { run in
          let lower = max(start, run.range.lowerBound)
          let rows = contents.entries[lower..<run.range.upperBound]
          let showsNext = card?.boundary.range.upperBound == lower && card?.boundary.queued != nil
          Section {
            if showsNext, let card {
              card.inQueue($expanded).padding(.vertical, AppSpacing.compact)
            } else if run.isAlbum, let first = rows.first {
              albumSummary(first, tracks: rows, current: run.range.contains(store.queueIndex))
            }
            if !showsNext || expanded {
              tracks(rows, in: run, membership: contents.id, revision: revision)
            }
          }
        }
        if !store.hasRemainingQueue && store.repeatMode != .one {
          Text(store.repeatMode == .all ? "The queue repeats at the end" : "End of queue")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
            .padding(.vertical, AppSpacing.compact)
        }
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
      .listSectionSeparator(.hidden)
    }
    .listStyle(.plain)
    .listSectionSpacing(0)
    .environment(\.defaultMinListRowHeight, AppSpacing.section)
    .scrollContentBackground(.hidden)
    .animation(reduceMotion ? nil : AppMotion.feedback, value: contents.id)
    .animation(reduceMotion ? nil : AppMotion.feedback, value: expanded)
    .accessibilityIdentifier("queue-upcoming")
  }

  private func albumSummary(_ entry: QueueEntry, tracks: ArraySlice<QueueEntry>, current: Bool) -> some View {
    let track = entry.track
    let seconds = tracks.reduce(0.0) { $0 + $1.track.duration }
    let count = tracks.count == 1 ? "1 track" : "\(tracks.count) tracks"
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    return HStack(spacing: AppSpacing.compact) {
      if !current {
        CatalogCover(store: store, item: track, origin: store.playbackOrigin(library: entry.libraryID))
          .frame(width: AppSize.trackCover, height: AppSize.trackCover)
          .accessibilityHidden(true)
      }
      layout {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(track.album).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
          if !current && !track.artist.isEmpty {
            Text(track.artist).font(AppType.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if seconds > 0, tracks.allSatisfy({ $0.track.duration > 0 }),
          let minutes = Int(exactly: (seconds / 60).rounded(.up)) {
          Text("\(count) · \(minutes) min")
        } else {
          Text(count)
        }
      }
    }
    .font(AppType.notice.weight(.medium)).foregroundStyle(AppColor.supporting)
    .padding(.vertical, current ? AppSpacing.detail : AppSpacing.compact)
    .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    .accessibilityIdentifier("queue-album-\(tracks.startIndex)")
  }

  private func tracks(
    _ rows: ArraySlice<QueueEntry>, in run: QueueContents.Run, membership: UUID, revision: UUID
  ) -> some View {
    let start = rows.startIndex
    let editable = !store.outputBusy && !store.hasRemainingQueue
    func apply(_ change: PlayerStore.UpcomingEdit, at index: Int) {
      if let receipt = store.editUpcoming(change, at: index, membership: membership, revision: revision) {
        undo = receipt
      }
    }
    return ForEach(rows.enumerated(), id: \.element.id) { offset, entry in
      let index = start + offset
      UpcomingTrack(
        entry: entry, store: store, run: run, editable: editable,
        play: {
          guard !store.macSelected, store.outputRevision == revision, store.queueContents.id == membership,
            !store.outputBusy else { return }
          store.select(entry.id)
        },
        edit: { apply($0, at: index) }, index: index, firstUpcoming: store.queueIndex + 1)
    }
    .onMove(perform: editable ? { offsets, destination in
      guard let from = offsets.first, offsets.count == 1 else { return }
      apply(.move(before: start + destination), at: start + from)
    } : nil)
  }
}

private struct UpcomingTrack: View {
  let entry: QueueEntry
  let store: PlayerStore
  private var track: MusicItem { entry.track }
  let run: QueueContents.Run
  let editable: Bool
  let play: () -> Void
  let edit: (PlayerStore.UpcomingEdit) -> Void
  let index: Int
  let firstUpcoming: Int
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let removable = editable && store.canRemoveQueueSong(entry)
    let canPlayNext = index > firstUpcoming
    let canMoveDown = index < run.range.upperBound - 1
    HStack(spacing: AppSpacing.detail) {
      Button(action: play) {
        HStack(spacing: AppSpacing.group) {
          if !run.isAlbum {
            CatalogCover(store: store, item: track, origin: store.playbackOrigin(library: entry.libraryID))
              .frame(width: AppSize.control, height: AppSize.control).accessibilityHidden(true)
          } else {
            Text(track.number <= 0 ? String(index + 1) : String(track.number))
              .font(AppType.secondary.monospacedDigit()).foregroundStyle(AppColor.supporting)
              .frame(minWidth: AppSize.indexColumn)
          }
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text(track.title).font(AppType.control)
              .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            if run.showArtists && !track.artist.isEmpty {
              Text(track.artist).font(AppType.secondary).foregroundStyle(AppColor.supporting)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
            if typeSize.isAccessibilitySize { MusicDurationLabel(seconds: track.duration) }
          }
          .padding(.vertical, AppSpacing.detail)
          .frame(maxWidth: .infinity, alignment: .leading)
          if !typeSize.isAccessibilitySize { MusicDurationLabel(seconds: track.duration) }
        }
        .frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .accessibilityValue("Queued")
      .accessibilityIdentifier("queue-upcoming-\(index)")
      if editable, removable || canPlayNext || canMoveDown {
        Menu {
          if canPlayNext {
            Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
              edit(.move(before: firstUpcoming))
            }
          }
          if index > max(firstUpcoming, run.range.lowerBound) {
            Button("Move up", systemImage: "arrow.up") { edit(.move(before: index - 1)) }
          }
          if canMoveDown {
            Button("Move down", systemImage: "arrow.down") { edit(.move(before: index + 2)) }
          }
          if removable {
            Button("Remove from queue", systemImage: "trash", role: .destructive) { edit(.remove) }
          }
        } label: {
          Image(systemName: AppSymbol.more).font(AppType.control).foregroundStyle(AppColor.supporting)
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .accessibilityLabel("Queue options for " + track.title)
        .accessibilityIdentifier("queue-options-\(index)")
      }
    }
    .buttonStyle(.plain)
    .swipeActions {
      if removable { QueueTrash { edit(.remove) } }
    }
    .overlay(alignment: .bottom) {
      if index < run.range.upperBound - 1 { Divider().padding(.leading, AppSpacing.wide) }
    }
  }
}
