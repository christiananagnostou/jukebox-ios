import SwiftUI

#if DEBUG
  #Preview("Books — library-wide bookmarks") {
    let catalog = FixtureCatalog(source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    let library = MediaLibrary(id: "demo", title: "Books", section: .books)
    let other = MediaLibrary(id: "other", title: "Reference", section: .books)
    let first = LibraryMedia(id: "coast", title: "On distant shores", kind: .book,
      imageTag: "wide", format: "pdf", authors: ["A. Rowan"], libraryID: library.id)
    let second = LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book,
      format: "epub", libraryID: other.id)
    var guide = BookGuide()
    let _ = guide.update(count: 40, chapters: [.init(page: 0, title: "The crossing"),
      .init(page: 12, title: "The sea wall")])
    let _ = guide.toggle(3)
    let _ = guide.toggle(17)
    var otherGuide = BookGuide()
    let _ = otherGuide.update(count: 12, chapters: [.init(page: 0, title: "The lower meadow")])
    let _ = otherGuide.toggle(5)
    ScrollView {
      LibraryBookmarkRows(groups: [
        .init(item: first, library: library, guide: guide),
        .init(item: second, library: other, guide: otherGuide),
      ], artwork: MediaArtwork(service: catalog), choose: { _ in })
    }.pageScrollEdges().tint(AppColor.tint)
  }
#endif

struct LibraryBookmarkSelection: Hashable {
  let item: LibraryMedia
  let page: Int
}

struct BookLibraryBookmarks: View {
  let space: MediaSpace
  let artwork: MediaArtwork
  let refresh: UUID
  let choose: (LibraryBookmarkSelection) -> Void
  @State private var retry = UUID()
  @State private var loaded: Scope?
  @State private var state = LoadState.loading

  private struct Scope: Equatable {
    let account: String?
    let lease: UUID?
    let libraries: [MediaLibrary]
    let downloads: Set<DownloadedBook.ID>?
    let refresh: UUID
    let retry: UUID
  }
  private enum LoadState {
    case loading, ready([LibraryBookBookmarks]), failed
  }
  private var scope: Scope {
    Scope(account: space.access?.account, lease: space.access?.lease,
      libraries: space.libraries, downloads: space.offlineBooks ? Set(space.bookDownloads?.saved.map(\.id) ?? []) : nil,
      refresh: refresh, retry: retry)
  }

  var body: some View {
    Group {
      if loaded != scope {
        placeholder
      } else {
        switch state {
        case .loading: placeholder
        case .ready(let groups) where groups.isEmpty:
          ContentUnavailableView("No bookmarks yet", systemImage: "bookmark",
            description: Text("Bookmark a page while reading to find it here."))
        case .ready(let groups):
          LibraryBookmarkRows(groups: groups, artwork: artwork, choose: choose)
        case .failed:
          ContentUnavailableView {
            Label("Couldn’t load bookmarks", systemImage: "bookmark.slash")
          } description: {
            Text("Refresh your book libraries and try again.")
          } actions: {
            Button("Retry") {
              Task { await space.open(refresh: true); retry = UUID() }
            }
          }
        }
      }
    }
    .task(id: scope) { [scope] in await load(scope) }
  }

  private var placeholder: some View {
    VStack(spacing: AppSpacing.block) {
      ForEach(0..<3) { _ in Skeleton().frame(height: AppSize.target) }
    }.pagePadding().accessibilityLabel("Loading bookmarks")
  }

  private func load(_ target: Scope) async {
    loaded = target
    state = .loading
    guard let access = space.access else { state = .failed; return }
    do {
      let groups = try await LibraryBookBookmarks.load(libraries: target.libraries, from: space.service,
        access: access)
      guard !Task.isCancelled, target == scope else { return }
      state = .ready(groups)
    } catch {
      guard !Task.isCancelled, target == scope else { return }
      state = .failed
    }
  }
}

private struct LibraryBookmarkRows: View {
  let groups: [LibraryBookBookmarks]
  let artwork: MediaArtwork
  let choose: (LibraryBookmarkSelection) -> Void

