import SwiftUI

struct PlayerQueuePanel: View {
  let store: PlayerStore
  let nextAlbum: NextAlbumCard?
  let searchFocus: FocusState<Bool>.Binding
  @Environment(\.playlistPicker) private var playlistPicker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var undo: PlayerStore.UpcomingUndo?
  @State private var expanded = false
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
        QueueHistoryList(store: store, query: query, focusRequest: focusRequest) {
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
    .onChange(of: store.outputRevision) {
      undo = nil
      expanded = false
    }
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

  private var header: some View {
    HStack(spacing: 0) {
      if searching, !store.macSelected {
        MediaSearchField(title: "Song, artist or album", identifier: "queue-search-field",
          text: $query, focused: searchFocus)
          .onAppear { searchFocus.wrappedValue = true }
        Button(action: closeSearch) { symbol("xmark") }
          .accessibilityLabel("Close search")
          .accessibilityIdentifier("queue-search-close")
      } else {
        ViewThatFits(in: .horizontal) {
          Text(showHistory ? "All songs" : "Up next").fixedSize()
          Text("Queue")
        }
        .font(AppType.identity).lineLimit(1).accessibilityAddTraits(.isHeader)
        Spacer(minLength: AppSpacing.detail)
        if !store.macSelected { controls }
      }
    }
    .buttonStyle(.plain)
    .frame(minHeight: AppSize.target)
  }

  @ViewBuilder private var controls: some View {
    if showHistory {
      let contents = store.queueContents
      if editMode.isEditing {
        EditButton().buttonStyle(SongOrderButtonStyle())
      } else {
        if contents.entries.count > 8 {
          Button { focusRequest += 1 } label: { symbol("scope") }
            .accessibilityLabel("Go to current song").accessibilityIdentifier("queue-current")
        }
        if !store.hasRemainingQueue, !contents.entries.isEmpty {
          Menu {
            Button("Edit queue", systemImage: "pencil") { editMode = .active }
            if !store.isOffline, let library = contents.library {
              Button("Save to playlist", systemImage: "music.note.list") {
                guard !store.macSelected, contents.id == store.queueContents.id else { return }
                playlistPicker?.present(contents.entries.map(\.track),
                  from: store.playbackOrigin(library: library), store: store)
              }
            }
          } label: { symbol("ellipsis") }
            .accessibilityLabel("Queue options")
        }
      }
    } else if let undo, store.canUndoUpcoming(undo) {
      Button { store.undoUpcoming(undo) } label: { symbol("arrow.uturn.backward.circle.fill") }
        .accessibilityLabel("Undo queue edit").accessibilityIdentifier("queue-edit-undo")
        .disabled(store.outputBusy)
    }
    if !editMode.isEditing {
      Button { showHistory.toggle() } label: {
        symbol(showHistory ? "clock.fill" : "clock.arrow.circlepath")
      }
      .accessibilityLabel(showHistory ? "Show up next" : "Show earlier songs")
      .accessibilityIdentifier("queue-history")
      .accessibilityAddTraits(showHistory ? .isSelected : [])
      .selectionHaptic(trigger: showHistory)
      Button { searching = true } label: { symbol("magnifyingglass") }
        .accessibilityLabel("Search queue").accessibilityIdentifier("queue-search")
    }
  }

  private func symbol(_ name: String) -> some View {
    Image(systemName: name).frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
  }

  private var upcoming: some View {
    let contents = store.queueContents
    let revision = store.outputRevision
    let card = nextAlbum.flatMap {
      $0.boundary.membership == contents.id && $0.boundary.range.contains(store.queueIndex) ? $0 : nil
    }
    let boundary = card?.boundary
    let start = min(store.queueIndex + 1, contents.entries.count)
    let end = boundary?.range.upperBound ?? contents.entries.count
    let upcoming = contents.entries[start..<end]
    return List {
      Group {
        QueueRestorationRows(store: store)
        if store.repeatMode == .one {
          Text("Repeating this track").font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        if !upcoming.isEmpty {
          if let boundary {
            albumSummary(boundary.album, tracks: upcoming)
          }
          tracks(upcoming, membership: contents.id, revision: revision, showArtists: boundary == nil)
        } else if !store.hasRemainingQueue && store.repeatMode != .one {
          Text(store.repeatMode == .all ? "The queue repeats at the end" : boundary == nil
            ? "End of queue" : "Last song on this album")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        if let card, let queued = card.boundary.queued {
          card.inQueue($expanded).padding(.vertical, AppSpacing.compact)
          let tail = contents.entries[end...]
          let later = tail.firstIndex { $0.track.albumID != queued.id } ?? tail.endIndex
          if expanded {
            tracks(tail[..<later], membership: contents.id, revision: revision)
          }
          if later < tail.endIndex {
            Text("Later").font(AppType.secondary.weight(.semibold)).foregroundStyle(AppColor.supporting)
            tracks(tail[later...], membership: contents.id, revision: revision, showArtists: true)
          }
        }
      }
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    }
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, AppSpacing.section)
    .scrollContentBackground(.hidden)
    .animation(reduceMotion ? nil : AppMotion.feedback, value: contents.id)
    .animation(reduceMotion ? nil : AppMotion.feedback, value: expanded)
    .accessibilityIdentifier("queue-upcoming")
  }

  private func albumSummary(_ album: MusicItem, tracks: ArraySlice<QueueEntry>) -> some View {
    let seconds = tracks.reduce(0.0) { $0 + $1.track.duration }
    return HStack(spacing: AppSpacing.compact) {
      Text(album.title).lineLimit(1)
      Spacer(minLength: 0)
      Text(tracks.count == 1 ? "1 track" : "\(tracks.count) tracks")
      if seconds > 0, tracks.allSatisfy({ $0.track.duration > 0 }),
        let minutes = Int(exactly: (seconds / 60).rounded(.up)) {
        Text("· \(minutes) min")
      }
    }
    .font(AppType.secondary.weight(.medium)).foregroundStyle(AppColor.supporting)
    .accessibilityElement(children: .combine)
  }

  private func tracks(
    _ rows: ArraySlice<QueueEntry>, membership: UUID, revision: UUID, showArtists: Bool = false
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
        track: entry.track, range: rows.indices, showArtist: showArtists, editable: editable,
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
  let track: MusicItem
  let range: Range<Int>
  let showArtist: Bool
  let editable: Bool
  let play: () -> Void
  let edit: (PlayerStore.UpcomingEdit) -> Void
  let index: Int
  let firstUpcoming: Int
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    HStack(spacing: AppSpacing.detail) {
      Button(action: play) {
        HStack(spacing: AppSpacing.group) {
          Text(showArtist || track.number <= 0 ? String(index + 1) : String(track.number))
            .font(AppType.secondary.monospacedDigit()).foregroundStyle(AppColor.supporting).frame(minWidth: AppSize.indexColumn)
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text(track.title).font(AppType.control)
              .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            if showArtist && !track.artist.isEmpty {
              Text(track.artist).font(AppType.secondary).foregroundStyle(AppColor.supporting)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
            if typeSize.isAccessibilitySize { MusicDurationLabel(seconds: track.duration) }
          }
          .padding(.vertical, AppSpacing.detail)
          .frame(maxWidth: .infinity, alignment: .leading)
          if !typeSize.isAccessibilitySize { MusicDurationLabel(seconds: track.duration) }
        }
        .frame(minHeight: AppSize.sheetTarget).contentShape(.rect)
      }
      .accessibilityValue("Queued")
      .accessibilityIdentifier("queue-upcoming-\(index)")
      if editable {
        Menu {
          if index > firstUpcoming {
            Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
              edit(.move(before: firstUpcoming))
            }
          }
          if index > range.lowerBound {
            Button("Move up", systemImage: "arrow.up") { edit(.move(before: index - 1)) }
          }
          if index < range.upperBound - 1 {
            Button("Move down", systemImage: "arrow.down") { edit(.move(before: index + 2)) }
          }
          Button("Remove from queue", systemImage: "minus.circle", role: .destructive) { edit(.remove) }
        } label: {
          Image(systemName: "line.3.horizontal").font(AppType.control).foregroundStyle(AppColor.supporting)
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .accessibilityLabel("Queue options for " + track.title)
        .accessibilityIdentifier("queue-options-\(index)")
      }
    }
    .buttonStyle(.plain)
    .swipeActions {
      if editable {
        Button("Remove", systemImage: "minus.circle", role: .destructive) { edit(.remove) }
          .removalSwipeStyle()
      }
    }
    .overlay(alignment: .bottom) {
      if index < range.upperBound - 1 { Divider().padding(.leading, AppSpacing.wide) }
    }
  }
}
