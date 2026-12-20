import SwiftUI

#if DEBUG
  #Preview("Library playlists — varied titles and missing counts") {
    PlaylistGrid(layout: .grid) {
      PlaylistPlaceholder(layout: .grid)
      PlaylistLabel(title: "A long walk through the forest after midnight", count: nil, layout: .grid) {
        CoverArt(data: nil, demo: true)
      }
    }.background(AppColor.canvas)
  }
#endif

struct PlaylistLibraryView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let scope: UUID
  @Binding var position: MusicPlaylist.ID?
  let insets: EdgeInsets
  let open: (MusicPlaylist) -> Void

  var body: some View {
    let index = browser.playlistIndex
    Group {
      if let message = browser.libraryError, browser.authorizedLibrary == nil {
        RetryNotice(message: message) { Task { await browser.loadLibraries() } }.pagePadding()
      } else if !browser.awaitingMusicLibrary && browser.libraries.isEmpty {
        MusicEmptyState(
          title: "No music libraries", systemImage: "music.note",
          message: "Check Music library access for this account in Jellyfin.")
      } else if let lists = index.items, browser.scope == scope, browser.authorizedLibrary != nil {
        ScrollView {
          PlaylistGrid(layout: store.catalogLayout) {
            ForEach(lists) { playlist in
              Button {
                open(playlist)
              } label: {
                PlaylistLabel(
                  title: playlist.title, count: playlist.countLabel, layout: store.catalogLayout
                ) {
                  PlaylistCover(
                    store: store, playlist: playlist, library: browser.authorizedLibrary)
                }
              }.buttonStyle(MusicButtonStyle()).accessibilityLabel(playlist.title)
                .accessibilityValue(playlist.countLabel ?? "")
                .accessibilityIdentifier("playlist-" + playlist.id)
            }
          }
          if let message = index.error { retry(message).pagePadding() }
          if lists.isEmpty && index.error == nil {
            MusicEmptyState(
              title: "No playlists", systemImage: "music.note.list",
              message: "Your Jellyfin music playlists appear here.")
          }
        }
        .scrollPosition(id: $position, anchor: .top)
        .accessibilityIdentifier("playlist-collection")
      } else if let message = index.error {
        retry(message).pagePadding()
      } else if index.restoring {
        Color.clear
      } else {
        ScrollView {
          PlaylistGrid(layout: store.catalogLayout) {
            ForEach(0..<6) { _ in PlaylistPlaceholder(layout: store.catalogLayout) }
          }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Loading playlists")
        .accessibilityIdentifier("playlist-index-loading")
      }
    }
    .contentMargins(.top, insets.top).contentMargins(.bottom, insets.bottom)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .revealAfterLoading(
      waiting: index.items == nil && !index.restoring && index.error == nil,
      populated: index.items?.isEmpty == false)
    .background(AppColor.canvas)
    .task(id: browser.authorizedLibrary) { await browser.loadPlaylistIndex(scope: scope) }
    .refreshable { await browser.loadPlaylistIndex(scope: scope, refresh: true) }
  }
  private func retry(_ message: String) -> some View {
    RetryNotice(message: message) {
      Task { await browser.loadPlaylistIndex(scope: scope, refresh: true) }
    }
  }
}

private struct PlaylistGrid<Cells: View>: View {
  let layout: CatalogLayout
  @ViewBuilder let cells: () -> Cells
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let singleColumn = layout == .list || typeSize.isAccessibilitySize
    LazyVGrid(
      columns: [GridItem(singleColumn ? .flexible() : .adaptive(minimum: 140), spacing: AppSpacing.group)],
      alignment: .leading, spacing: layout == .grid ? AppSpacing.block : AppSpacing.detail,
      content: cells
    ).scrollTargetLayout().pagePadding().padding(.vertical, AppSpacing.compact)
  }
}

private struct PlaylistPlaceholder: View {
  let layout: CatalogLayout
  var body: some View {
    PlaylistLabel(title: "Playlist name", count: "Song count", layout: layout) {
      Skeleton(radius: AppRadius.artwork).aspectRatio(1, contentMode: .fit)
    }.redacted(reason: .placeholder)
  }
}

private func playlistSongCount(_ count: Int) -> String {
  count == 1 ? "1 song" : "\(count.formatted()) songs"
}

extension MusicPlaylist {
  var countLabel: String? { songCount.map(playlistSongCount) }
}

struct PlaylistCover: View {
  let store: PlayerStore
  let playlist: MusicPlaylist
  let library: String?
  var body: some View {
    Group {
      if let item = playlist.artworkItem {
        CatalogCover(store: store, item: item, origin: store.playbackOrigin(library: library))
      } else {
        CoverArt(data: nil, demo: false, fallbackTitle: playlist.title)
      }
    }.accessibilityHidden(true)
  }
}

private struct PlaylistLabel<Cover: View>: View {
  let title: String
  let count: String?
  let layout: CatalogLayout
  @ViewBuilder let cover: () -> Cover

