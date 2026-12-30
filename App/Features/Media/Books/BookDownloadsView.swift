import SwiftUI

#if DEBUG
  #Preview("Books — saved PDF and audiobook") {
    @Previewable @State var downloads: BookDownloads?
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    let storage = LibraryStorage()
    let store = PlayerStore(
      storage: storage, vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    let items = [
      LibraryMedia(id: "coast", title: "On distant shores", kind: .book,
        format: "pdf", authors: ["A. Rowan"], libraryID: "demo"),
      LibraryMedia(id: "sound", title: "A field recording", kind: .audioBook,
        duration: 18, imageTag: "portrait", format: "wav", libraryID: "demo"),
    ]
    NavigationStack {
      if let downloads {
        BookDownloadsView(store: store, downloads: downloads, artwork: MediaArtwork(service: catalog))
      }
    }.tint(AppColor.tint).task {
      guard downloads == nil else { return }
      let account = String(repeating: "a", count: 64)
      let access = CatalogSnapshotAccess(
        storage: storage, account: account, lease: await storage.lease(account: account))
      try? await storage.saveMediaPosition(1, item: "coast", library: "demo", pageCount: 3, access: access)
      try? await storage.saveMediaPosition(6, item: "sound", library: "demo", audiobook: true, access: access)
      downloads = BookDownloads(
        saved: items.map { DownloadedBook(item: $0, bytes: 123_000, saved: .distantPast) },
        access: access, service: catalog)
    }
  }
#endif

struct BookDownloadButton: View {
  let item: LibraryMedia
  let space: MediaSpace
  @State private var removing: LibraryMedia?
  @State private var failure: String?

  var body: some View {
    if let downloads = space.bookDownloads {
      Group {
        if downloads.contains(item) {
          Button("Remove download", systemImage: "checkmark.circle.fill") { removing = item }
            .accessibilityIdentifier("book-download-remove")
            .disabled(downloads.removing.contains(.init(item)))
        } else if downloads.canSave(item) {
          switch downloads.phase(for: item) {
          case .queued, .downloading:
            Button("Cancel download", systemImage: "stop.circle") { downloads.cancel(item) }
              .accessibilityIdentifier("book-download-cancel")
          case .failed(let reason):
            Button("Download interrupted", systemImage: "exclamationmark.circle") { failure = reason }
              .accessibilityIdentifier("book-download-failed")
          case nil:
            Button("Download for offline", systemImage: AppSymbol.downloads) { downloads.add(item) }
              .accessibilityIdentifier("book-download")
          }
        }
      }
      .modifier(BookRemoval(downloads: downloads, selection: $removing))
      .alert(
        "Download interrupted", isPresented: Binding(
          get: { failure != nil }, set: { if !$0 { failure = nil } }), presenting: failure
      ) { _ in
        Button("Retry") { downloads.add(item) }
        Button("Cancel", role: .cancel) { downloads.cancel(item) }
      } message: { reason in
        Text(reason)
      }
    }
  }
}

struct BookDownloadsView: View {
  let store: PlayerStore
  let downloads: BookDownloads
  @State private var space: MediaSpace
  @State private var artwork: MediaArtwork
  @State private var places: DownloadedBookPlaces?
  @State private var search = ""
  @State private var selection: LibraryMedia?
  @State private var removing: LibraryMedia?

  init(
    store: PlayerStore, downloads: BookDownloads,
    space: MediaSpace? = nil, artwork: MediaArtwork? = nil
  ) {
    self.store = store
    self.downloads = downloads
    let catalog = OfflineBooksCatalog(downloads: downloads)
    _space = State(initialValue: space ?? MediaSpace(
      section: .books, service: catalog, access: downloads.access, bookDownloads: downloads))
    _artwork = State(initialValue: artwork ?? MediaArtwork(service: catalog, access: downloads.access))
  }