  var body: some View {
    LazyVStack(alignment: .leading, spacing: AppSpacing.section) {
      ForEach(groups) { group in
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          HStack(spacing: AppSpacing.group) {
            MediaCover(item: group.item, artwork: artwork, aspect: MediaSection.books.aspect,
              allowsDocumentFallback: false).frame(width: MediaSection.books.rowCoverWidth)
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              Text(group.item.title).font(AppType.section).accessibilityAddTraits(.isHeader)
              if !group.item.subtitle.isEmpty {
                Text(group.item.subtitle).font(AppType.secondary).foregroundStyle(.secondary)
              }
              Text(group.library.title).font(AppType.secondary).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
          }
          BookGuideRows(chapters: group.guide.bookmarks,
            identifierPrefix: "library-bookmark-\(group.library.id)-\(group.item.id)-") { page in
              choose(.init(item: group.item, page: page))
            }
        }
        .accessibilityIdentifier("library-bookmarks-\(group.library.id)-\(group.item.id)")
      }
    }.pagePadding().padding(.bottom, AppSpacing.block)
  }
}

struct LibraryBookmarkReader: View {
  let selection: LibraryBookmarkSelection
  let source: MediaSpace
  let artwork: MediaArtwork
  @State private var destination: MediaSpace?
  @State private var resolved: LibraryMedia?
  @State private var failed = false

  private var library: MediaLibrary? {
    if source.offlineBooks && source.bookDownloads?.contains(selection.item) != true { return nil }
    return source.libraries.first { $0.id == selection.item.libraryID && $0.section == .books }
  }

  var body: some View {
    Group {
      if failed || library == nil {
        ContentUnavailableView("Book unavailable", systemImage: "book.closed",
          description: Text("Check your library access and try again."))
      } else if let destination, let resolved {
        if destination === source {
          BookReader(item: resolved, artwork: artwork, space: source, initialPage: selection.page)
        } else {
          BookReader(item: resolved, artwork: artwork, space: destination, initialPage: selection.page)
            .modifier(MediaNotice(space: destination))
        }
      } else {
        ProgressView()
      }
    }
    .task { await open() }
  }

  private func current(_ library: MediaLibrary, access: CatalogSnapshotAccess) async -> Bool {
    guard await access.storage.allowsReading(access, in: library.id), !Task.isCancelled else { return false }
    return self.library?.id == library.id && source.access?.lease == access.lease
      && source.access?.account == access.account
  }

  private func open() async {
    guard destination == nil, let library, let access = source.access else { return }
    do {
      guard await current(library, access: access) else { throw CancellationError() }
      let request = MediaQuery(library: library, kind: .book, ids: [selection.item.id], limit: 1)
      let match = try await source.service.mediaPage(request, offset: 0)
      guard await current(library, access: access), let book = match.items.first,
        match.items.count == 1, book.id == selection.item.id,
        book.libraryID == library.id, book.kind == .book else { throw ClientError.forbidden }
      let guide = try await access.storage.bookGuide(book, access: access)
      guard guide.marks.contains(selection.page), await current(library, access: access) else {
        throw ClientError.forbidden
      }
      let space: MediaSpace
      if source.selected == library {
        space = source
      } else {
        space = MediaSpace(section: .books, service: source.service, access: access,
          bookDownloads: source.bookDownloads)
        await space.open()
        guard await current(library, access: access),
          let target = space.libraries.first(where: { $0.id == library.id }) else { throw ClientError.forbidden }
        space.select(target)
        await space.loadPlaces(access)
      }
      guard await current(library, access: access), space.selected?.id == library.id else { throw CancellationError() }
      resolved = book
      destination = space
    } catch {
      if !Task.isCancelled { failed = true }
    }
  }
}

struct DownloadedBookBookmarks: View {
  let downloads: BookDownloads
  @State private var space: MediaSpace
  @State private var artwork: MediaArtwork
  @State private var refresh = UUID()
  @State private var selection: LibraryBookmarkSelection?

  init(downloads: BookDownloads) {
    self.downloads = downloads
    let catalog = OfflineBooksCatalog(downloads: downloads)
    _space = State(initialValue: MediaSpace(section: .books, service: catalog,
      access: downloads.access, bookDownloads: downloads))
    _artwork = State(initialValue: MediaArtwork(service: catalog, access: downloads.access))
  }

  var body: some View {
    ScrollView {
      switch space.phase {
      case .idle, .opening: ProgressView().frame(maxWidth: .infinity)
      case .failed: ContentUnavailableView("Bookmarks unavailable", systemImage: "bookmark.slash")
      case .ready, .empty:
        BookLibraryBookmarks(space: space, artwork: artwork, refresh: refresh) { selection = $0 }
      }
    }
    .pageScrollEdges()
    .navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
    .task(id: Set(downloads.saved.map(\.id))) { await space.open(refresh: true) }
    .navigationDestination(item: $selection) { LibraryBookmarkReader(selection: $0, source: space, artwork: artwork) }
    .onChange(of: selection) { if selection == nil { refresh = UUID() } }
  }
}
