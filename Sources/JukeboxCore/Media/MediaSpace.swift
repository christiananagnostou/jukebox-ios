import Foundation
import Observation
import Synchronization

@MainActor final class MediaRead {
  private final class Request: Sendable {
    let work: Task<Void, Never>
    private let readers = Mutex(1)

    init(_ load: @MainActor @escaping () async -> Void) {
      work = Task { @MainActor in
        if !Task.isCancelled { await load() }
      }
    }

    func join() -> Bool {
      readers.withLock { count in
        guard count > 0 else { return false }
        count += 1
        return true
      }
    }

    @MainActor func wait() async {
      await withTaskCancellationHandler {
        await work.value
      } onCancel: {
        let last = self.readers.withLock { count in
          count -= 1
          return count == 0
        }
        if last { self.work.cancel() }
      }
    }
  }

  private var pending: Request?
  var isPending: Bool { pending != nil }

  func cancel() {
    pending?.work.cancel()
    pending = nil
  }

  func run(replacing: Bool = false, _ load: @MainActor @escaping () async -> Void) async {
    guard !Task.isCancelled else { return }
    let request: Request
    if !replacing, let pending, pending.join() {
      request = pending
    } else {
      cancel()
      request = Request(load)
      pending = request
    }
    await request.wait()
    if pending === request { pending = nil }
  }
}

struct MediaPlace: Sendable, Equatable, Identifiable {
  let id: String
  let position: Double
  var savedAt: Date?
  var pageCount: Int?

  var bookProgress: BookProgress? {
    guard let index = Int(exactly: position), index > 0, index < Int.max else { return nil }
    let page = index + 1
    return BookProgress(page: page, pageCount: pageCount.flatMap { $0 >= page ? $0 : nil })
  }

  func prefersServer(_ item: LibraryMedia) -> Bool {
    guard item.kind != .book, item.id == id, let lastPlayed = item.lastPlayed,
      let savedAt, lastPlayed > savedAt, item.resume > 0 || item.played else { return false }
    return true
  }
}

struct DownloadedBookPlaces {
  private let lease: UUID
  private let places: [DownloadedBook.ID: MediaPlace]

  init(_ ids: Set<DownloadedBook.ID>, access: CatalogSnapshotAccess, cached: Self?) async {
    lease = access.lease
    do {
      places = try await access.storage.downloadedBookPlaces(ids, access: access)
    } catch is CancellationError {
      places = [:]
    } catch {
      if let cached, cached.lease == lease {
        places = cached.places.filter { ids.contains($0.key) }
      } else {
        places = [:]
      }
    }
  }

  func place(for book: DownloadedBook, access: CatalogSnapshotAccess) -> MediaPlace? {
    guard lease == access.lease, let place = places[book.id], !place.prefersServer(book.item) else { return nil }
    return place
  }
}

struct BookProgress: Equatable, Sendable {
  let page: Int
  let pageCount: Int?

  var fraction: Double? { pageCount.map { Double(page) / Double($0) } }

  var pageLabel: String {
    guard let pageCount else { return "Page \(page)" }
    return "Page \(page) of \(pageCount)"
  }

  var accessibilityValue: String {
    guard let fraction else { return pageLabel }
    if fraction < 0.01 { return "\(pageLabel) - less than 1%" }
    let percent = page == pageCount ? 100 : min(Int((fraction * 100).rounded()), 99)
    return "\(pageLabel) - \(percent)%"
  }
}

enum MediaLayout: String, CaseIterable, Sendable {
  case grid = "Grid"
  case list = "List"
  case wall = "Wall"
  case index = "Overview"
}

enum MediaShelf: CaseIterable, Identifiable, Sendable {
  case local, resume, newest, favorites, unwatched, recordings, videos, rediscover, wanted, finished

  var id: Self { self }