  var body: some View {
    if layout == .grid {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        cover()
        labels.lineLimit(1, reservesSpace: true)
      }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
    } else {
      HStack(spacing: AppSpacing.group) {
        cover().frame(width: 56, height: 56)
        labels
        Spacer(minLength: AppSpacing.detail)
        Image(systemName: "chevron.forward").font(AppType.notice).foregroundStyle(.tertiary)
      }.frame(minHeight: 68).contentShape(.rect)
    }
  }
  private var labels: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(title).font(AppType.primary.weight(.semibold)).foregroundStyle(.primary)
      if layout == .grid || count != nil {
        Text(count ?? " ").font(AppType.secondary).foregroundStyle(.secondary)
      }
    }
  }
}

struct PlaylistDetailView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let scope: UUID
  let playlist: MusicPlaylist
  let canvas: CGRect
  let openCopy: (MusicPlaylist) -> Void
  @State private var uncachedContents: PlaylistContents?
  @State private var failure: String?
  @Environment(\.playlistPicker) private var playlistPicker
  private enum ActionSheet: Identifiable {
    case edit, copy
    var id: Self { self }
  }
  @State private var actionSheet: ActionSheet?
  @State private var createdCopyID: String?
  @State private var copyOutsideIndex = false
  @Environment(\.dismiss) private var dismiss
  private var current: MusicPlaylist {
    browser.playlistIndex.items?.first { $0.id == playlist.id } ?? playlist
  }
  var body: some View {
    let contents = browser.cachedPlaylistContents(playlist, scope: scope) ?? uncachedContents
    let available =
      browser.scope == scope && browser.metadataIsCurrent
      && browser.playlistIndex.permitsOpening(playlist.id)
    let selection = available ? contents.flatMap { store.playbackSelection($0) } : nil
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      List {
        if available {
          header(
            selection: selection, count: contents?.rows.count,
            waiting: contents == nil && failure == nil
          )
          .background {
            if let item = current.artworkItem {
              MusicArtworkBackdrop(
                store: store, item: item,
                origin: store.playbackOrigin(library: browser.authorizedLibrary),
                startPoint: UnitPoint(x: 0.5, y: 0.25))
            }
          }
          .listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
          if let contents, let selection {
            ForEach(contents.rows) { row in
              trackRow(
                contents.tracks[row.index], row: row, count: contents.rows.count,
                selection: selection)
            }.modifier(PlaylistSongInsets())
          } else if contents?.tracks.isEmpty == true {
            MusicEmptyState(
              title: "No songs in this library", systemImage: "music.note",
              message: "Add songs from the playlist editor."
            ).listRowSeparator(.hidden)
          } else if contents == nil && failure == nil {
            MusicLoadingRows(
              label: "Loading songs", count: min(5, max(1, current.songCount ?? 5))
            ).modifier(PlaylistSongInsets())
              .accessibilityIdentifier("playlist-detail-loading")
          } else if failure == nil {
            Text("These songs are unavailable for playback.").modifier(PlaylistSongInsets())
          }
          if let failure {
            RetryNotice(message: failure) { Task { await load(refresh: true) } }
              .listRowSeparator(.hidden)
          }
        } else {
          Text("This playlist is no longer available.").listRowSeparator(.hidden)
        }
      }.listStyle(.plain).listRowSpacing(0).scrollContentBackground(.hidden)
        .safeAreaPadding(.top, insets.top)
        .contentMargins(.bottom, insets.bottom + AppSpacing.block, for: .scrollContent)
        .contentMargins(.bottom, insets.bottom, for: .scrollIndicators)
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .accessibilityIdentifier("playlist-detail-songs")
    }.background(AppColor.canvas)
      .navigationTitle(current.title).navigationBarTitleDisplayMode(.inline)
      .task(id: browser.playlistIndex.revision) { await load() }
      .refreshable { await load(refresh: true) }
      .sheet(item: $actionSheet, onDismiss: openCreatedCopy) { action in
        switch action {
        case .edit:
          PlaylistEditorView(
            store: store, browser: browser, scope: scope, playlist: current,
            deleted: {
              actionSheet = nil
              dismiss()
            }, copied: showCopy)
        case .copy:
          NavigationStack {
            PlaylistCreateForm(browser: browser, scope: scope, copying: current, created: showCopy)
          }.presentationDragIndicator(.visible)
        }
      }
      .alert("Copy created", isPresented: $copyOutsideIndex) {
        Button("Done", role: .cancel) {}
      } message: {
        Text("Refresh Playlists to open the new copy.")
      }
  }
  private func showCopy(_ id: String) {
    guard browser.scope == scope, browser.metadataIsCurrent else { return }
    createdCopyID = id
    actionSheet = nil
  }
  private func openCreatedCopy() {
    guard let id = createdCopyID else { return }
    createdCopyID = nil
    guard browser.scope == scope, browser.metadataIsCurrent else { return }
    if let copy = browser.playlistIndex.items?.first(where: { $0.id == id }) {
      openCopy(copy)
    } else {
      copyOutsideIndex = true
    }
  }
  private func header(selection: PlaybackSelection?, count: Int?, waiting: Bool) -> some View {
    VStack(spacing: AppSpacing.group) {
      PlaylistCover(store: store, playlist: current, library: browser.authorizedLibrary)
        .frame(width: 168, height: 168)
      MusicHeroTitle(text: current.title).multilineTextAlignment(.center).accessibilityIdentifier(
        "playlist-heading")
      let library = browser.libraries.first { $0.id == browser.authorizedLibrary }?.title
      let subtitle = [(count ?? current.songCount).map(playlistSongCount), library]
        .compactMap { $0 }.joined(separator: " · ")
      if !subtitle.isEmpty {
        DownloadCaption(
          store: store, selection: selection, kind: .playlist, itemID: current.id, subtitle: subtitle)
      }
      HStack(spacing: AppSpacing.group) {
        if selection != nil || waiting {
          PlaylistPlaybackButton(store: store, selection: selection)
          Button {
            if let selection { store.shuffleSelection(selection) }
          } label: {
            Image(systemName: "shuffle").frame(width: AppSize.target, height: AppSize.target)
          }
          .disabled(selection == nil).accessibilityHidden(waiting).accessibilityLabel(
            "Shuffle playlist")
        }
        Menu {
          if let selection {
            DownloadAction(
              store: store, selection: selection, kind: .playlist, itemID: current.id,
              title: current.title)
          }
          Button("Edit playlist", systemImage: "pencil") { actionSheet = .edit }
            .accessibilityIdentifier("playlist-edit")
          Button("Make an editable copy", systemImage: "plus.square.on.square") {
            actionSheet = .copy
          }
          .accessibilityIdentifier("playlist-copy")
        } label: {
          Image(systemName: "ellipsis.circle").frame(
            minWidth: AppSize.target, minHeight: AppSize.target)
        }
        .accessibilityLabel("Playlist actions").accessibilityIdentifier("playlist-actions")
      }.buttonStyle(MusicButtonStyle())
    }.pagePadding().padding(.vertical, AppSpacing.block).frame(maxWidth: .infinity)
  }
  private func load(refresh: Bool = false) async {
    guard browser.playlistIndex.permitsOpening(playlist.id) else { return }
    failure = nil
    do {
      let contents = try await browser.playlistContents(playlist, scope: scope, refresh: refresh)
      try Task.checkCancellation()
      uncachedContents =
        contents.tracks.count > PlaylistDetailCache.occurrenceLimit ? contents : nil
      failure = nil
    } catch {
      guard !Task.isCancelled, !(error is CancellationError) else { return }
      if error as? ClientError == .forbidden || error as? ClientError == .unauthorized {
        uncachedContents = nil
      }
      failure =
        (error as? ClientError)?.localizedDescription ?? "Couldn’t load the songs. Try again."
    }
  }

  private func trackRow(
    _ track: MusicItem, row: PlaylistContents.Row, count: Int, selection: PlaybackSelection
  ) -> some View {
    Button {
      store.playSelection(selection, startAt: row.index)
    } label: {
      PlaylistSongLayout {
        CatalogCover(store: store, item: track, origin: selection.origin)
      } identity: {
        MusicIdentityLabel(title: track.title, subtitle: track.artist, context: .track(track.id))
      } duration: {
        MusicDurationLabel(seconds: track.duration)
      }
    }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Play " + track.title)
      .accessibilityValue("Track \(row.index + 1) of \(count), \(track.artist)")
      .accessibilityIdentifier("playlist-track-\(row.index + 1)")
      .contextMenu {
        DownloadAction(store: store, song: track, origin: selection.origin) {
          guard let source = selection.playlist else { return false }
          return browser.acceptsPlaylist(source)
        }
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
          store.enqueue(track, next: true, origin: selection.origin)
        }
        Button("Add to playlist", systemImage: "text.badge.plus") {
          guard let source = selection.playlist, browser.acceptsPlaylist(source) else { return }
          playlistPicker?.present([track], from: selection.origin, store: store)
        }
      }
  }
}

private struct PlaylistSongInsets: ViewModifier {
  @Environment(\.horizontalSizeClass) private var sizeClass
  func body(content: Content) -> some View {
    let inset = AppSpacing.pageInset(for: sizeClass)
    content.listRowSeparator(.hidden).listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
  }
}

private struct PlaylistPlaybackButton: View {
  let store: PlayerStore
  let selection: PlaybackSelection?
  var body: some View {
    let playing = selection.map { store.selectionIsCurrent($0) && store.playbackRequested } ?? false
    Button {
      if let selection { store.toggleSelection(selection) }
    } label: {
      PlaybackActionLabel(playing: playing)
        .opacity(selection == nil ? 0 : 1)
        .background(selection == nil ? AppColor.quiet : AppColor.tint, in: .capsule).foregroundStyle(
          AppColor.onTint
        )
        .revealAfterLoading(waiting: selection == nil, populated: selection != nil)
    }.buttonStyle(MusicButtonStyle()).accessibilityLabel(
      playing ? "Pause playlist" : "Play playlist"
    )
    .disabled(selection == nil).accessibilityHidden(selection == nil).accessibilityIdentifier(
      "playlist-play")
  }
}
