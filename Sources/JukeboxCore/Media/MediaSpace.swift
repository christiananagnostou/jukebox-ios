import Foundation
import Observation

enum MediaLayout: String, CaseIterable, Sendable {
  case grid = "Grid"
  case list = "List"
  case wall = "Wall"
  case index = "Overview"
}

enum MediaShelf: CaseIterable, Identifiable, Sendable {
  case local, resume, newest, favorites, unwatched, recordings, videos, rediscover, wanted, finished

  var id: Self { self }

  func request(in library: MediaLibrary, places: some Collection<MediaPlace>, lists: BookLists = .init()) -> MediaQuery? {
    var query = MediaQuery(library: library, sort: .newest, limit: FavoriteShelf.limit)
    switch self {
    case .local:
      let ids = library.section == .books
        ? MediaPositions.readingOrder(places, excluding: Set(lists.finished))
        : places.lazy.filter { $0.position > 0 }.prefix(query.limit).map(\.id)
      guard !ids.isEmpty else { return nil }
      if ids.count > query.limit {
        query.bookTab = .reading
        query.sort = .recent
        query.selection = ids
      } else {
        query.ids = ids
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
    case .favorites:
      query.favorites = true
      if library.section == .photos { query.limit = PhotoHomeSection.favorites.gridCount }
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
      query.limit = PhotoHomeSection.videos.gridCount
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
  private let finishedRequest = MediaRead()
  private enum FinishedSync { case stale, current, failed }
  private var finishedSync = FinishedSync.stale
  var finishedFailed: Bool { finishedSync == .failed }
  private var timelinePreference: Bool?
  var finishedTimeline: Bool {
    get { timelinePreference ?? true }
    set {
      timelinePreference = newValue
      if let access {
        Task { try? await access.storage.saveFinishedTimeline(newValue, access: access) }
      }
    }
  }
  private enum Reading {
    case pending, ready([ServerProgress]), failed
  }
  private var reading = Reading.pending
  var readingPending: Bool {
    if case .pending = reading { return true }
    return false
  }
  var readingFailed: Bool {
    if case .failed = reading { return true }
    return false
  }
  var progressRequests: [MediaShelf: (request: HomeRequest, kind: LibraryMedia.Kind?)] = [:]
  var offlineBooks: Bool { service is OfflineBooksCatalog }
  let library: MediaBrowser
  let search: MediaBrowser
  let homeShelves: [MediaShelf]
  let shelves: [MediaShelf: MediaBrowser]
  private let feeds: [MediaBrowser]
  private let pages: MediaPageReader.Cache
  private var pageReader: MediaPageReader { MediaPageReader(service: service, cache: pages) }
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
  private(set) var photoYears: PhotoYearIndex?
  private(set) var photoYearsFailed = false
  private(set) var chosenPhotoYear: Int?
  @ObservationIgnored private var indexedTimeline: Int?
  private let yearRequest = MediaRead()
  private(set) var index: MediaIndex?
  private(set) var indexFailed = false
  private var positions = MediaPositions()
  var places: ReversedCollection<[MediaPlace]> { positions.latestFirst }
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
  private let homePull = QueryCache<UUID, Void>(capacity: 0)
  @ObservationIgnored private var scope = UUID()
  private let indexRequest = MediaRead()
  @ObservationIgnored private var placeRequest: UUID?
  @ObservationIgnored private var listRequest: UUID?
  @ObservationIgnored var pendingPositionSave: Task<Void, Never>?
  @ObservationIgnored var onArtworkRevoked: ((Set<String>) -> Void)?
  @ObservationIgnored var onInitialDiscovery: (@MainActor (Result<Void, Error>) -> Void)?

  init(
    section: MediaSection, service: any MediaCatalogServing, access: CatalogSnapshotAccess? = nil,
    bookDownloads: BookDownloads? = nil
  ) {
    self.section = section
    self.service = service
    self.access = access
    self.bookDownloads = bookDownloads
    if section == .photos { searchLayout = .grid }
    let pages = MediaPageReader.Cache(capacity: 8)
    self.pages = pages
    library = MediaBrowser(section: section, service: service, pages: pages)
    search = MediaBrowser(section: section, service: service, pages: pages)
    homeShelves = switch section {
    case .movies: [.local, .resume, .newest, .favorites, .unwatched]
    case .books: [.local, .resume, .wanted, .favorites, .recordings, .newest, .finished]
    case .photos: PhotoHomeSection.allCases.compactMap(\.shelf)
    }
    shelves = Dictionary(
      uniqueKeysWithValues: homeShelves.map {
        ($0, MediaBrowser(
          section: section, service: service, pages: pages,
          favoriteShelf: $0 == .favorites ? FavoriteShelf(access) : nil))
      })
    feeds = [library, search] + shelves.values
    for feed in feeds { feed.revoked = { [weak self] in self?.revoke() } }
    if section == .books, !offlineBooks {
      search.bookMatches = { [weak self] request in
        guard let self, request.library == selected else { throw CancellationError() }
        let owner = scope
        if bookDirectory == nil, !directoryFailed { await loadBookDirectory() }
        guard owner == scope, !Task.isCancelled else { throw CancellationError() }
        guard let directory = bookDirectory else { return [] }
        let ids = try await directory.titles.matches(request.text)
        guard owner == scope, directory.id == bookDirectory?.id else { throw CancellationError() }
        return ids
      }
    }
  }

  func groupBrowser(for target: MediaLibrary) -> MediaBrowser {
    let group = MediaBrowser(section: section, service: service, pages: pages)
    group.connect(libraries.contains(target) ? target : nil)
    group.revoked = library.revoked
    groups.add(group)
    return group
  }

  func prepareGroup(_ query: MediaQuery, in feed: MediaBrowser) async {
    guard let request = await groupRequest(query, in: feed, refresh: false) else { return }
    await feed.prepare(request)
  }

  func refreshGroup(_ query: MediaQuery, in feed: MediaBrowser) async {
    guard let request = await groupRequest(query, in: feed, refresh: true) else { return }
    if request.folder != nil { invalidateFolders(clear: false) }
    await feed.reload(request)
  }

  private func groupRequest(_ query: MediaQuery, in feed: MediaBrowser, refresh: Bool) async -> MediaQuery? {
    guard !Task.isCancelled, groups.contains(feed), libraries.contains(query.library) else { return nil }
    guard query.credit != nil else { return query }
    guard query.library == selected else { return nil }
    let owner = scope
    let previous = bookDirectory?.id
    await loadBookDirectory(refresh: refresh)
    guard !Task.isCancelled, owner == scope, let directory = bookDirectory,
      !refresh || previous != directory.id else { return nil }
    var request = query
    request.selection = nil
    selectBooks(&request)
    return request
  }

  func open(refresh: Bool = false) async {
    if !refresh, phase != .idle, phase != .opening { return }
    await discovery.run(replacing: refresh) { await self.discoverLibraries(refresh: refresh) }
    if phase == .opening, !discovery.isPending { phase = .idle }
  }

  enum ResultRead { case directory, index, folders, catalog }

  func refreshResults(on page: MediaTab, for query: MediaQuery, reading reads: [ResultRead]) async {
    guard !Task.isCancelled, request(for: page) == query else { return }
    let owner = scope
    let feed = page == .search ? search : library
    let revision = feed.refreshToken
    await open(refresh: true)
    guard !Task.isCancelled, owner == scope, feed.refreshToken != revision else { return }
    if section == .books {
      await loadPlaces(access)
      if query.bookTab == .reading, owner == scope { await loadReading() }
    }
    for read in reads {
      guard !Task.isCancelled, owner == scope else { return }
      switch read {
      case .directory: await loadBookDirectory()
      case .index: await loadIndex()
      case .folders: await loadFolders()
      case .catalog:
        if let current = request(for: page), current == query { await feed.prepare(current) }
      }
    }
  }

  func refreshHome(in root: MediaLibrary, visible: HomeShelves) async {
    guard root == selected, root.section == visible.section else { return }
    let owner = scope
    try? await homePull.read(owner, policy: .finishInBackground) { @MainActor [weak self] in
      guard let self, self.scope == owner else { return }
      let revision = self.library.refreshToken
      if case .books(let shelves) = visible {
        await self.refreshBookHome(in: root, visible: shelves)
      } else {
        await self.open(refresh: true)
        guard owner == self.scope, revision != self.library.refreshToken else { return }
        await self.loadPlaces(self.access)
      }
      guard !Task.isCancelled, owner == self.scope, revision != self.library.refreshToken else { return }
      await self.prepareVisibleHome(visible, in: root)
    }
  }

  func refreshBookHome(in root: MediaLibrary, visible: [BookHome.Shelf.ID]) async {
    guard section == .books, root == selected else { return }
    let owner = scope
    await discovery.run(replacing: true) { [self] in
      guard owner == scope else { return }
      let revision = library.refreshToken
      let refreshSeries = visible.contains(.series) && bookDirectory != nil
        && [MediaShelf.local, .resume].contains { shelf in
          shelfItems(shelf).contains { $0.kind == .book && $0.series != nil }
        }
      await discoverLibraries(refresh: true, keepingDirectory: refreshSeries)
      guard !Task.isCancelled, owner == scope, library.refreshToken != revision, !visible.isEmpty else { return }
      await loadPlaces(access, sync: bookHome(in: root, visible: visible).syncFinished)
      if refreshSeries, owner == scope, !Task.isCancelled { await loadBookDirectory(refresh: true) }
    }
  }

  private func discoverLibraries(refresh: Bool, keepingDirectory: Bool = false) async {
    if selected == nil {
      phase = .opening
    } else {
      pages.invalidate()
      let readingOrder = section == .books ? shelves[.local] : nil
      for feed in feeds {
        if feed === readingOrder, feed.query?.selection != nil, feed.query == homeQuery(.local) { continue }
        feed.stopPaging()
      }
    }
    do {
      let available = try await service.mediaLibraries(for: section, refresh: refresh)
      guard !Task.isCancelled else { return }
      reportInitialDiscovery(.success(()))
      let roots = available.filter { $0.section == section }
      let previous = selected
      let previousRoots = libraries
      replaceLibraries(roots)
      let next = libraries.first(where: { $0.id == previous?.id }) ?? libraries.first
      if next == nil || previous != next {
        reset(to: next)
        phase = next == nil ? .empty : .ready
      } else {
        pages.clear()
        if !changes.isEmpty {
          for feed in feeds + groups.allObjects { feed.preserveMarks(changes) }
        }
        changes.removeAll()
        invalidateBooks(keepingDirectory: keepingDirectory)
        invalidateFolders(clear: previousRoots != libraries)
        for feed in feeds + groups.allObjects {
          if let query = feed.query,
            !libraries.contains(query.library) || (previousRoots != libraries && !query.sources.isEmpty) {
            feed.connect(feeds.contains { $0 === feed } ? next : nil)
          }
          feed.markForRefresh()
        }
        invalidateIndex(keepingYears: previousRoots == libraries)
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
      reportInitialDiscovery(.failure(error))
      if denied(error) {
        revoke()
      } else if selected == nil {
        phase = .failed("Couldn’t reach Jellyfin. Check your connection.")
      } else {
        library.offerInterruptedPageRetry()
        search.offerInterruptedPageRetry()
        if section == .books { shelves[.resume]?.offerInterruptedPageRetry() }
        notice = "Couldn’t refresh. Your previous results are still here."
      }
    }
  }

  private func reportInitialDiscovery(_ result: Result<Void, Error>) {
    guard let onInitialDiscovery else { return }
    if case .failure(let error) = result,
      error is CancellationError || (error as? URLError)?.code == .cancelled { return }
    self.onInitialDiscovery = nil
    onInitialDiscovery(result)
  }

  func select(_ target: MediaLibrary) {
    guard libraries.contains(target), target != selected else { return }
    discovery.cancel()
    reset(to: target)
    phase = .ready
  }

  private func reset(to target: MediaLibrary? = nil) {
    homePull.clear()
    scope = UUID()
    pages.clear()
    invalidateIndex()
    placeRequest = nil
    listRequest = nil
    selected = target
    positions = MediaPositions()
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
    value.sources = section == .photos && libraries.count > 1 && value.folder == nil ? libraries : []
    return value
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

  func folder(
    containing item: LibraryMedia, from source: MediaBrowser, on page: MediaTab, group: MediaQuery? = nil
  ) -> MediaFolder? {
    guard section == .photos, phase == .ready, let folders, loadedFolders == folderRevision,
      let request = source.query, request.folder == nil, source.photos.image(item.id) == item,
      let parent = item.photoInfo?.parentID, parent != item.id,
      let root = libraries.first(where: { $0.id == item.libraryID })
    else { return nil }
    if let group {
      guard groups.contains(source), request == group, request.library == selected,
        request == acrossPhotos(request),
        page == .home || (page == .library && photoTab == .years && request.year != nil)
      else { return nil }
    } else {
      switch page {
      case .home:
        guard let shelf = homeShelves.first(where: { shelves[$0] === source }),
          request == homeQuery(shelf) else { return nil }
      case .library:
        guard source === library, photoTab == .all, request == self.request(for: page) else { return nil }
      case .search:
        guard source === search, !request.text.isEmpty || request.filtered, request == self.request(for: page)
        else { return nil }
      }
    }
    return folders.folder(id: parent, in: root)
  }

  func togglePin(_ folder: MediaFolder) async {
    guard !savingPin, section == .photos, libraries.contains(folder.library),
      folder.id == folder.library.id || folders?.entries.contains(folder) == true
    else { return }
    var ids = pinnedFolderIDs
    if let index = ids.firstIndex(of: folder.id) {
      ids.remove(at: index)
    } else {
      ids.insert(folder.id, at: 0)
    }
    await savePins(ids)
  }

  enum PinMove { case earlier, later }

  func movePin(_ folder: MediaFolder, _ direction: PinMove) async {
    let ordered = pinnedFolders
    guard let index = ordered.firstIndex(of: folder) else { return }
    let next = index + (direction == .earlier ? -1 : 1)
    guard ordered.indices.contains(next) else { return }
    let target = direction == .earlier ? ordered[next].id : ordered.dropFirst(next + 1).first?.id
    await movePins([folder.id], before: target, in: ordered)
  }

  func movePins(_ sources: [String], before target: String?, in displayed: [MediaFolder]) async {
    guard section == .photos, !savingPin, !sources.isEmpty, displayed == pinnedFolders else { return }
    let visible = displayed.map(\.id)
    let selection = Set(sources)
    let moving = visible.filter(selection.contains)
    guard moving.count == sources.count else { return }
    var order = visible.filter { !selection.contains($0) }
    if let target {
      guard let index = order.firstIndex(of: target) else { return }
      order.insert(contentsOf: moving, at: index)
    } else {
      order.append(contentsOf: moving)
    }
    guard order != visible else { return }
    let shown = Set(visible)
    var ids = pinnedFolderIDs
    let slots = ids.indices.filter { shown.contains(ids[$0]) }
    for (index, id) in zip(slots, order) { ids[index] = id }
    await savePins(ids)
  }

  private func savePins(_ ids: [String]) async {
    let owner = scope
    savingPin = true
    defer { if owner == scope { savingPin = false } }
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
    scoped.sources = []
    if page == .search {
      searchOptions = scoped
      searchAnchor = nil
    } else {
      libraryOptions = scoped
      libraryAnchor = nil
      if layout == .index { layout = .grid }
    }
  }

  func choosePhotoYear(_ year: Int) {
    guard section == .photos else { return }
    if photoYears?.years.contains(year) == true
      || homeRows(.rediscover).contains(where: { $0.year == year }) {
      chosenPhotoYear = year
    }
  }

  enum PhotoLoad: Equatable {
    case timeline(scope: UUID, refresh: Int, year: Int?)
    case shelf(HomeRequest)
  }

  func photoLoad(for request: HomeRequest) -> PhotoLoad {
    request.shelf == .rediscover
      ? .timeline(scope: scope, refresh: request.refresh, year: chosenPhotoYear)
      : .shelf(request)
  }

  func prepareTimeline(_ request: HomeRequest, in feed: MediaBrowser) async {
    let owner = scope
    if indexedTimeline != request.refresh { await loadPhotoYears(in: feed, revision: request.refresh) }
    guard !Task.isCancelled, owner == scope, request.refresh == feed.refreshToken,
      let query = homeQuery(.rediscover) else { return }
    if feed.query?.library != query.library { feed.connect(query.library) }
    await feed.prepare(query)
  }

  private func loadPhotoYears(in feed: MediaBrowser, revision: Int) async {
    await yearRequest.run { [self] in
      do {
        let result = try await PhotoYearIndex.load(libraries, from: service)
        guard !Task.isCancelled, feed.refreshToken == revision else { return }
        if let chosenPhotoYear, !result.years.contains(chosenPhotoYear) { self.chosenPhotoYear = nil }
        photoYears = result
        indexedTimeline = revision
        photoYearsFailed = false
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { photoYearsFailed = true }
      }
    }
  }

  private func invalidateIndex(keepingYears: Bool = false) {
    yearRequest.cancel()
    photoYearsFailed = false
    indexedTimeline = nil
    if !keepingYears {
      photoYears = nil
      chosenPhotoYear = nil
    }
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
          let lists = try await CatalogReads.map(libraries) { [service] in
            try await service.mediaIndex($0).years
          }
          result = MediaIndex(years: lists.flatMap { $0 }, genres: [])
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

  func loadPlaces(_ access: CatalogSnapshotAccess?, sync: Bool = true) async {
    if let owner = self.access {
      guard access?.account == owner.account, access?.lease == owner.lease, access?.storage === owner.storage
      else { return }
    }
    await pendingPositionSave?.value
    guard !Task.isCancelled, let selected else { return }
    let ticket = UUID()
    placeRequest = ticket
    listRequest = ticket
    if let access {
      let values = try? await access.storage.mediaPlaces(in: selected.id, access: access)
      if section == .books, timelinePreference == nil {
        let saved = try? await access.storage.finishedTimeline(access)
        if timelinePreference == nil { timelinePreference = saved }
      }
      if section == .books, self.access != nil,
        let lists = try? await access.storage.bookLists(in: selected.id, access: access),
        !Task.isCancelled, ticket == listRequest, !savingBook, lists != bookLists {
        bookLists = lists
        finishedSync = .stale
      }
      if !Task.isCancelled, ticket == placeRequest, let values, !places.elementsEqual(values) {
        positions = MediaPositions(values)
      }
    }
    if sync, ticket == listRequest { await loadFinished() }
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
    guard let selected, item.libraryID == selected.id, position.isFinite, position >= 0 else { return }
    placeRequest = nil
    positions.record(MediaPlace(id: item.id, position: position, savedAt: .now, pageCount: pageCount))
    if item.isBook {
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
    guard let selected, item.libraryID == selected.id, let place = positions[item.id], !place.prefersServer(item)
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
      pages.invalidate()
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
  private func invalidateBooks(keepingDirectory: Bool = false) {
    progressRequests.removeAll()
    readingFiles.invalidate()
    directoryRequest.cancel()
    readingRequest.cancel()
    finishedRequest.cancel()
    finishedSync = .stale
    if !keepingDirectory { bookDirectory = nil }
    directoryFailed = false
    reading = .pending
  }

  func reachedBookPage(_ page: Int, count: Int, for item: LibraryMedia) async {
    guard count > 1, page == count - 1, item.kind == .book, !isFinishedBook(item) else { return }
    await toggleBook(item, in: .finished)
  }

  func toggleBook(_ item: LibraryMedia, in list: ReadingList, removingOnly: Bool = false) async {
    guard !savingBook, section == .books, item.isBook, let library = selected,
      item.libraryID == library.id, !removingOnly || bookLists.contains(item.id, in: list) else { return }
    let owner = scope
    let adding = !bookLists.contains(item.id, in: list)
    if list == .finished, finishedRequest.isPending { await loadFinished() }
    guard owner == scope, !savingBook, !Task.isCancelled,
      adding != bookLists.contains(item.id, in: list) else { return }
    savingBook = true
    defer { if owner == scope { savingBook = false } }
    do {
      if list == .finished {
        if offlineBooks {
          try await updateLists(in: library) { $0.markOffline(item, finished: adding) }
        } else {
          let date = try await service.setBookFinished(item, in: library, value: adding, at: .now)
          guard owner == scope else { return }
          pages.invalidate()
          try await updateLists(in: library) { $0.mark(item.id, finished: adding, date: date) }
        }
      } else {
        try await updateLists(in: library) { lists in
          guard lists.contains(item.id, in: list) != adding else { return }
          lists.toggle(item.id, in: list)
        }
      }
      guard owner == scope else { return }
      if list == .finished {
        for feed in feeds + groups.allObjects where feed.query?.playback != .any { feed.markForRefresh() }
      }
    } catch {
      guard owner == scope, !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized { revoke() }
      else {
        notice = list == .finished && !offlineBooks
          ? "Couldn’t update Finished. Refresh Books and try again."
          : "Couldn’t update your reading list on this device."
      }
    }
  }

  private func updateLists(
    in library: MediaLibrary, _ update: @Sendable (inout BookLists) -> Void
  ) async throws {
    let owner = scope
    if let access {
      let value = try await access.storage.updateBookLists(in: library.id, access: access, update)
      guard owner == scope, !Task.isCancelled else { throw CancellationError() }
      bookLists = value
    } else {
      update(&bookLists)
    }
    listRequest = nil
  }

  func isFinishedBook(_ item: LibraryMedia) -> Bool {
    item.isBook && item.libraryID == selected?.id && bookLists.contains(item.id, in: .finished)
  }

  func finishedDate(for item: LibraryMedia) -> Date? {
    guard item.isBook, item.libraryID == selected?.id, let mark = bookLists.shared?[item.id],
      mark.pending == nil || isFinishedBook(item) else { return nil }
    return mark.date
  }

  private func sendPendingMarks(in library: MediaLibrary) async throws -> BookLists? {
    guard let access else { return nil }
    let saved = try await access.storage.bookLists(in: library.id, access: access)
    for (id, mark) in saved.shared ?? [:] {
      guard let pending = mark.pending else { continue }
      try Task.checkCancellation()
      let adding = saved.contains(id, in: .finished)
      do {
        let date = try await service.setBookFinished(
          id: id, kind: pending.kind, in: library, value: adding, at: mark.date)
        try Task.checkCancellation()
        pages.invalidate()
        try await updateLists(in: library) { lists in
          lists.confirm(id, pending: mark, date: date)
        }
      } catch ClientError.forbidden {
        try Task.checkCancellation()
        try await updateLists(in: library) { lists in
          if lists.shared?[id] == mark { lists.mark(id, finished: false, date: nil) }
        }
        notice = "A book is no longer available. Its Finished change couldn’t sync."
      } catch {
        if error as? ClientError == .unauthorized || Task.isCancelled { throw error }
      }
    }
    return saved
  }

  func loadFinished() async {
    guard section == .books, !offlineBooks, finishedSync != .current, !savingBook, let selected else { return }
    await finishedRequest.run { [self] in
      do {
        let attempted = try await sendPendingMarks(in: selected)
        let query = MediaQuery(library: selected, sort: .recent, playback: .played, projection: .progress)
        var offset = 0
        var marks: [String: BookLists.Mark] = [:]
        while true {
          try Task.checkCancellation()
          let page = try await pageReader.mediaPage(query, offset: offset)
          let previous = marks.count
          for book in page.items {
            guard book.isBook, book.played, book.libraryID == selected.id else { throw ClientError.invalidResponse }
            marks[book.id] = .init(date: book.lastPlayed)
          }
          guard let next = page.next else { break }
          guard next > offset, marks.count > previous else { throw ClientError.invalidResponse }
          offset = next
        }
        try Task.checkCancellation()
        try await updateLists(in: selected) { [marks] in $0.reconcile(marks, attempted: attempted) }
        finishedSync = bookLists.shared?.values.contains { $0.pending != nil } == true ? .failed : .current
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() }
        else { finishedSync = .failed }
      }
    }
  }

  func bookmarkLibrary(for selection: LibraryBookmarkSelection) -> MediaLibrary? {
    guard section == .books, selection.item.kind == .book,
      !offlineBooks || bookDownloads?.contains(selection.item) == true else { return nil }
    return libraries.first { $0.id == selection.item.libraryID }
  }

  func resolveBookmark(_ selection: LibraryBookmarkSelection) async throws -> (space: MediaSpace, book: LibraryMedia) {
    guard let library = bookmarkLibrary(for: selection), let access else { throw ClientError.forbidden }
    let owner = scope
    func check() async throws {
      try Task.checkCancellation()
      guard await access.storage.allowsReading(access, in: library.id), scope == owner,
        bookmarkLibrary(for: selection) == library else { throw CancellationError() }
      try Task.checkCancellation()
    }
    try await check()
    let book = try await service.verifiedItem(selection.item.id, kind: .book, in: library)
    try await check()
    let guide = try await access.storage.bookGuide(book, access: access)
    try await check()
    guard guide.marks.contains(selection.page) else { throw ClientError.forbidden }
    if selected == library { return (self, book) }
    let destination = MediaSpace(section: .books, service: service, access: access, bookDownloads: bookDownloads)
    await destination.open()
    try await check()
    guard let target = destination.libraries.first(where: { $0.id == library.id }) else {
      throw ClientError.forbidden
    }
    destination.select(target)
    await destination.loadPlaces(access)
    try await check()
    guard destination.selected == target else { throw CancellationError() }
    return (destination, book)
  }

  func readingFile(for item: LibraryMedia) async throws -> (file: ReadingFile, item: LibraryMedia) {
    let owner = scope
    guard section == .books, item.kind == .book else { throw ClientError.forbidden }
    if let bookDownloads, let url = try await bookDownloads.file(for: item),
      let saved = bookDownloads.savedItem(for: item) {
      guard !Task.isCancelled, owner == scope else { throw CancellationError() }
      return (ReadingFile(url, temporary: false), saved)
    }
    guard !Task.isCancelled, owner == scope else { throw CancellationError() }
    let file = try await readingFiles.open(item) { [service] in try await service.document(item) }
    guard !Task.isCancelled, owner == scope else { throw CancellationError() }
    return (file, item)
  }

  func bookmarks(in roots: [MediaLibrary]) async throws -> [LibraryBookBookmarks] {
    guard section == .books, let access, roots == libraries else { throw CancellationError() }
    let owner = scope
    let result = try await LibraryBookBookmarks.load(libraries: roots, from: pageReader, access: access)
    guard !Task.isCancelled, roots == libraries, owner == scope else { throw CancellationError() }
    return result
  }

  func loadBookDirectory(refresh: Bool = false) async {
    guard section == .books, !offlineBooks, let selected,
      refresh || bookDirectory == nil || directoryRequest.isPending else { return }
    await directoryRequest.run { [self] in
      directoryFailed = false
      do {
        let value = try await BookDirectory.load(selected, from: pageReader)
        guard !Task.isCancelled else { return }
        let firstLoad = bookDirectory == nil
        bookDirectory = value
        if firstLoad, search.hasCurrentPage, search.items.isEmpty, search.query?.canMatchBookTitles == true {
          search.markForRefresh()
        }
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() }
        else if bookDirectory == nil { directoryFailed = true }
        else { notice = "Couldn’t refresh book details. Your previous results are still here." }
      }
    }
  }

  func loadReading() async {
    guard section == .books, let selected else { return }
    if case .ready = reading { return }
    await readingRequest.run { [self] in
      reading = .pending
      do {
        let request = MediaQuery(library: selected, sort: .recent, kind: .audioBook, playback: .resume,
          projection: .progress)
        var result: [ServerProgress] = []
        var seen = Set<String>()
        var offset = 0
        while true {
          try Task.checkCancellation()
          let page = try await pageReader.mediaPage(request, offset: offset)
          try Task.checkCancellation()
          let before = seen.count
          for item in page.items {
            guard item.libraryID == selected.id, item.kind == .audioBook else { throw ClientError.invalidResponse }
            if seen.insert(item.id).inserted { result.append(ServerProgress(item)) }
          }
          guard let next = page.next else { break }
          guard next > offset, seen.count > before else { throw ClientError.invalidResponse }
          offset = next
        }
        if !Task.isCancelled { reading = .ready(result) }
      } catch {
        guard !Task.isCancelled else { return }
        if denied(error) { revoke() } else { reading = .failed }
      }
    }
  }

  private func selectBooks(_ query: inout MediaQuery) {
    switch query.bookTab {
    case .reading:
      let remote: [ServerProgress] = switch reading {
      case .ready(let progress): progress
      case .pending, .failed: shelfItems(.resume).map(ServerProgress.init)
      }
      query.selection = positions.readingIDs(including: remote, excluding: bookLists.finished)
    case .wanted: query.selection = bookLists.wanted
    case .finished: query.selection = bookLists.finished
    case .all, .audio, .years, .genres, .bookmarks: break
    }
    if let format = query.bookFormat {
      let matches = bookDirectory?.formats[format] ?? []
      query.selection = query.selection?.filter(Set(matches).contains) ?? matches
    }
    if let credit = query.credit {
      let matches = bookDirectory?.ids(for: credit) ?? []
      if let selection = query.selection, query.bookTab == .finished {
        query.selection = selection.filter(Set(matches).contains)
      } else {
        query.selection = query.selection.map { matches.filter(Set($0).contains) } ?? matches
      }
    }
  }
}
