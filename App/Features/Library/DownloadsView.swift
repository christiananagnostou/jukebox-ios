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
    }.font(AppType.secondary).foregroundStyle(AppColor.supporting)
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

  var body: some View { MusicCommands(items: commands) }

  var commands: [MusicCommand] {
    guard let downloads = store.downloads, downloads.canDownload else { return [] }
    let origin = selection.origin
    let id = DownloadCollection.ID(library: origin.library, kind: kind, item: itemID)
    func current() -> Bool {
      isCurrent() && store.downloads === downloads && downloads.canDownload
        && store.playbackOrigin(library: origin.library) == origin
    }
    switch downloads.activity[id] {
    case .ready:
      return [MusicCommand("Downloaded", systemImage: "checkmark.circle.fill", disabled: true) {}]
    case .queued, .downloading:
      return [MusicCommand("Pause download", systemImage: "pause.circle") {
        if current() { downloads.pause(id) }
      }]
    case .failed, .paused:
      return [MusicCommand("Resume download", systemImage: AppSymbol.downloads) {
        if current() { downloads.resume(id) }
      }]
    case .removing:
      return [MusicCommand("Removing download…", systemImage: "trash", disabled: true) {}]
    case nil:
      let confirm = selection.items.count > 50
      let label = kind == .song ? "Download for offline" : "Download \(kind.rawValue)"
      let command = MusicCommand(
        confirm ? "Download \(selection.items.count.formatted()) songs" : label,
        systemImage: AppSymbol.downloads, id: "download-" + kind.rawValue
      ) {
        guard current(), downloads.activity[id] == nil else { return }
        store.download(selection, kind: kind, id: itemID, title: title)
      }
      return confirm ? [MusicCommand(label, systemImage: AppSymbol.downloads, children: [command])] : [command]
    }
  }
}

extension DownloadAction {
  init(store: PlayerStore, song: MusicItem, origin: PlaybackOrigin, isCurrent: @escaping () -> Bool)
  {
    self.init(
      store: store, selection: PlaybackSelection(items: [song], origin: origin),
      kind: .song, itemID: song.id, title: song.title, isCurrent: isCurrent)
  }
}

struct DownloadsView: View {
  let store: PlayerStore
  let downloads: MusicDownloads
  @State private var removing: DownloadCollection?
  @State private var search = ""

  private var offlineBooks: BookDownloads? {
    guard store.isOffline, store.downloads === downloads, let books = store.bookDownloads,
      !books.saved.isEmpty else { return nil }
    return books
  }

  var body: some View {
    if store.isOffline && downloads.collections.isEmpty && offlineBooks == nil {
      ScrollView {
        VStack(spacing: AppSpacing.compact) {
          VStack(spacing: 0) {
            connectionStatus
            Divider()
          }.pagePadding()
          HomeGuide(.offline, mode: .music)
        }
      }
      .navigationTitle("Downloads").pageHeader().themeCanvas()
    } else if downloads.collections.isEmpty {
      inventory
    } else {
      inventory.searchable(text: $search, prompt: "Search downloads")
    }
  }

  private var connectionStatus: some View {
    HStack(spacing: AppSpacing.compact) {
      Label("Offline", systemImage: "wifi.slash").foregroundStyle(AppColor.supporting)
      Spacer(minLength: 0)
      Button(action: reconnect) {
        Text(store.busy ? "Connecting…" : "Reconnect")
          .fontWeight(.semibold)
          .frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .disabled(store.busy).buttonStyle(.borderless)
    }
    .font(.callout)
    .frame(minHeight: AppSize.target + AppSpacing.inset)
  }

  private func reconnect() {
    Task {
      guard store.downloads === downloads, store.isOffline, let account = store.active else { return }
      await store.activate(account)
    }
  }

  private var inventory: some View {
    List {
      if store.isOffline {
        Section {
          connectionStatus
          if let books = offlineBooks {
            NavigationLink {
              BookDownloadsView(store: store, downloads: books)
            } label: {
              Label("Books and audiobooks", systemImage: "books.vertical")
            }.accessibilityIdentifier("offline-books")
          }
        }.themeRow()
      }
      if downloads.collections.isEmpty {
        if offlineBooks == nil {
          ContentUnavailableView {
            Label("No downloads yet", systemImage: AppSymbol.downloads)
          } description: {
            Text("Choose Download on a song, album or playlist. For books and audiobooks, open Downloads in Books.")
          }.listRowBackground(Color.clear)
        }
      } else if let browser = store.browser, browser.libraries.isEmpty {
        if let error = browser.libraryError {
          RetryNotice(message: error) { Task { try? await browser.prepareSavedQueueLibraries() } }
        } else {
          ProgressView("Opening downloaded music…")
            .task { try? await browser.prepareSavedQueueLibraries() }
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
            if store.isOffline && downloads.songCount == 0 {
              Text("No songs are ready yet. Reconnect to resume your downloads.")
                .font(AppType.primary).foregroundStyle(AppColor.supporting)
            } else {
              Text(summary).font(AppType.primary).changingCount(downloads.songCount)
                .foregroundStyle(AppColor.supporting)
            }
          }.listRowBackground(Color.clear)
          section("Playlists", groups: matches.filter { $0.id.kind == .playlist })
          section("Albums", groups: matches.filter { $0.id.kind == .album })
          section("Songs", groups: matches.filter { $0.id.kind == .song })
        }
      }
    }
    .themeListCanvas()
    .navigationTitle(store.isOffline ? "Downloads" : "Music downloads")
    .pageHeader()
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
      }.themeRow()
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
        .frame(width: AppSize.largeControl, height: AppSize.largeControl)
      }
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text(group.title).font(AppType.section).lineLimit(2)
        DownloadStatus(
          activity: downloads.activity[group.id], saved: downloads.completed[group.id, default: 0],
          total: group.tracks.count, subtitle: subtitle(group), detailed: true
        ).font(AppType.primary).foregroundStyle(AppColor.supporting).lineLimit(2)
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
          PageActionLabel(title: "Pause download", symbol: "pause.circle")
        }.buttonStyle(.borderless)
      case .paused, .failed:
        Button {
          downloads.resume(group.id)
        } label: {
          PageActionLabel(title: "Resume download", symbol: AppSymbol.downloads)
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
          .listRowSeparator(.hidden).listRowBackground(Color.clear)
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
              .frame(width: AppSize.recentAlbumCover, height: AppSize.recentAlbumCover)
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
      }.listRowBackground(Color.clear)
    }
    .themeListCanvas()
    .listStyle(.plain).navigationTitle(group.title).pageHeader()
    .searchable(text: $query, prompt: "Find a song or artist")
  }
}

#if DEBUG
  #Preview("Offline launch — saved account without downloads") {
    @Previewable @State var store: PlayerStore?
    Group {
      if let store { AppRoot(store: store, fixture: .preview()) } else { ProgressView() }
    }
    .task {
      guard store == nil, let server = try? ServerAddress("https://fixture.invalid") else { return }
      let listener = Connection(server: server, userID: "reader", username: "Demo listener")
      let vault = MemoryVault()
      let storage = LibraryStorage()
      try? await storage.saveConnections([listener])
      await vault.write("invented", account: listener.id)
      let model = PlayerStore(
        storage: storage, vault: vault, driver: NativePlayer(muted: true, tailsEnabled: false),
        deviceID: "preview", factory: { _, _ in OfflineCatalog([]) })
      await model.bootstrap()
      store = model
    }
  }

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
          .modifier(PlaybackInset(player: MiniPlayer(store: store, compact: .constant(false), hide: {}).standalone))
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