  func request(in library: MediaLibrary, places: [MediaPlace], lists: BookLists = .init()) -> MediaQuery? {
    var query = MediaQuery(library: library, sort: .newest, limit: FavoriteShelf.limit)
    switch self {
    case .local:
      var pending = places.filter { $0.position > 0 }
      if library.section == .books {
        let finished = Set(lists.finished)
        pending.removeAll { finished.contains($0.id) }
        pending = pending.filter { $0.bookProgress?.fraction != 1 } + pending.filter { $0.bookProgress?.fraction == 1 }
      }
      guard !pending.isEmpty else { return nil }
      if library.section == .books, pending.count > query.limit {
        query.bookTab = .reading
        query.sort = .recent
        query.selection = pending.map(\.id)
      } else {
        query.ids = pending.prefix(query.limit).map(\.id)
      }
    case .wanted, .finished:
      guard library.section == .books else { return nil }
      query.ids = Array((self == .wanted ? lists.wanted : lists.finished).prefix(query.limit))
      if query.ids.isEmpty { return nil }
    case .resume:
      guard library.section != .photos else { return nil }
      query.playback = .resume
    case .newest:
      if library.section == .books { query.kind = .book }
    case .favorites: query.favorites = true
    case .unwatched:
      guard library.section == .movies else { return nil }
      query.playback = .unplayed
      query.sort = .rating
    case .recordings:
      guard library.section == .books else { return nil }
      query.kind = .audioBook
    case .rediscover:
      guard library.section == .photos else { return nil }
      query.sort = .random
      query.kind = .photo
      query.limit = 10
    case .videos:
      guard library.section == .photos else { return nil }
      query.kind = .video
    }
    return query
  }
}

@MainActor @Observable final class MediaSpace {
  enum Phase: Equatable {
    case idle, opening, empty, ready
    case failed(String)
  }

  let section: MediaSection
  let service: any MediaCatalogServing
  let access: CatalogSnapshotAccess?
  let bookDownloads: BookDownloads?
  let readingFiles = ReadingFiles()
  private(set) var bookLists = BookLists()
  private(set) var bookDirectory: BookDirectory?
  private(set) var directoryFailed = false
  private(set) var savingBook = false
  private let directoryRequest = MediaRead()
  private let readingRequest = MediaRead()
  private var serverReading: [String]?
  var progressRequests: [MediaShelf: (request: BookRequest, kind: LibraryMedia.Kind?)] = [:]
  private(set) var readingFailed = false
  var offlineBooks: Bool { service is OfflineBooksCatalog }
  let library: MediaBrowser
  let search: MediaBrowser
  let homeShelves: [MediaShelf]
  let shelves: [MediaShelf: MediaBrowser]
  private let feeds: [MediaBrowser]
  private(set) var libraries: [MediaLibrary] = []
  private(set) var selected: MediaLibrary?
  private(set) var phase: Phase = .idle
  private(set) var folders: PhotoFolders?
  private(set) var pinnedFolderIDs: [String] = []
  private(set) var savingPin = false
  var photoTab = PhotoTab.all
  private(set) var folderError = false
  private(set) var folderRevision = UUID()
  @ObservationIgnored private var loadedFolders: UUID?
  private let folderRequest = MediaRead()
  @ObservationIgnored private let groups = NSHashTable<MediaBrowser>.weakObjects()
  private(set) var index: MediaIndex?
  private(set) var indexFailed = false
  private(set) var places: [MediaPlace] = []
  private(set) var edits: Set<String> = []
  private var changes: [MediaMark: [String: Bool]] = [:]
  var notice: String?
  var searchText = ""
  var searchOptions: MediaQuery?
  var libraryOptions: MediaQuery?
  var libraryAnchor: String?
  var searchAnchor: String?
  var layout = MediaLayout.grid
  var searchLayout = MediaLayout.list
  private let discovery = MediaRead()
  @ObservationIgnored private var scope = UUID()
  private let indexRequest = MediaRead()
  @ObservationIgnored private var placeRequest: UUID?
  @ObservationIgnored private var listRequest: UUID?
  @ObservationIgnored var pendingPositionSave: Task<Void, Never>?
  @ObservationIgnored var onArtworkRevoked: ((Set<String>) -> Void)?

