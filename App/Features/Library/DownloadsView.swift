import SwiftUI

extension MusicItem {
  fileprivate func matchesDownloadSearch(_ text: String) -> Bool {
    title.localizedStandardContains(text) || artist.localizedStandardContains(text)
  }
}

struct DownloadCaption: View {
  let store: PlayerStore
  let selection: PlaybackSelection?
  let kind: DownloadCollection.Kind
  let itemID: String
  let subtitle: String

  var body: some View {
    Group {
      if let selection, let downloads = store.downloads {
        let id = DownloadCollection.ID(library: selection.origin.library, kind: kind, item: itemID)
        DownloadStatus(
          activity: downloads.activity[id], saved: downloads.completed[id, default: 0],
          total: selection.items.count, subtitle: subtitle)
      } else {
        Text(subtitle)
      }
    }.font(AppType.secondary).foregroundStyle(.secondary)
  }
}

private struct DownloadStatus: View {
  let activity: MusicDownloads.Activity?
  let saved: Int
  let total: Int
  let subtitle: String
  var detailed = false

  private var status: (symbol: String, text: String)? {
    let progress = "\(saved) of \(total)"
    switch activity {
    case .queued: return ("clock", "Queued for download")
    case .downloading: return ("arrow.down.circle", "\(progress) downloaded")
    case .paused: return ("pause.circle", detailed ? "\(progress) · Paused" : "Download paused")
    case .failed(let reason):
      return ("exclamationmark.circle", detailed ? "\(progress) · \(reason)" : "Download interrupted")
    case .ready: return ("checkmark.circle.fill", subtitle)
    case .removing: return ("trash", "Removing…")
    case nil: return nil
    }
  }

  var body: some View {
    if let status {
      HStack(spacing: AppSpacing.detail) {
        Image(systemName: status.symbol).symbolSwap(status.symbol)
        Text(status.text).monospacedDigit()
          .modifier(FeedbackTransition(
            transition: activity == .downloading ? .numericText(value: Double(saved)) : .opacity,
            value: status.text))
      }.accessibilityElement(children: .ignore)
        .accessibilityLabel(activity == .ready ? "Downloaded. " + subtitle : status.text)
    } else {
      Text(subtitle)
    }
  }
}

struct DownloadAction: View {
  let store: PlayerStore
  let selection: PlaybackSelection
  let kind: DownloadCollection.Kind
  let itemID: String
  let title: String
  var isCurrent: () -> Bool = { true }

  init(
    store: PlayerStore, selection: PlaybackSelection, kind: DownloadCollection.Kind,
    itemID: String, title: String, isCurrent: @escaping () -> Bool = { true }
  ) {
    self.store = store
    self.selection = selection
    self.kind = kind
    self.itemID = itemID
    self.title = title
    self.isCurrent = isCurrent
  }

  init(store: PlayerStore, song: MusicItem, origin: PlaybackOrigin, isCurrent: @escaping () -> Bool)
  {
    self.init(
      store: store, selection: PlaybackSelection(items: [song], origin: origin),
      kind: .song, itemID: song.id, title: song.title, isCurrent: isCurrent)
  }

  var body: some View {
    if let downloads = store.downloads, downloads.canDownload {
      let id = DownloadCollection.ID(library: selection.origin.library, kind: kind, item: itemID)
      switch downloads.activity[id] {
      case .ready:
        Label("Downloaded", systemImage: "checkmark.circle.fill")
      case .queued, .downloading:
        Button("Pause download", systemImage: "pause.circle") {
          if isCurrent() { downloads.pause(id) }
        }
      case .failed, .paused:
        Button("Resume download", systemImage: "arrow.down.circle") {
          if isCurrent() { downloads.resume(id) }
        }
      case .removing:
        Text("Removing download…")
      case nil:
        if selection.items.count > 50 {
          Menu("Download \(kind.rawValue)", systemImage: "arrow.down.circle") {
            Button("Download \(selection.items.count.formatted()) songs", action: download)
          }
        } else {
          Button(kind == .song ? "Download for offline" : "Download \(kind.rawValue)",
            systemImage: "arrow.down.circle", action: download)
            .accessibilityIdentifier("download-" + kind.rawValue)
        }
      }
    }
  }

  private func download() {
    if isCurrent() { store.download(selection, kind: kind, id: itemID, title: title) }
  }
}

struct DownloadsView: View {
  let store: PlayerStore
  let downloads: MusicDownloads
  @State private var removing: DownloadCollection?
  @State private var search = ""