  var body: some View {
    let ids = Set(downloads.saved.map(\.id).filter { $0.library != space.selected?.id })
    List {
      let matches = downloads.saved.filter { self.matches($0.item) }
      let requests = downloads.requests.filter { self.matches($0.item) }
      if !requests.isEmpty {
        Section("In progress") {
          ForEach(requests) { request in
            HStack(spacing: AppSpacing.group) {
              VStack(alignment: .leading, spacing: AppSpacing.detail) {
                Text(request.item.title).font(AppType.section)
                Text(status(request.phase)).font(AppType.secondary).foregroundStyle(AppColor.supporting)
              }
              Spacer()
              if case .failed = request.phase {
                Button { downloads.add(request.item) } label: {
                  PageActionLabel(title: "Retry", symbol: "arrow.clockwise")
                }
              }
              Button { downloads.cancel(request.item) } label: {
                PageActionLabel(title: "Cancel download", symbol: "xmark.circle")
              }
            }
            .buttonStyle(.borderless)
          }
        }.themeRow()
      }
      if !matches.isEmpty {
        let bytes = matches.reduce(Int64(0)) { $0 + $1.bytes }
        let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        Section("On this device · \(size)") {
          ForEach(matches) { book in
            let item = book.item
            let place = item.libraryID == space.selected?.id
              ? space.localPlace(for: item) : places?.place(for: book, access: downloads.access)
            Button { selection = item } label: {
              MediaTile(
                item: item, space: space, layout: .list, artwork: artwork,
                position: place?.position, bookProgress: item.kind == .book ? place?.bookProgress : nil
              ).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("book-download-" + item.id)
            .swipeActions(allowsFullSwipe: false) { removeAction(item).removalSwipeStyle() }
            .contextMenu { removeAction(item) }
          }
        }.themeRow()
      } else if requests.isEmpty {
        if search.isEmpty {
          ContentUnavailableView {
            Label("No downloads yet", systemImage: AppSymbol.downloads)
          } description: {
            if store.isOffline {
              Text("Reconnect to your server to download books and audiobooks.")
            } else {
              Text("Open a book or audiobook and tap Download for offline.")
            }
          }.listRowBackground(Color.clear)
        } else {
          ContentUnavailableView.search(text: search)
        }
      }
    }
    .task(id: selection == nil ? ids : nil) {
      guard selection == nil else { return }
      guard !ids.isEmpty else { places = nil; return }
      let saved = await DownloadedBookPlaces(ids, access: downloads.access, cached: places)
      if !Task.isCancelled { places = saved }
    }
    .id(downloads.access.lease)
    .themeListCanvas()
    .navigationTitle("Downloads")
    .pageHeader()
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        NavigationLink { DownloadedBookBookmarks(downloads: downloads) } label: {
          Label("Bookmarks", systemImage: "bookmark")
        }.accessibilityIdentifier("downloaded-book-bookmarks")
      }
    }
    .searchable(text: $search, prompt: "Find a book or author")
    .modifier(BookRemoval(downloads: downloads, selection: $removing))
    .navigationDestination(item: $selection) { item in
      if item.libraryID == space.selected?.id {
        BookDetail(item: item, artwork: artwork, store: store, space: space)
      } else {
        DownloadedBookDestination(item: item, store: store, downloads: downloads, artwork: artwork)
      }
    }
  }

  private func matches(_ item: LibraryMedia) -> Bool {
    search.isEmpty || item.title.localizedStandardContains(search)
      || item.subtitle.localizedStandardContains(search)
  }

  private func status(_ phase: BookDownloads.Request.Phase) -> String {
    switch phase {
    case .downloading: "Downloading…"
    case .queued: "Queued for download"
    case .failed(let message): message
    }
  }

  private func removeAction(_ item: LibraryMedia) -> some View {
    Button("Remove download", systemImage: "trash", role: .destructive) { removing = item }
  }
}

private struct DownloadedBookDestination: View {
  let item: LibraryMedia
  let store: PlayerStore
  let downloads: BookDownloads
  let artwork: MediaArtwork
  @State private var local: MediaSpace?
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Group {
      if let local {
        BookDetail(item: item, artwork: artwork, store: store, space: local)
          .modifier(MediaNotice(space: local))
      } else {
        ProgressView()
      }
    }
    .task(id: item.id) {
      guard local == nil else { return }
      let space = MediaSpace(
        section: .books, service: OfflineBooksCatalog(downloads: downloads),
        access: downloads.access, bookDownloads: downloads)
      await space.open()
      guard let root = space.libraries.first(where: { $0.id == item.libraryID }) else { return }
      space.select(root)
      if !Task.isCancelled { local = space }
    }
    .onChange(of: downloads.contains(item), initial: true) {
      if !downloads.contains(item) { dismiss() }
    }
  }
}

private struct BookRemoval: ViewModifier {
  let downloads: BookDownloads
  @Binding var selection: LibraryMedia?
  @State private var removalFailed = false

  func body(content: Content) -> some View {
    content
      .alert(
        "Remove download?", isPresented: Binding(
          get: { selection != nil }, set: { if !$0 { selection = nil } }), presenting: selection
      ) { item in
        Button("Remove", role: .destructive) {
          Task {
            do { try await downloads.remove(item) } catch { removalFailed = true }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: { item in
        Text("“\(item.title)” stays on Jellyfin. Your place is saved.")
      }
      .alert("Couldn’t remove this download.", isPresented: $removalFailed) {}
  }
}