  init(
    section: MediaSection, service: any MediaCatalogServing, access: CatalogSnapshotAccess? = nil,
    bookDownloads: BookDownloads? = nil
  ) {
    self.section = section
    self.service = service
    self.access = access
    self.bookDownloads = bookDownloads
    if section == .photos { searchLayout = .grid }
    library = MediaBrowser(section: section, service: service)
    search = MediaBrowser(section: section, service: service)
    homeShelves = switch section {
    case .movies: [.local, .resume, .newest, .favorites, .unwatched]
    case .books: [.local, .resume, .wanted, .favorites, .recordings, .newest, .finished]
    case .photos: [.rediscover, .local, .favorites, .videos]
    case .games: []
    }
    shelves = Dictionary(
      uniqueKeysWithValues: homeShelves.map {
        ($0, MediaBrowser(
          section: section, service: service, favoriteShelf: $0 == .favorites ? FavoriteShelf(access) : nil))
      })
    feeds = [library, search] + shelves.values
    for feed in feeds { feed.revoked = { [weak self] in self?.revoke() } }
  }

  func groupBrowser(for target: MediaLibrary) -> MediaBrowser {
    let group = MediaBrowser(section: section, service: service)
    group.connect(libraries.contains(target) ? target : nil)
    group.revoked = library.revoked
    groups.add(group)
    return group
  }

  func open(refresh: Bool = false) async {
    if !refresh, phase != .idle, phase != .opening { return }
    await discovery.run(replacing: refresh, discoverLibraries)
    if phase == .opening, !discovery.isPending { phase = .idle }
  }

  private func discoverLibraries() async {
    if selected == nil {
      phase = .opening
    } else {
      for feed in feeds { feed.stopPaging() }
    }
    do {
      let available = try await service.mediaLibraries(for: section)
      guard !Task.isCancelled else { return }
      let roots = available.filter { $0.section == section }
      let previous = selected
      let previousRoots = libraries
      replaceLibraries(roots)
      let next = libraries.first(where: { $0.id == previous?.id }) ?? libraries.first
      if next == nil || previous != next {
        reset(to: next)
        phase = next == nil ? .empty : .ready
      } else {
        if !changes.isEmpty {
          for feed in feeds + groups.allObjects { feed.preserveMarks(changes) }
        }
        changes.removeAll()
        invalidateBooks()
        invalidateFolders(clear: previousRoots != libraries)
        for group in groups.allObjects {
          if let query = group.query,
            !libraries.contains(query.library) || (!query.sources.isEmpty && query.sources != libraries) {
            group.connect(nil)
          } else {
            group.markForRefresh()
          }
        }
        invalidateIndex()
        for feed in feeds { feed.markForRefresh() }
      }
      if section == .books, !offlineBooks, let bookDownloads {
        let owner = scope
        do { try await bookDownloads.retainLibraries(Set(roots.map(\.id))) }
        catch is CancellationError { return }
        catch {
          guard scope == owner, !Task.isCancelled else { return }
          notice = "Couldn’t remove all offline books. Refresh to try again."
        }
      }
    } catch {
      guard !Task.isCancelled else { return }
      if denied(error) {
        revoke()
      } else if selected == nil {
        phase = .failed("Couldn’t reach Jellyfin. Check your connection.")
      } else {
        notice = "Couldn’t refresh. Your previous results are still here."
      }
    }
  }

  func select(_ target: MediaLibrary) {
    guard libraries.contains(target), target != selected else { return }
    discovery.cancel()
    reset(to: target)
    phase = .ready
  }

  private func reset(to target: MediaLibrary? = nil) {
    scope = UUID()
    invalidateIndex()
    placeRequest = nil
    listRequest = nil
    selected = target
    places = []
    bookLists = BookLists()
    savingBook = false
    invalidateBooks()
    pinnedFolderIDs = []
    savingPin = false
    photoTab = .all
    invalidateFolders(clear: true)
    for group in groups.allObjects { group.connect(nil) }
    groups.removeAllObjects()
    searchText = ""
    libraryOptions = target.map { MediaQuery(library: $0, sort: section.defaultSort(on: .library)) }
    searchOptions = target.map { MediaQuery(library: $0) }
    searchAnchor = nil
    libraryAnchor = nil
    notice = nil
    changes = [:]
    edits = []
    for feed in feeds { feed.connect(target) }
  }