  var body: some View {
    List {
      if store.isOffline {
        Section {
          HStack {
            Label("Offline", systemImage: "wifi.slash").foregroundStyle(.secondary)
            Spacer()
            Button(store.busy ? "Connecting…" : "Reconnect") {
              if let account = store.active { Task { await store.activate(account) } }
            }.disabled(store.busy).buttonStyle(.borderless)
          }
          if let books = store.bookDownloads, !books.saved.isEmpty {
            NavigationLink {
              BookDownloadsView(store: store, downloads: books)
            } label: {
              Label("Books and audiobooks", systemImage: "books.vertical")
            }.accessibilityIdentifier("offline-books")
          }
        }
      }
      if downloads.collections.isEmpty {
        if !store.isOffline || store.bookDownloads?.saved.isEmpty != false {
          ContentUnavailableView {
            Label("No downloads yet", systemImage: "arrow.down.circle")
          } description: {
            Text(
              "Open the ••• menu on a song, album or playlist and choose Download to listen offline.")
          }.listRowBackground(Color.clear)
        }
      } else {
        let matches = downloads.collections.filter { group in
          search.isEmpty || group.title.localizedStandardContains(search)
            || group.tracks.contains { $0.matchesDownloadSearch(search) }
        }
        if matches.isEmpty {
          ContentUnavailableView.search(text: search)
        } else {
          Section {
            Text(summary).font(AppType.primary).changingCount(downloads.songCount)
              .foregroundStyle(.secondary)
          }.listRowBackground(Color.clear)
          section("Playlists", groups: matches.filter { $0.id.kind == .playlist })
          section("Albums", groups: matches.filter { $0.id.kind == .album })
          section("Songs", groups: matches.filter { $0.id.kind == .song })
        }
      }
    }
    .navigationTitle("Downloads")
    .navigationBarTitleDisplayMode(.inline)
    .searchable(text: $search, prompt: "Search downloads")
    .alert(
      "Remove download?",
      isPresented: Binding(
        get: { removing != nil }, set: { if !$0 { removing = nil } }),
      presenting: removing
    ) { group in
      Button("Remove", role: .destructive) { Task { await downloads.remove(group.id) } }
      Button("Cancel", role: .cancel) {}
    } message: { group in
      Text("“\(group.title)” stays on Jellyfin. Other downloads won’t change.")
    }
  }

  private var summary: String {
    let size = ByteCountFormatter.string(fromByteCount: downloads.bytes, countStyle: .file)
    let songs = downloads.songCount == 1 ? "1 song" : "\(downloads.songCount.formatted()) songs"
    return "\(songs) on this device · \(size)"
  }

  @ViewBuilder private func section(_ title: String, groups: [DownloadCollection]) -> some View {
    if !groups.isEmpty {
      Section(title) {
        ForEach(groups) { group in
          HStack(spacing: AppSpacing.compact) {
            if group.id.kind == .song {
              Button {
                store.playDownload(group.id, startAt: 0)
              } label: {
                row(group)
              }
              .buttonStyle(.plain)
              .disabled(downloads.completed[group.id] != 1)
              .accessibilityIdentifier("download-group-" + group.id.item)
            } else {
              NavigationLink {
                DownloadTracksView(
                  store: store, downloads: downloads, group: group,
                  query: group.title.localizedStandardContains(search) ? "" : search)
              } label: {
                row(group)
              }
              .accessibilityIdentifier("download-group-" + group.id.item)
            }
            controls(group)
          }
          .swipeActions(allowsFullSwipe: false) {
            removeAction(group).removalSwipeStyle()
          }
          .contextMenu {
            removeAction(group)
          }
        }
      }
    }
  }

  private func removeAction(_ group: DownloadCollection) -> some View {
    Button("Remove download", systemImage: "trash", role: .destructive) { removing = group }
  }

  private func row(_ group: DownloadCollection) -> some View {
    HStack(spacing: AppSpacing.group) {
      if let item = group.tracks.first {
        CatalogCover(
          store: store, item: item, origin: store.playbackOrigin(library: group.id.library)
        )
        .frame(width: 52, height: 52)
      }
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text(group.title).font(AppType.section).lineLimit(2)
        DownloadStatus(
          activity: downloads.activity[group.id], saved: downloads.completed[group.id, default: 0],
          total: group.tracks.count, subtitle: subtitle(group), detailed: true
        ).font(AppType.primary).foregroundStyle(.secondary).lineLimit(2)
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.contentShape(.rect)
  }

  private func subtitle(_ group: DownloadCollection) -> String {
    let count = group.tracks.count
    let songs = count == 1 ? "1 song" : "\(count.formatted()) songs"
    switch group.id.kind {
    case .song: return group.tracks.first?.artist ?? ""
    case .album:
      return [group.tracks.first?.artist, songs].compactMap { $0 }.joined(separator: " · ")
    case .playlist: return songs
    }
  }

  @ViewBuilder private func controls(_ group: DownloadCollection) -> some View {
    if downloads.canDownload {
      switch downloads.activity[group.id] {
      case .queued, .downloading:
        Button {
          downloads.pause(group.id)
        } label: {
          MusicUtilityLabel(title: "Pause download", symbol: "pause.circle")
        }.buttonStyle(.borderless)
      case .paused, .failed:
        Button {
          downloads.resume(group.id)
        } label: {
          MusicUtilityLabel(title: "Resume download", symbol: "arrow.down.circle")
        }.buttonStyle(.borderless)
      default: EmptyView()
      }
    }
  }
}

private struct DownloadTracksView: View {
  let store: PlayerStore
  let downloads: MusicDownloads
  let group: DownloadCollection
  @State var query = ""

