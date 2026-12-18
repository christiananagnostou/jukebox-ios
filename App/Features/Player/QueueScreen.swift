import SwiftUI

struct QueueScreen: View {
  @Environment(\.playlistPicker) private var playlistPicker
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    if store.macSelected, let desktop = store.desktop {
      Group {
        if let session = desktop.remote.session {
          DesktopQueue(desktop: desktop, store: store, session: session)
            .id([session.sessionId, String(session.revision), session.current.id])
        } else {
          ContentUnavailableView("Nothing queued", systemImage: "music.note")
        }
      }
      .navigationTitle("Queue")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if standalone {
          ToolbarItem(placement: .cancellationAction) {
            MusicSheetClose(title: "Close queue", symbol: "xmark", identifier: "close-queue")
          }
        }
      }
    } else {
      localQueue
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
          .listRowSeparator(.hidden).listRowBackground(Color.clear)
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
            .listRowInsets(EdgeInsets(top: 3, leading: 12, bottom: 3, trailing: 12))
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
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
      .listStyle(.plain)
      .accessibilityIdentifier("queue-list")
      .scrollContentBackground(.hidden).background(MusicUI.canvas)
      .scrollDismissesKeyboard(.interactively)
      .scrollEdgeEffectStyle(.soft, for: .vertical)
      .navigationTitle("Queue")
      .navigationBarTitleDisplayMode(.inline)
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
          .font(MusicType.notice).foregroundStyle(.secondary)
        Button("Retry next track") { store.retryNext() }
      }
    }
  }

  private var loading: some View {
    ForEach(0..<3) { _ in
      HStack(spacing: 12) {
        MusicSkeleton(radius: 6).frame(width: 44, height: 44)
        VStack(alignment: .leading, spacing: 6) {
          MusicSkeleton().frame(height: 14).padding(.trailing, 40)
          MusicSkeleton().frame(width: 92, height: 10)
        }
      }.frame(minHeight: 56)
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
        .accessibilityHidden(true)
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading songs")
  }

  @ToolbarContentBuilder private func controls(_ contents: QueueContents) -> some ToolbarContent {
    if standalone {
      ToolbarItem(placement: .cancellationAction) {
        MusicSheetClose(title: "Close queue", symbol: "xmark", identifier: "close-queue")
      }.sharedBackgroundVisibility(.hidden)
    }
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
      EditButton().font(MusicType.control).frame(minWidth: 44, minHeight: 44)
        .buttonStyle(MusicButtonStyle())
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
    }.font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
      .accessibilityElement(children: .combine).accessibilityIdentifier("queue-summary")
  }
}

struct QueueSong: View {
  let store: PlayerStore
  let entry: QueueEntry
  var onSelect: (() -> Void)? = nil
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let current = entry.id == store.current?.id
    Button {
      store.select(entry.id)
      onSelect?()
    } label: {
      HStack(spacing: 12) {
        CatalogCover(
          store: store, item: entry.track, origin: store.playbackOrigin(library: entry.libraryID)
        )
        .frame(width: 44, height: 44)
        .overlay {
          if current {
            Image(systemName: store.playbackRequested ? "waveform" : "pause.fill")
              .symbolSwap(store.playbackRequested)
              .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(.black.opacity(0.52), in: .rect(cornerRadius: MusicUI.artworkRadius))
          }
        }.accessibilityHidden(true)
        if typeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 4) {
            Text(entry.track.title).font(MusicType.primary).fixedSize(
              horizontal: false, vertical: true)
            Text(entry.track.artist).font(MusicType.notice).foregroundStyle(.secondary)
            MusicDurationLabel(seconds: entry.track.duration)
          }.frame(maxWidth: .infinity, alignment: .leading)
        } else {
          MusicIdentityLabel(
            title: entry.track.title, subtitle: entry.track.artist,
            current: current, context: .occurrence(entry.id))
          MusicDurationLabel(seconds: entry.track.duration)
        }
      }
      .padding(.vertical, 8).padding(.horizontal, 8)
      .background(current ? MusicUI.tint.opacity(0.12) : .clear, in: .rect(cornerRadius: 13))
      .contentShape(.rect)
    }
    .buttonStyle(MusicButtonStyle(radius: 13))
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

private struct DesktopQueue: View {
  let desktop: LinkedDesktop
  let store: PlayerStore
  let session: DesktopPlayback.Session

  @State private var entries: [DesktopPlayback.Entry] = []
  @State private var more = true
  @State private var failed = false

  var body: some View {
    List {
      Section(session.status == .playing ? "Playing on \(store.outputName)" : "Paused on \(store.outputName)") {
        row(session.current).accessibilityIdentifier("desktop-current")
      }
      if !session.upNext.isEmpty || session.hasMore {
        Section("Up next") {
          ForEach((entries.isEmpty ? session.upNext : entries).enumerated(), id: \.element.id) { index, item in
            Button {
              guard desktop.remote.session?.revision == session.revision,
                desktop.remote.session?.sessionId == session.sessionId else { return }
              desktop.send(.playEntry, player: store, entry: item.id)
            } label: { row(item) }
              .buttonStyle(.plain)
              .disabled(store.outputBusy || desktop.access?.song(item) == nil)
              .accessibilityIdentifier("desktop-next-\(index)")
          }
          if session.hasMore && more {
            if failed {
              Button("Try loading more songs again") { failed = false }
            } else {
              MusicSkeleton(radius: 6).frame(height: 42)
                .task(id: entries.count) { await loadMore() }
            }
          }
        }
      }
    }
    .scrollContentBackground(.hidden)
    .background(MusicUI.canvas)
  }

  private func loadMore() async {
    let offset = entries.count
    do {
      let page = try await desktop.page(after: offset, session: session)
      guard !Task.isCancelled, offset == entries.count else { return }
      let ids = Set(page.upNext.map(\.id))
      guard !entries.contains(where: { ids.contains($0.id) }),
        offset != 0 || page.upNext.starts(with: session.upNext) else { throw TransferError.changed }
      more = page.hasMore
      entries += page.upNext
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }

  private func row(_ entry: DesktopPlayback.Entry) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: entry.title).font(.body.weight(.medium)).lineLimit(2)
        if let artist = entry.artist, !artist.isEmpty {
          Text(verbatim: artist).font(.subheadline).foregroundStyle(.secondary)
        }
      }
      Spacer()
      if let duration = entry.durationMs {
        Text(musicTimeText(Double(duration) / 1000) ?? "").font(.caption.monospacedDigit())
          .foregroundStyle(.secondary)
      }
    }
    .frame(minHeight: 44).contentShape(.rect)
    .accessibilityElement(children: .combine)
  }
}