  private func denied(_ error: Error) -> Bool {
    error as? ClientError == .forbidden || error as? ClientError == .unauthorized
  }

  private func replaceLibraries(_ next: [MediaLibrary]) {
    let previous = Set(libraries.map(\.id))
    libraries = next
    guard !offlineBooks else { return }
    let ids = Set(next.map(\.id))
    let revoked = previous.subtracting(ids)
    if !revoked.isEmpty { onArtworkRevoked?(revoked) }
    if let access, previous.isEmpty || previous != ids {
      Task { [section] in
        try? await access.storage.retainCatalogLibraries(ids, access: access, section: section)
      }
    }
  }

  private func revoke() {
    discovery.cancel()
    replaceLibraries([])
    reset()
    phase = .failed("This library is unavailable. Check your account and try again.")
  }

  func request(for page: MediaTab) -> MediaQuery? {
    guard page != .home else { return nil }
    guard var request = page == .library ? libraryOptions : searchOptions else { return nil }
    if page == .search { request.text = searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    if section == .books { selectBooks(&request) }
    return acrossPhotos(request)
  }

  func acrossPhotos(_ request: MediaQuery) -> MediaQuery {
    var value = request
    if section == .photos, libraries.count > 1, value.folder == nil {
      value.sources = libraries
    }
    return value
  }

  func homeQuery(_ shelf: MediaShelf) -> MediaQuery? {
    guard let selected, let request = shelf.request(in: selected, places: places, lists: bookLists) else {
      return nil
    }
    return shelf == .local ? request : acrossPhotos(request)
  }

  private func invalidateFolders(clear: Bool) {
    folderRequest.cancel()
    folderRevision = UUID()
    folderError = false
    if clear { folders = nil }
  }

  func loadFolders() async {
    guard section == .photos, !libraries.isEmpty, loadedFolders != folderRevision else { return }
    await folderRequest.run { [self] in
      folderError = false
      do {
        let tree = try await PhotoFolders.load(libraries, from: service)
        var pins: [String]?
        if let access { pins = try? await access.storage.pinnedFolders(access) }
        guard !Task.isCancelled else { return }
        if let pins, folders == nil { pinnedFolderIDs = pins }
        folders = tree
        loadedFolders = folderRevision
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { folderError = true }
      }
    }
  }

  var pinnedFolders: [MediaFolder] {
    folders?.pinned(pinnedFolderIDs, in: libraries) ?? []
  }

  func togglePin(_ folder: MediaFolder) async {
    guard !savingPin, section == .photos, libraries.contains(folder.library),
      folder.id == folder.library.id || folders?.entries.contains(folder) == true
    else { return }
    let owner = scope
    savingPin = true
    defer { if owner == scope { savingPin = false } }
    var ids = pinnedFolders.map(\.id)
    if let index = ids.firstIndex(of: folder.id) {
      ids.remove(at: index)
    } else {
      ids.insert(folder.id, at: 0)
    }
    do {
      if let access { try await access.storage.savePinnedFolders(ids, access: access) }
      if owner == scope { pinnedFolderIDs = ids }
    } catch {
      if owner == scope { notice = "Couldn’t save pinned folders on this device." }
    }
  }

  func editFilters(
    in library: MediaLibrary, on page: MediaTab, _ change: (inout MediaQuery) -> Void
  ) {
    guard let current = request(for: page), current.library == library else { return }
    var updated = current
    change(&updated)
    if current.kind != updated.kind {
      updated.playback = .any
      if updated.kind == .audioBook { updated.bookFormat = nil }
    }
    if updated != current { configure(updated, on: page) }
  }

  func configure(_ query: MediaQuery, on page: MediaTab) {
    guard query.library == selected else { return }
    var scoped = query
    scoped.selection = nil
    if page == .search {
      searchOptions = scoped
      searchAnchor = nil
    } else {
      scoped.sources = []
      libraryOptions = scoped
      libraryAnchor = nil
      if layout == .index { layout = .grid }
    }
  }

  private func invalidateIndex() {
    indexRequest.cancel()
    index = nil
    indexFailed = false
  }

  func loadIndex() async {
    guard let selected, index == nil else { return }
    await indexRequest.run { [self] in
      indexFailed = false
      do {
        let result: MediaIndex
        if section == .photos {
          var years: [Int] = []
          for root in libraries {
            try Task.checkCancellation()
            years += try await service.mediaIndex(root).years
          }
          result = MediaIndex(years: years, genres: [])
        } else {
          result = try await service.mediaIndex(selected)
        }
        if !Task.isCancelled { index = result }
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { indexFailed = true }
      }
    }
  }

  func loadPlaces(_ access: CatalogSnapshotAccess?) async {
    await pendingPositionSave?.value
    guard !Task.isCancelled, let access, let selected else { return }
    let ticket = UUID()
    placeRequest = ticket
    listRequest = ticket
    let values = try? await access.storage.mediaPlaces(in: selected.id, access: access)
    if section == .books,
      let lists = try? await access.storage.bookLists(in: selected.id, access: access),
      !Task.isCancelled, ticket == listRequest, !savingBook, lists != bookLists {
      bookLists = lists
    }
    guard !Task.isCancelled, ticket == placeRequest, let values else { return }
    if places != values { places = values }
  }

  func clearBookProgress(_ item: LibraryMedia) async {
    await pendingPositionSave?.value
    guard item.libraryID == selected?.id else { return }
    do {
      if let access {
        try await access.storage.saveMediaPosition(0, item: item.id, library: item.libraryID,
          pageCount: localPlace(for: item)?.pageCount, audiobook: item.kind == .audioBook, access: access)
      }
      setLocalPosition(0, for: item)
    } catch {
      if item.libraryID == selected?.id { notice = "Couldn’t clear progress on this device." }
    }
  }

  func setLocalPosition(_ position: Double, for item: LibraryMedia, pageCount: Int? = nil) {
    guard item.libraryID == selected?.id else { return }
    placeRequest = nil
    places.removeAll { $0.id == item.id }
    places.insert(MediaPlace(id: item.id, position: position, savedAt: .now, pageCount: pageCount), at: 0)
    if item.isBook {
      serverReading?.removeAll { $0 == item.id }
      if position > 0, bookLists.contains(item.id, in: .wanted) {
        let owner = scope
        Task { [weak self] in
          guard let self, owner == self.scope else { return }
          await self.toggleBook(item, in: .wanted, removingOnly: true)
        }
      }
    }
  }

  func localPlace(for item: LibraryMedia) -> MediaPlace? {
    guard let place = places.first(where: { $0.id == item.id }), !place.prefersServer(item)
    else { return nil }
    return place
  }

  func showsProgress(_ item: LibraryMedia, on shelf: MediaShelf) -> Bool {
    if shelf == .local { return localPlace(for: item) != nil }
    return localPlace(for: item) == nil && (section != .books || !bookLists.finished.contains(item.id))
  }

  func shelfItems(_ shelf: MediaShelf) -> [LibraryMedia] {
    guard let query = homeQuery(shelf), let feed = shelves[shelf], feed.query == query else {
      return []
    }
    let paged = section == .books && (shelf == .local || shelf == .resume)
    var items = paged ? feed.items : Array(feed.items.prefix(query.limit))
    if section == .photos { return items }
    if !query.ids.isEmpty {
      let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
      items = query.ids.compactMap { indexed[$0] }
    }
    if shelf == .local || shelf == .resume {
      items.removeAll { !showsProgress($0, on: shelf) }
    }
    return items
  }

  func homeRows(_ target: MediaShelf) -> [LibraryMedia] {
    if section == .photos || target == .favorites || target == .wanted || target == .finished {
      return shelfItems(target)
    }
    var seen = Set<String>()
    for shelf in homeShelves where shelf != .wanted && shelf != .finished {
      let rows = shelfItems(shelf).filter { seen.insert($0.id).inserted }
      if shelf == target { return rows }
    }
    return []
  }

  func has(_ mark: MediaMark, on item: LibraryMedia) -> Bool {
    changes[mark]?[item.id] ?? (mark == .favorite ? item.favorite : item.played)
  }

  func toggle(_ mark: MediaMark, on item: LibraryMedia) async {
    guard let library = libraries.first(where: { $0.id == item.libraryID }),
      library == selected || section == .photos, mark.allows(item.kind),
      edits.insert(item.id).inserted
    else { return }
    let value = !has(mark, on: item)
    let owner = scope
    defer { if scope == owner { edits.remove(item.id) } }
    do {
      try await service.setMediaMark(mark, item: item, in: library, value: value)
      guard scope == owner else { return }
      changes[mark, default: [:]][item.id] = value
      if mark == .favorite { shelves[.favorites]?.favoriteChanged(item, saved: value) }
      for feed in feeds + groups.allObjects {
        guard let query = feed.query else { continue }
        if mark == .favorite ? query.favorites : query.playback != .any || query.sort == .recent {
          feed.markForRefresh()
        }
      }
    } catch {
      guard scope == owner, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized {
        revoke()
      } else {
        notice = "Jellyfin couldn’t save this change. Check your access and try again."
      }
    }
  }
}

extension MediaSpace {
  private func invalidateBooks() {
    progressRequests.removeAll()
    readingFiles.invalidate()
    directoryRequest.cancel()
    readingRequest.cancel()
    bookDirectory = nil
    directoryFailed = false
    serverReading = nil
    readingFailed = false
  }