  var body: some View {
    List {
      let tracks = group.tracks
      let library = group.id.library
      if query.isEmpty {
        HStack(spacing: AppSpacing.group) {
          Button {
            store.playDownload(group.id)
          } label: {
            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity, minHeight: 32)
          }.buttonStyle(.borderedProminent).foregroundStyle(AppColor.onTint)
          Button {
            store.playDownload(group.id, shuffled: true)
          } label: {
            Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity, minHeight: 32)
          }.buttonStyle(.bordered)
        }.disabled(downloads.completed[group.id, default: 0] == 0)
          .listRowSeparator(.hidden)
      }
      let indices =
        query.isEmpty
        ? Array(tracks.indices)
        : tracks.indices.filter { tracks[$0].matchesDownloadSearch(query) }
      if indices.isEmpty {
        ContentUnavailableView.search(text: query)
      }
      ForEach(indices, id: \.self) { index in
        let song = tracks[index]
        let playable = downloads.contains(song, library: library)
        Button {
          store.playDownload(group.id, startAt: index)
        } label: {
          HStack(spacing: AppSpacing.group) {
            CatalogCover(store: store, item: song, origin: store.playbackOrigin(library: library))
              .frame(width: 46, height: 46)
            MusicIdentityLabel(title: song.title, subtitle: song.artist)
            if playable {
              MusicDurationLabel(seconds: song.duration)
            } else {
              Image(systemName: "icloud").accessibilityLabel("Not downloaded")
            }
          }.contentShape(.rect)
        }.buttonStyle(.plain).disabled(!playable)
          .accessibilityIdentifier("download-track-\(index + 1)")
          .accessibilityValue("Track \(index + 1) of \(tracks.count)")
      }
    }
    .listStyle(.plain).navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
    .searchable(text: $query, prompt: "Find a song or artist")
  }
}

#if DEBUG
  #Preview("Downloads — progress, pause and completion") {
    @Previewable @State var saved = 8
    @Previewable @State var paused = false
    VStack(spacing: AppSpacing.block) {
      DownloadStatus(
        activity: saved == 12 ? .ready : paused ? .paused : .downloading,
        saved: saved, total: 12, subtitle: "12 songs", detailed: true)
      Stepper("Songs", value: $saved, in: 0...12)
      Toggle("Paused", isOn: $paused).tint(AppColor.switchOn)
    }.padding()
  }

  private extension DownloadsView {
    init(previewing group: DownloadCollection, store: PlayerStore, downloads: MusicDownloads) {
      self.init(store: store, downloads: downloads)
      _removing = State(initialValue: group)
    }
  }

  #Preview("Downloads — remove one song with the player paused") {
    @Previewable @State var directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    @Previewable @State var store: PlayerStore?
    NavigationStack {
      if let store, let downloads = store.downloads, let song = downloads.collections.first,
        downloads.activity[song.id] == .ready
      {
        DownloadsView(previewing: song, store: store, downloads: downloads)
          .modifier(PlaybackInset(player: MiniPlayer(store: store, dock: .constant(nil), hide: {})))
      }
    }
    .tint(AppColor.tint)
    .task {
      guard let storage = try? LibraryStorage(directory: directory) else { return }
      try? await FixtureCatalog.savePausedAlbum(in: storage)
      let model = PlayerStore(
        storage: storage, vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
      await model.enterFixture(
        service: FixtureCatalog(
          source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
      await model.browser?.loadLibraries()
      guard let song = model.current?.track,
        let selection = model.playbackSelection([song], library: "fixture-music")
      else { return }
      model.download(selection, kind: .song, id: song.id, title: song.title)
      store = model
    }
    .onDisappear { try? FileManager.default.removeItem(at: directory) }
  }
#endif