  func toggleBook(_ item: LibraryMedia, in list: ReadingList, removingOnly: Bool = false) async {
    guard !savingBook, section == .books, item.isBook, let library = item.libraryID,
      selected?.id == library, !removingOnly || bookLists.contains(item.id, in: list) else { return }
    let owner = scope
    savingBook = true
    defer { if owner == scope { savingBook = false } }
    do {
      var value = bookLists
      if let access {
        value = try await access.storage.toggleBook(item, in: list, removingOnly: removingOnly, access: access)
      } else {
        value.toggle(item.id, in: list)
      }
      guard owner == scope else { return }
      listRequest = nil
      bookLists = value
    } catch {
      if owner == scope { notice = "Couldn’t update your reading list on this device." }
    }
  }

  func loadBookDirectory() async {
    guard section == .books, !offlineBooks, let selected, bookDirectory == nil else { return }
    await directoryRequest.run { [self] in
      directoryFailed = false
      do {
        let value = try await BookDirectory.load(selected, from: service)
        if !Task.isCancelled { bookDirectory = value }
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { directoryFailed = true }
      }
    }
  }

  func loadReading() async {
    guard section == .books, let selected, serverReading == nil else { return }
    await readingRequest.run { [self] in
      readingFailed = false
      do {
        let request = MediaQuery(library: selected, sort: .recent, kind: .audioBook, playback: .resume)
        var result: [String] = []
        var offset = 0
        while true {
          try Task.checkCancellation()
          let page = try await service.mediaPage(request, offset: offset)
          result += page.items.filter { localPlace(for: $0) == nil }.map(\.id)
          guard let next = page.next else { break }
          guard next > offset, !page.items.isEmpty else { throw ClientError.invalidResponse }
          offset = next
        }
        if !Task.isCancelled { serverReading = result }
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { readingFailed = true }
      }
    }
  }

  private func selectBooks(_ query: inout MediaQuery) {
    switch query.bookTab {
    case .reading:
      var excluded = Set(bookLists.finished)
      let local = places.filter { $0.position > 0 }.map(\.id)
      let remote = serverReading ?? shelfItems(.resume).map(\.id)
      query.selection = (local + remote).filter { excluded.insert($0).inserted }
    case .wanted: query.selection = bookLists.wanted
    case .finished: query.selection = bookLists.finished
    case .all, .audio, .years, .genres: break
    }
    if let format = query.bookFormat {
      let matches = bookDirectory?.formats[format] ?? []
      query.selection = query.selection?.filter(Set(matches).contains) ?? matches
    }
    if let credit = query.credit {
      let matches = bookDirectory?.ids(for: credit) ?? []
      query.selection = query.selection.map { matches.filter(Set($0).contains) } ?? matches
    }
  }
}
