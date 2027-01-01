import Foundation
import Observation

@MainActor @Observable final class MusicBrowser {
  private(set) var libraries: [MusicLibrary] = []
  private(set) var libraryID: String?
  private(set) var category: MusicCategory = .albums
  private(set) var windows: [MusicCategory: CatalogWindow] = [:]
  private(set) var browsePreferences = CatalogBrowsePreferences()
  @ObservationIgnored private weak var preferenceOwner: MusicBrowser?
  private final class Child {
    weak var browser: MusicBrowser?
    init(_ browser: MusicBrowser) { self.browser = browser }
  }
  @ObservationIgnored private var preferenceChildren: [Child] = []
  @ObservationIgnored private var scopedChildren: [Child] = []
  private func retireChildren() {
    let children = scopedChildren
    scopedChildren = []
    for child in children { child.browser?.retire() }
  }
  @ObservationIgnored var preferencesChanged: (@MainActor (CatalogBrowsePreferences) -> Void)?
  private var preferenceRoot: MusicBrowser { preferenceOwner ?? self }
  @ObservationIgnored private lazy var ownedQueries = MusicQueries()
  var queries: MusicQueries { preferenceRoot.ownedQueries }
  var selectionHapticsEnabled: Bool {
    get { preferenceRoot.browsePreferences.selectionHaptics ?? true }
    set {
      guard self === preferenceRoot, ownerIsCurrent(), newValue != selectionHapticsEnabled else { return }
      browsePreferences.selectionHaptics = newValue
      preferencesChanged?(browsePreferences)
    }
  }
  var mediaMode: MediaMode {
    get { preferenceRoot.browsePreferences.mediaMode }
    set {
      guard self === preferenceRoot, ownerIsCurrent(), newValue != mediaMode else { return }
      browsePreferences.mediaMode = newValue
      preferencesChanged?(browsePreferences)
    }
  }
  var homeLayout: HomeLayout { preferenceRoot.browsePreferences.home ?? HomeLayout() }
  func setHomeLayout<Item: HomeShelfID>(_ value: ShelfLayout<Item>, scope expected: UUID) {
    guard scope == expected, metadataIsCurrent, self === preferenceRoot,
      value != (browsePreferences[keyPath: Item.preference] ?? ShelfLayout()) else {
      return
    }
    var updated = browsePreferences
    updated[keyPath: Item.preference] = value == ShelfLayout() ? nil : value
    applyPreferences(updated)
    preferencesChanged?(updated)
  }
  var options: CatalogBrowseOptions {
    isSearch ? CatalogBrowseOptions() : preferenceRoot.browsePreferences.options(for: category)
  }
  func selectOptions(_ value: CatalogBrowseOptions, fromShelf: Bool = false) {
    guard ownerIsCurrent(), !isSearch, value.isValid(for: category), value != options,
      preferenceRoot.ownerIsCurrent()
    else { return }
    let root = preferenceRoot
    var updated = root.browsePreferences
    updated.accept(value, for: category)
    if self === root, !fromShelf, value.favoritesOnly, !options.favoritesOnly, let library = authorizedLibrary {
      var choices = updated.favoriteCategories ?? FavoriteCategories()
      choices.select(category, in: library)
      updated.favoriteCategories = choices
    }
    root.applyPreferences(updated)
    root.preferencesChanged?(updated)
  }
  private func updateFavoriteCategories(_ change: (inout FavoriteCategories) -> Void) {
    guard self === preferenceRoot, ownerIsCurrent() else { return }
    let before = browsePreferences.favoriteCategories ?? FavoriteCategories()
    var choices = before
    change(&choices)
    guard choices != before else { return }
    browsePreferences.favoriteCategories = choices
    preferencesChanged?(browsePreferences)
  }
  func restorePreferencesAfterReconnect(_ latest: CatalogBrowsePreferences, libraries: Set<String>) {
    guard self === preferenceRoot, ownerIsCurrent() else { return }
    var restored = latest
    restored.favoriteCategories?.retain(libraries)
    browsePreferences = restored
    if restored != latest { preferencesChanged?(restored) }
  }
  private func applyPreferences(_ value: CatalogBrowsePreferences) {
    guard browsePreferences != value else { return }
    let previous = browsePreferences
    browsePreferences = value
    invalidatePreferences(from: previous, to: value)
    preferenceChildren.removeAll { $0.browser == nil }
    for child in preferenceChildren {
      child.browser?.invalidatePreferences(from: previous, to: value)
    }
  }
  private func invalidatePreferences(
    from old: CatalogBrowsePreferences, to new: CatalogBrowsePreferences
  ) {
    guard !isSearch, ownerIsCurrent() else { return }
    for category in MusicCategory.allCases
    where old.options(for: category) != new.options(for: category) {
      windows[category] = nil
    }
    if old.options(for: category) != new.options(for: category) {
      listingTask?.cancel()
      request = UUID()
      loadListing()
    }
  }
  private enum YearChoices {
    case idle, loading(Task<Void, Never>), ready(CatalogYearFacet), failed
  }
  private var yearChoices = YearChoices.idle
  var yearsLoading: Bool {
    if case .loading = yearChoices { return true }
    return false
  }
  var yearsError: Bool {
    if case .failed = yearChoices { return true }
    return false
  }
  var releaseYears: CatalogYearFacet? {
    guard !isSearch, category != .artists, metadataIsCurrent, authorizedLibrary != nil,
      case .ready(let years) = yearChoices
    else { return nil }
    return years
  }
  func loadYears(scope expected: UUID) {
    guard scope == expected, ownerIsCurrent(), !isSearch, category != .artists,
      let service, let library = authorizedLibrary
    else { return }
    switch yearChoices {
    case .loading, .ready: return
    case .idle, .failed: break
    }
    let task = Task { [weak self, queries] in
      let result: Result<CatalogYearFacet, Error>
      do {
        try Task.checkCancellation()
        result = .success(try await queries.years.read(library, policy: .concurrent) {
          try await service.catalogYears(library: library)
        })
      } catch {
        result = .failure(error)
      }
      guard !Task.isCancelled, let self, self.metadataIsCurrent(scope: expected, library: library)
      else { return }
      switch result {
      case .success(let years): self.yearChoices = .ready(years)
      case .failure(let error):
        if !self.rejectAuthorization(error) { self.yearChoices = .failed }
      }
    }
    yearChoices = .loading(task)
  }
  private func retireYears() {
    if case .loading(let task) = yearChoices { task.cancel() }
    yearChoices = .idle
  }
  private var acceptedArtistMetadata: MusicItem?
  var metadataIsCurrent: Bool { service != nil && ownerIsCurrent() }
  func metadataIsCurrent(scope expected: UUID, library: String?) -> Bool {
    guard scope == expected, metadataIsCurrent, let library else { return false }
    return authorizedLibrary == library
  }
  var artistMetadata: MusicItem? { metadataIsCurrent ? acceptedArtistMetadata : nil }
  private(set) var artistMetadataState = ArtistMetadataState.loading
  private(set) var appearancePage: ArtistAppearancePage?
  private(set) var appearanceFailure: Int?
  private(set) var appearancesLoading = false
  @ObservationIgnored private var appearanceRequest = UUID()
  func loadAppearances(at offset: Int = 0) async {
    guard !Task.isCancelled, offset >= 0, category == .albums, let artistID, let service,
      let library = authorizedLibrary, metadataIsCurrent
    else { return }
    let owner = scope
    let token = UUID()
    appearanceRequest = token
    let query = CatalogQuery(
      library: library, category: .songs, offset: offset, artist: artistID, appearancesOnly: true)
    let policy = query.displayPolicy(force: appearanceFailure == offset)
    let seed = policy == .browse && appearancePage == nil ? queries.pages.cached(query) : nil
    if let seed { appearancePage = ArtistAppearancePage(seed, offset: offset) }
    appearancesLoading = true
    appearanceFailure = nil
    defer { if appearanceRequest == token { appearancesLoading = false } }
    do {
      let page = try await queries.page(query, from: service, policy: policy)
      guard appearanceRequest == token, metadataIsCurrent(scope: owner, library: library),
        !Task.isCancelled
      else { return }
      if seed != page { appearancePage = ArtistAppearancePage(page, offset: offset) }
    } catch {
      guard appearanceRequest == token, metadataIsCurrent(scope: owner, library: library),
        !Task.isCancelled
      else { return }
      if !rejectAuthorization(error) { appearanceFailure = offset }
    }
  }
  private(set) var recentPhase = RecentAlbumPhase.unread
  @ObservationIgnored var openingHome: HomeOpening?
  func dashboardSections(recommendations: AlbumRecommendations?) -> [HomeSection] {
    let count = recentPhase == .failed ? 1 : max(recentPlaceholderCount, recentAlbums.count)
    return homeLayout.reserved(recentCount: count).filter { section in
      switch section {
      case .gems: recommendations?.shelfGems.isEmpty != true
      case .rediscover: recommendations?.shelfRediscover.isEmpty != true
      case .standalone: recommendations?.standalone.isEmpty != true
      case .favorites: shelves[.favorites]?.settledEmpty != true
      case .playlists: playlistIndex.error != nil || playlistIndex.items?.isEmpty != true
      case .recent, .forYou, .discover, .artists, .genres, .listening: true
      }
    }
  }

  func hasEmptyMusicHome(_ music: MusicDiscovery) -> Bool {
    guard homeLayout.visible.contains(.discover), music.daily.isEmpty, recentAlbums.isEmpty,
      shelves[.discover]?.settledEmpty == true, shelves[.discover]?.loading == false,
      recentPhase != .failed, homeGenres.items.isEmpty, homeGenres.error == nil,
      playlistIndex.items?.isEmpty != false, playlistIndex.error == nil
    else { return false }
    return shelves.values.allSatisfy { $0.items.isEmpty && $0.error == nil }
  }
  var recentPlaceholderCount: Int {
    if recentPhase == .unread, let openingHome {
      return openingHome.recentCount(in: libraryID)
    }
    return recentPhase.placeholderCount ?? recentAlbums.count
  }
  private(set) var recentHistory: [MusicItem] = []
  var recentAlbums: ArraySlice<MusicItem> { recentHistory.prefix(RecentAlbumPhase.homeLimit) }
  @ObservationIgnored private var recentRequest = UUID()
  private(set) var shelves: [CatalogShelf: HomeShelfState<MusicItem>] = [:]
  private(set) var homeGenres = HomeShelfState<HomeGenre>(loading: false)
  @ObservationIgnored private var genreTask: Task<Void, Never>?
  @ObservationIgnored private var genreRequest = UUID()
  private(set) var playlistIndex = MusicPlaylistIndex()
  private var playlistDetails = PlaylistDetailCache()
  private let catalogSnapshot: CatalogSnapshotAccess?
  private let favoriteShelf: FavoriteShelf
  @ObservationIgnored private var favoriteStates = NSMapTable<NSString, MusicFavorite>.strongToWeakObjects()
  private(set) var favoriteAddition: UUID?
  private(set) var nextFavoriteOffset: Int?
  private(set) var timelineCatalog = MusicTimelineCatalog()
  private(set) var favoriteTimelineCatalog = MusicTimelineCatalog()
  enum LibraryPresentation { case catalog, timeline }
  var libraryPresentation = LibraryPresentation.catalog
  enum LibraryCollection: String, CaseIterable {
    case playlists = "Playlists", recent = "Recent", genres = "Genres"
  }
  private(set) var libraryCollection: LibraryCollection?
  private(set) var genreIndex = MusicGenreIndex()
  @ObservationIgnored private var genreIndexTask: Task<Void, Never>?
  var timelineFavoritesOnly: Bool { options.favoritesOnly }
  var activeTimeline: MusicTimelineCatalog {
    timelineFavoritesOnly ? favoriteTimelineCatalog : timelineCatalog
  }
  func loadTimeline(scope owner: UUID) async {
    guard let library = authorizedLibrary, metadataIsCurrent(scope: owner, library: library),
      !isSearch, artistID == nil, let service
    else { return }
    let favorites = timelineFavoritesOnly
    let model = activeTimeline
    var initial: [MusicItem] = []
    if !favorites, resultsAreCurrent, category != .songs {
      if let anchor = window.anchor, let index = window.index(of: anchor) {
        initial.append(window.items[index])
      }
      initial.append(contentsOf: window.items.prefix(40))
    }
    await model.load(
      library: library, favorites: favorites, snapshot: catalogSnapshot,
      initial: initial, first: category,
      current: { [weak self] in
        guard let self, self.metadataIsCurrent(scope: owner, library: library) else { return false }
        return self.activeTimeline === model
      },
      page: { [queries] in try await queries.page($0, from: service, policy: .concurrent) },
      reject: { [weak self] in self?.rejectAuthorization($0) == true })
  }
  @ObservationIgnored private var playlistMutation: UUID?
  @ObservationIgnored private var playlistRestore: Task<Void, Never>?
  @ObservationIgnored private var playlistWrite: (library: String?, task: Task<Void, Never>)?
  private let playlistReads = QueryCache<String, PlaylistContents>(capacity: 0)
  private let playlistIndexes = QueryCache<UUID, Bool>(capacity: 0)
  @ObservationIgnored private var playlistsUpdated: ContinuousClock.Instant?
  private(set) var scope = UUID()
  private(set) var loadingLibraries = false
  private(set) var libraryError: String?
  var searchText = ""
  private(set) var isSearch = false
  private(set) var searchCategory: MusicCategory?
  private var searchOrder: [MusicCategory] = [.songs, .albums, .artists]
  private var searchOrderQuery: String?
  private var service: (any MusicCatalogServing)?
  @ObservationIgnored private var request = UUID()
  @ObservationIgnored private(set) var listingTask: Task<Void, Never>?
  @ObservationIgnored private var dashboardTasks: [CatalogShelf: Task<Void, Never>] = [:]
  @ObservationIgnored private var dashboardRequests: [CatalogShelf: UUID] = [:]
  private let dashboardRefresh = QueryCache<UUID, Void>(capacity: 0)

  private func retireDashboard() {
    dashboardRefresh.clear()
    genreTask?.cancel()
    genreTask = nil
    genreRequest = UUID()
    homeGenres = HomeShelfState(loading: false)
    for task in dashboardTasks.values { task.cancel() }
    nextFavoriteOffset = nil
    dashboardTasks = [:]
    dashboardRequests = [:]
  }
  @ObservationIgnored var readSearchHistory: (@MainActor (String) async -> [RecentSearchIdentity])?
  @ObservationIgnored var changeSearchHistory: (@MainActor (RecentSearchIdentity, Bool) -> Void)?
  private var searchRecentIDs: [RecentSearchIdentity] = []
  private var searchRecentItems: [RecentSearchIdentity: MusicItem] = [:]
  private enum HistoryRead {
    case idle, loading(UUID, Task<Void, Never>, retrying: [RecentSearchIdentity]), ready
    case retry([RecentSearchIdentity])

    var failed: [RecentSearchIdentity] {
      switch self {
      case .retry(let ids), .loading(_, _, let ids): ids
      case .idle, .ready: []
      }
    }
  }
  private var historyRead = HistoryRead.idle
  var searchRecentsLoading: Bool {
    if case .loading = historyRead { return true }
    return false
  }
  var searchRecentsNeedRetry: Bool {
    guard metadataIsCurrent, normalizedSearch.isEmpty else { return false }
    return historyRead.failed.contains { searchIncludes($0.category) }
  }
  var searchRecents: [MusicItem] {
    guard isSearch, metadataIsCurrent, let library = authorizedLibrary else { return [] }
    return searchRecentIDs.compactMap { id in
      guard id.library == library, searchIncludes(id.category) else { return nil }
      return searchRecentItems[id]
    }
  }
  private func searchIncludes(_ category: MusicCategory) -> Bool {
    searchCategory == nil || searchCategory == category
  }
  private func searchIdentity(_ item: MusicItem, library: String) -> RecentSearchIdentity? {
    guard let category = item.catalogCategory, searchIncludes(category) else { return nil }
    return RecentSearchIdentity(library: library, category: category, id: item.id)
  }
  private func cancelHistoryRead() {
    if case .loading(_, let task, _) = historyRead { task.cancel() }
    historyRead = .idle
  }
  @discardableResult func performSearchAction(
    scope owner: UUID, library: String?, query: String, item: @autoclosure () -> MusicItem,
    action: () -> Void
  ) -> Bool {
    guard !Task.isCancelled, isSearch, metadataIsCurrent(scope: owner, library: library),
      normalizedSearch == query, let library
    else { return false }
    let value = item()
    guard let identity = searchIdentity(value, library: library),
      query.isEmpty
        ? searchRecentItems[identity] == value
        : searchWindow(identity.category).items.contains(value)
    else { return false }
    let failed = historyRead.failed
    cancelHistoryRead()
    searchRecentIDs.removeAll { $0 == identity }
    searchRecentIDs.insert(identity, at: 0)
    searchRecentIDs = Array(searchRecentIDs.prefix(RecentSearchIdentity.limit))
    searchRecentItems[identity] = value
    let retained = Set(searchRecentIDs)
    searchRecentItems = searchRecentItems.filter { retained.contains($0.key) }
    let pending = failed.filter { retained.contains($0) && $0 != identity }
    if !pending.isEmpty { historyRead = .retry(pending) }
    changeSearchHistory?(identity, false)
    action()
    return true
  }
  func removeSearchRecent(_ item: @autoclosure () -> MusicItem, scope owner: UUID, library: String?)
  {
    guard !Task.isCancelled, isSearch, metadataIsCurrent(scope: owner, library: library),
      normalizedSearch.isEmpty, let library, let identity = searchIdentity(item(), library: library),
      searchRecentIDs.contains(identity)
    else { return }
    cancelHistoryRead()
    searchRecentIDs.removeAll { $0 == identity }
    searchRecentItems[identity] = nil
    changeSearchHistory?(identity, true)
    loadSearchRecents()
  }
  @discardableResult func loadSearchRecents() -> Task<Void, Never>? {
    guard isSearch, normalizedSearch.isEmpty, metadataIsCurrent, !Task.isCancelled,
      let library = authorizedLibrary, let service, let readSearchHistory
    else { return nil }
    let retry: [RecentSearchIdentity]?
    switch historyRead {
    case .idle: retry = nil
    case .retry(let failed): retry = failed
    case .loading, .ready: return nil
    }
    let owner = scope
    let token = UUID()
    let task = Task { [weak self] in
      guard let self else { return }
      defer {
        if case .loading(let id, _, _) = self.historyRead, id == token {
          self.historyRead = retry.map(HistoryRead.retry) ?? .idle
        }
      }
      guard !Task.isCancelled, self.metadataIsCurrent(scope: owner, library: library) else { return }
      if retry == nil {
        let ids = await readSearchHistory(library)
        guard !Task.isCancelled, self.metadataIsCurrent(scope: owner, library: library) else { return }
        self.searchRecentIDs = Array(ids.filter { $0.library == library }.prefix(RecentSearchIdentity.limit))
      }
      let retained = Set(self.searchRecentIDs)
      var items = self.searchRecentItems.filter { retained.contains($0.key) }
      let missing = retry ?? self.searchRecentIDs.filter { items[$0] == nil }
      do {
        let batches = try await service.recentSearchResults(missing, library: library, queries: self.queries)
        guard !Task.isCancelled, self.metadataIsCurrent(scope: owner, library: library) else { return }
        var failed: [RecentSearchIdentity] = []
        for batch in batches {
          switch batch {
          case .retry(let ids): failed += ids
          case .loaded(let rows):
            for row in rows {
              if let id = missing.first(where: { $0.id == row.id && $0.category.itemType == row.kind }) {
                items[id] = row
              }
            }
          }
        }
        self.searchRecentItems = items
        self.historyRead = failed.isEmpty ? .ready : .retry(failed)
      } catch {
        guard !Task.isCancelled, self.metadataIsCurrent(scope: owner, library: library) else { return }
        self.rejectAuthorization(error)
      }
    }
    historyRead = .loading(token, task, retrying: retry ?? [])
    return task
  }
  private func retireSearchRecents() {
    cancelHistoryRead()
    searchRecentIDs = []
    searchRecentItems = [:]
  }
  private var started = false
  var awaitingMusicLibrary: Bool {
    authorizedLibrary == nil && libraryError == nil && (!started || loadingLibraries)
  }
  private struct RootAdmission: Sendable {
    let parentScope: UUID
    let acceptedScope: UUID
    let removed: Set<String>
  }
  @ObservationIgnored private var rootLoad: Task<RootAdmission?, Never>?
  private var artistID: String?
  private var ownerIsCurrent: @MainActor () -> Bool = { true }
  var authorizationFailed: (@MainActor (ClientError) -> Void)?
  var librariesAdmitted: (@MainActor (Set<String>) -> Void)?
  @ObservationIgnored var initialOfflineFallback: (@MainActor () -> OfflineCatalog?)?
  init(
    service: any MusicCatalogServing,
    isCurrent: @escaping @MainActor () -> Bool = { true },
    preferences: CatalogBrowsePreferences = CatalogBrowsePreferences(),
    catalogSnapshot: CatalogSnapshotAccess? = nil
  ) {
    self.service = service
    self.catalogSnapshot = catalogSnapshot
    favoriteShelf = FavoriteShelf(catalogSnapshot)
    ownerIsCurrent = isCurrent
    browsePreferences = preferences
    if let offline = service as? OfflineCatalog { useDownloads(offline) }
  }
  var window: CatalogWindow {
    guard service != nil, ownerIsCurrent() else { return CatalogWindow() }
    return windows[category] ?? CatalogWindow()
  }
  var normalizedSearch: String {
    String(searchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
  }
  var authorizedLibrary: String? {
    guard ownerIsCurrent(), let libraryID, libraries.contains(where: { $0.id == libraryID }) else {
      return nil
    }
    return libraryID
  }
  var resultsAreCurrent: Bool {
    window.loaded && window.query == normalizedSearch && window.options == options
  }
  private func useDownloads(_ offline: OfflineCatalog) {
    service = offline
    libraries = offline.libraries
    libraryID = offline.libraries.first?.id
    started = true
  }
  func startupDiscoveryHandler(for section: MediaSection) -> (@MainActor (Result<Void, Error>) -> Void)? {
    guard initialOfflineFallback != nil, mediaMode == .collection(section) else { return nil }
    let owner = scope
    return { [weak self] result in
      guard let self, self.metadataIsCurrent, self.scope == owner,
        self.mediaMode == .collection(section) else { return }
      self.finishInitialDiscovery(result)
    }
  }
  @discardableResult
  private func finishInitialDiscovery(_ result: Result<Void, Error>) -> Bool {
    guard let fallback = initialOfflineFallback else { return false }
    guard case .failure(let error) = result, OfflineCatalog.allowsFallback(error) else {
      initialOfflineFallback = nil
      return false
    }
    guard !loadingLibraries else { return false }
    initialOfflineFallback = nil
    guard let offline = fallback() else { return false }
    useDownloads(offline)
    return true
  }
  func start() async {
    guard mediaMode == .music else { return }
    guard ownerIsCurrent() else {
      retire()
      return
    }
    let owner = scope
    if started {
      let admission = await rootLoad?.value
      guard ownerIsCurrent(), !Task.isCancelled,
        scope == owner || (admission?.parentScope == owner && admission?.acceptedScope == scope)
      else { return }
      if started { return }
    }
    await loadBrowseLibraries(refresh: false, owner: owner)
  }
  func prepareSavedQueueLibraries() async throws {
    guard await loadRoots(refresh: false) != nil else {
      try Task.checkCancellation()
      throw ClientError.unavailable
    }
    try Task.checkCancellation()
    guard ownerIsCurrent() else { throw CancellationError() }
  }
  func admitPlaybackLibrary(_ library: String) async -> Bool {
    guard !library.isEmpty, await loadRoots(refresh: false) != nil,
      !Task.isCancelled, ownerIsCurrent()
    else { return false }
    return libraries.contains { $0.id == library }
  }
  private func loadRoots(refresh: Bool) async -> RootAdmission? {
    guard let service, ownerIsCurrent(), !Task.isCancelled else { return nil }
    if let rootLoad, loadingLibraries || (!refresh && libraryError == nil) {
      return await rootLoad.value
    }
    retireYears()
    if refresh { queries.invalidate() }
    loadingLibraries = true
    libraryError = nil
    let work = Task { [weak self] () -> RootAdmission? in
      do {
        let roots = try await service.musicLibraries(refresh: true)
        guard let self, self.ownerIsCurrent(), !Task.isCancelled else {
          return nil
        }
        let removed = Set(self.libraries.map(\.id)).subtracting(roots.map(\.id))
        self.finishInitialDiscovery(.success(()))
        let parentScope = self.scope
        if !removed.isEmpty {
          self.invalidateLibraryScope()
          self.favoriteStates = .strongToWeakObjects()
          for key in self.windows.keys { self.windows[key]?.loading = false }
          if !roots.contains(where: { $0.id == self.libraryID }) {
            self.started = false
            self.libraryID = nil
            self.clearLibraryContent()
          }
        }
        let admission = RootAdmission(
          parentScope: parentScope, acceptedScope: self.scope, removed: removed)
        self.libraries = roots
        let authorized = Set(roots.map(\.id))
        if !(service is OfflineCatalog) {
          self.updateFavoriteCategories { $0.retain(authorized) }
        }
        self.librariesAdmitted?(authorized)
        self.updatePlaylistStorage {
          try await $0.storage.retainCatalogLibraries(authorized, access: $0)
        }
        if !removed.isEmpty, let library = self.authorizedLibrary {
          self.restoreSavedPlaylists(library)
        }
        self.loadingLibraries = false
        if !removed.isEmpty {
          self.libraryRetired?()
          self.librariesRevoked?(removed)
        }
        return admission
      } catch {
        guard let self, self.ownerIsCurrent(), !Task.isCancelled else {
          return nil
        }
        self.loadingLibraries = false
        if self.finishInitialDiscovery(.failure(error)) {
          return RootAdmission(parentScope: self.scope, acceptedScope: self.scope, removed: [])
        }
        if !self.rejectAuthorization(error) {
          self.libraryError = "Music libraries couldn’t load. Try again."
        }
        return nil
      }
    }
    rootLoad = work
    return await work.value
  }
  func loadLibraries(refresh: Bool = true) async {
    await loadBrowseLibraries(refresh: refresh, owner: scope)
  }
  private func loadBrowseLibraries(refresh: Bool, owner: UUID) async {
    guard let admission = await loadRoots(refresh: refresh),
      scope == owner || (admission.parentScope == owner && admission.acceptedScope == scope),
      ownerIsCurrent(), !Task.isCancelled
    else { return }
    started = true
    if !admission.removed.isEmpty, libraries.contains(where: { $0.id == libraryID }) {
      loadListing()
      if !isSearch { loadDashboard(force: true) }
    }
    if !libraries.contains(where: { $0.id == libraryID }), let first = libraries.first {
      selectLibrary(first.id)
    }
  }
  @ObservationIgnored var libraryRetired: (@MainActor () -> Void)?
  @ObservationIgnored var librariesRevoked: (@MainActor (Set<String>) -> Void)?
  func selectLibrary(_ id: String, from source: UUID? = nil) {
    guard source == nil || source == scope, metadataIsCurrent,
      libraries.contains(where: { $0.id == id }), libraryID != id
    else {
      return
    }
    let owner = scope
    libraryRetired?()
    guard ownerIsCurrent(), scope == owner,
      libraries.contains(where: { $0.id == id }), libraryID != id
    else { return }
    #if DEBUG
      TransportCapture.shared.clear(retire: true)
    #endif
    invalidateLibraryScope()
    libraryID = id
    restoreSavedPlaylists(id)
    started = true
    clearLibraryContent()
    loadListing()
    if !isSearch { loadDashboard() }
  }
  func selectCollection(_ value: LibraryCollection) {
    guard self === preferenceRoot, metadataIsCurrent, libraryCollection != value else { return }
    leaveCollection()
    libraryCollection = value
    if value == .genres { loadGenreIndex(.more(0), scope: scope) }
  }

  private func leaveCollection() {
    guard libraryCollection != nil else { return }
    genreIndexTask?.cancel()
    genreIndexTask = nil
    genreIndex = MusicGenreIndex()
    libraryCollection = nil
  }

  func loadGenreIndex(_ request: MusicGenreIndex.Phase, scope owner: UUID) {
    guard owner == scope, libraryCollection == .genres,
      let offset = genreIndex.begin(request) else { return }
    genreIndexTask = Task { [weak self] in
      let page = try? await self?.libraryGenres(
        offset: offset, scope: owner, retry: request == .failed(offset))
      guard let self, !Task.isCancelled, self.scope == owner else { return }
      self.genreIndex.finish(page, offset: offset)
      self.genreIndexTask = nil
    }
  }

  func showLibraryShelf(_ shelf: HomeSection) {
    guard self === preferenceRoot, metadataIsCurrent, let library = authorizedLibrary else { return }
    switch shelf {
    case .listening, .forYou, .gems, .rediscover, .standalone: return
    case .recent: selectCollection(.recent)
    case .playlists: selectCollection(.playlists)
    case .genres: selectCollection(.genres)
    case .artists: showCatalog(.artists, favoritesOnly: false)
    case .discover: showCatalog(.albums, favoritesOnly: false)
    case .favorites:
      let choices = browsePreferences.favoriteCategories ?? FavoriteCategories()
      showCatalog(choices.opening(in: library, items: shelves[.favorites]?.items ?? []), favoritesOnly: true)
    }
    libraryPresentation = .catalog
  }

  func setFavoritesOnly(_ enabled: Bool) {
    var updated = options
    updated.favoritesOnly = enabled
    selectOptions(updated)
  }

  func resetBrowseOptions() {
    guard metadataIsCurrent, libraryCollection == nil else { return }
    selectOptions(CatalogBrowseOptions())
  }

  func setReleaseYears(_ range: CatalogYearRange) {
    guard category != .artists else { return }
    var updated = options
    updated.years = range
    selectOptions(updated)
  }

  func selectCategory(_ value: MusicCategory) {
    if isSearch {
      selectSearchCategory(value)
      return
    }
    if options.favoritesOnly, let library = authorizedLibrary {
      updateFavoriteCategories { $0.select(value, in: library) }
    }
    showCatalog(value)
  }
  private func showCatalog(_ value: MusicCategory, favoritesOnly: Bool? = nil) {
    guard metadataIsCurrent else { return }
    leaveCollection()
    let changed = value != category
    if changed {
      listingTask?.cancel()
      request = UUID()
      category = value
      if value == .artists, yearsLoading { retireYears() }
      for key in windows.keys { windows[key]?.loading = false }
    }
    if let favoritesOnly, options.favoritesOnly != favoritesOnly || !options.years.isAll {
      selectOptions(CatalogBrowseOptions(sort: options.sort, favoritesOnly: favoritesOnly), fromShelf: true)
    } else if changed {
      loadListing()
    }
  }
  func updateSearchText(_ value: String) {
    guard searchText != value else { return }
    searchText = value
    if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { loadSearchRecents() }
    searchChanged()
  }
  func searchChanged() {
    if isSearch { loadSearch(debounce: true) } else { loadListing(debounce: true) }
  }
  func selectSearchCategory(_ value: MusicCategory?) {
    guard isSearch, searchCategory != value else { return }
    searchCategory = value
    if let value { category = value }
    loadSearch()
  }
  func seedSearch(
    _ value: String, category: MusicCategory, from source: MusicBrowser, scope owner: UUID
  ) -> Bool {
    guard !Task.isCancelled, isSearch, service != nil, ownerIsCurrent(),
      source.scope == owner, source.metadataIsCurrent,
      let library = source.authorizedLibrary, libraries.contains(where: { $0.id == library })
    else { return false }
    selectLibrary(library)
    searchText = value
    searchCategory = category
    self.category = category
    loadSearch()
    return true
  }
  func searchWindow(_ category: MusicCategory) -> CatalogWindow {
    guard isSearch, service != nil, ownerIsCurrent(), authorizedLibrary != nil else {
      return CatalogWindow()
    }
    let value = windows[category] ?? CatalogWindow()
    return value.query == normalizedSearch ? value : CatalogWindow()
  }
  var searchCategories: [MusicCategory] {
    guard isSearch, service != nil, ownerIsCurrent(), !normalizedSearch.isEmpty else { return [] }
    if let searchCategory { return [searchCategory] }
    return searchOrderQuery == normalizedSearch ? searchOrder : [.songs, .albums, .artists]
  }

  var visibleSearchCategories: [MusicCategory] {
    searchCategories.filter {
      let state = searchWindow($0)
      return !state.items.isEmpty || state.needsExplicitContinuation
        || (!state.loaded && (state.loading || state.error != nil))
    }
  }
  func needsSearchSkeleton(_ category: MusicCategory) -> Bool {
    let state = searchWindow(category)
    return !state.loaded && state.loading
  }
  private struct SearchPage: Sendable {
    let category: MusicCategory
    let result: Result<CatalogPage, ClientError>
  }
  func loadSearch(debounce: Bool = false, force: Bool = false) {
    guard isSearch else { return }
    guard ownerIsCurrent() else {
      retire()
      return
    }
    guard let service, let libraryID = authorizedLibrary else { return }
    listingTask?.cancel()
    let token = UUID()
    request = token
    let owner = scope
    let query = normalizedSearch
    if searchOrderQuery != query { searchOrderQuery = nil }
    for key in windows.keys {
      if windows[key]?.query != query { windows[key] = nil } else { windows[key]?.loading = false }
    }
    guard !query.isEmpty else {
      windows = [:]
      return
    }
    let categories = searchCategory.map { [$0] } ?? [.songs, .albums, .artists]
    let needed = categories.filter {
      force || windows[$0]?.loaded != true || windows[$0]?.error != nil
    }
    guard !needed.isEmpty else {
      establishSearchOrder(for: query)
      return
    }
    for selected in needed {
      let state = windows[selected] ?? CatalogWindow()
      state.query = query
      state.loading = true
      state.error = nil
      state.requestedOffset = 0
      windows[selected] = state
    }
    listingTask = Task { [weak self, queries] in
      do {
        if debounce { try await Task.sleep(for: .milliseconds(300)) }
        try Task.checkCancellation()
        await withTaskGroup(of: SearchPage.self) { group in
          for selected in needed {
            group.addTask {
              do {
                try Task.checkCancellation()
                let items = try await queries.page(
                  CatalogQuery(library: libraryID, category: selected, search: query),
                  from: service, policy: QueryPolicy.display(retain: false, refresh: force))
                return SearchPage(category: selected, result: .success(items))
              } catch {
                return SearchPage(
                  category: selected, result: .failure(error as? ClientError ?? .unavailable))
              }
            }
          }
          var completed: [SearchPage] = []
          for await result in group {
            guard let self, self.scope == owner, self.request == token, self.ownerIsCurrent(),
              self.normalizedSearch == query, !Task.isCancelled
            else {
              group.cancelAll()
              return
            }
            if case .failure(let error) = result.result, self.rejectAuthorization(error) {
              group.cancelAll()
              return
            }
            completed.append(result)
          }
          guard let self, self.scope == owner, self.request == token, self.ownerIsCurrent(),
            self.normalizedSearch == query, !Task.isCancelled
          else { return }
          var accepted = self.windows
          for result in completed {
            switch result.result {
            case .success(let items):
              let page = accepted[result.category] ?? CatalogWindow()
              page.accept(
                items.items, at: 0, query: query, rawCount: items.rawCount, replacing: force)
              accepted[result.category] = page
            case .failure:
              accepted[result.category]?.loading = false
              accepted[result.category]?.error = "Couldn’t load results. Try again."
            }
          }
          self.windows = accepted
          self.establishSearchOrder(for: query)
        }
      } catch {
      }
    }
  }
  private func establishSearchOrder(for query: String) {
    guard searchCategory == nil, searchOrderQuery != query else { return }
    let order: [MusicCategory] = [.songs, .albums, .artists]
    let exact = order.filter { category in
      windows[category]?.items.contains {
        $0.title.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
      } == true
    }
    searchOrder = exact + order.filter { !exact.contains($0) }
    searchOrderQuery = query
  }
  func setAnchor(_ id: String?, fraction: Double = 0, revision: UUID? = nil) {
    guard ownerIsCurrent(), revision == nil || revision == window.revision,
      window.anchor != id || window.anchorFraction != fraction, fraction.isFinite
    else { return }
    let state = window
    state.anchor = id
    state.anchorFraction = max(0, min(1, fraction))
    windows[category] = state
  }
  @discardableResult func boundaryVisibilityChanged(
    id: String, visible: Bool, scope: UUID, category: MusicCategory, query: String, revision: UUID,
    direction: CatalogPagingDirection
  ) -> Bool {
    guard ownerIsCurrent(), visible, self.scope == scope, self.category == category,
      window.query == query, window.revision == revision, resultsAreCurrent,
      direction != .stationary, window.loaded, !window.loading, window.error == nil,
      let index = window.index(of: id)
    else { return false }
    if direction == .earlier, index < 8, window.hasEarlier {
      loadEarlier()
      return true
    } else if direction == .later, index >= window.items.count - 8, window.hasNext {
      loadMore()
      return true
    }
    return false
  }
  func continueListing(
    _ direction: CatalogPagingDirection, scope: UUID, category: MusicCategory, query: String,
    revision: UUID
  ) {
    guard ownerIsCurrent(), !Task.isCancelled, self.scope == scope, normalizedSearch == query,
      let state = windows[category], state.query == query, state.revision == revision,
      state.loaded, !state.loading, state.error == nil, direction != .stationary
    else { return }
    if isSearch {
      guard searchIncludes(category) else { return }
      if searchCategory == nil { selectSearchCategory(category) }
    } else {
      guard self.category == category, state.options == options else { return }
    }
    if direction == .earlier { loadEarlier() } else { loadMore() }
  }
  func loadMore() {
    guard window.loaded, window.hasNext, !window.loading, window.error == nil else { return }
    loadListing(offset: window.nextOffset)
  }
  func loadEarlier() {
    guard window.hasEarlier, !window.loading, window.error == nil else { return }
    loadListing(offset: max(0, window.firstOffset - 40))
  }
  func retryListing() { loadListing(offset: window.requestedOffset, force: true) }
  func loadListing(offset: Int? = nil, debounce: Bool = false, force: Bool = false) {
    if force && category == .albums { queries.albums.invalidate(libraryID) }
    if isSearch, offset == nil {
      loadSearch(debounce: debounce, force: force)
      return
    }
    guard let service, let libraryID, ownerIsCurrent() else { return }
    let selected = category
    let options = self.options
    let query = normalizedSearch
    let state = windows[selected] ?? CatalogWindow()
    if !force, !debounce, offset == nil, state.query == query, state.options == options,
      state.loaded
    {
      return
    }
    listingTask?.cancel()
    let token = UUID()
    request = token
    let owner = scope
    let target = offset ?? 0
    if !force, state.query == query, state.options == options, let cached = state.pages[target] {
      state.accept(
        cached, at: target, query: query, options: options, rawCount: state.rawCounts[target])
      windows[selected] = state
      return
    }
    let key = CatalogQuery(
      library: libraryID, category: selected, offset: target, search: query,
      artist: artistID, options: options)
    let policy = key.displayPolicy(force: force)
    let seed = policy == .browse && !state.loaded ? queries.pages.cached(key) : nil
    if let seed {
      state.accept(seed.items, at: target, query: query, options: options, rawCount: seed.rawCount)
    }
    state.options = options
    state.loading = true
    state.error = nil
    state.requestedOffset = target
    windows[selected] = state
    listingTask = Task { [weak self, queries] in
      @MainActor func currentBrowser() -> MusicBrowser? {
        guard let self, self.scope == owner, self.request == token, self.ownerIsCurrent(),
          self.options == options, !Task.isCancelled
        else { return nil }
        return self
      }
      do {
        if debounce { try await Task.sleep(for: .milliseconds(300)) }
        try Task.checkCancellation()
        let result = try await queries.page(key, from: service, policy: policy)
        guard let self = currentBrowser() else { return }
        let page = self.windows[selected] ?? CatalogWindow()
        page.accept(
          result.items, at: target, query: query, options: options, rawCount: result.rawCount,
          replacing: target == 0 && (force || (seed != nil && seed != result)))
        self.windows[selected] = page
      } catch {
        guard let self = currentBrowser() else { return }
        if self.rejectAuthorization(error) { return }
        let page = self.windows[selected] ?? CatalogWindow()
        page.loading = false
        page.error = "This music couldn’t load. Try again."
        self.windows[selected] = page
      }
    }
  }
  @discardableResult func rejectAuthorization(_ error: Error) -> Bool {
    guard let reason = error as? ClientError, [.unauthorized, .forbidden].contains(reason) else {
      return false
    }
    updatePlaylistStorage { try await $0.storage.retainCatalogLibraries([], access: $0) }
    retireRoots()
    invalidateLibraryScope()
    favoriteStates = .strongToWeakObjects()
    clearLibraryContent()
    let removed = Set(libraries.map(\.id))
    libraries = []
    libraryID = nil
    updateFavoriteCategories { $0 = FavoriteCategories() }
    libraryError = "Your account can no longer access this music. Refresh libraries to continue."
    libraryRetired?()
    librariesRevoked?(removed)
    authorizationFailed?(reason)
    return true
  }
  func loadRecentAlbums(_ history: [String]?, scope expectedScope: UUID) async {
    guard scope == expectedScope, let service, let libraryID, ownerIsCurrent() else { return }
    let token = UUID()
    recentRequest = token
    guard let ids = history else {
      recentPhase = .failed
      return
    }
    guard !ids.isEmpty else {
      recentHistory = []
      recentPhase = .ready
      return
    }
    var seen = Set<String>()
    let ordered = ids.prefix(RecentAlbumPhase.historyLimit).filter { seen.insert($0).inserted }
    recentPhase = .fetching(min(RecentAlbumPhase.homeLimit, ordered.count))
    do {
      let rows = try await queries.page(
        CatalogQuery(library: libraryID, ids: ordered), from: service, policy: .concurrent).items
      guard scope == expectedScope, recentRequest == token, ownerIsCurrent(), !Task.isCancelled
      else { return }
      let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      recentHistory = ordered.compactMap { byID[$0] }
      recentPhase = .ready
    } catch {
      guard scope == expectedScope, recentRequest == token, ownerIsCurrent(), !Task.isCancelled
      else { return }
      if rejectAuthorization(error) { return }
      recentPhase = .failed
    }
  }
  func refreshHomeShelf(_ section: HomeSection, scope owner: UUID) async -> Bool {
    guard owner == scope, metadataIsCurrent, authorizedLibrary != nil, !Task.isCancelled else { return false }
    let success: Bool
    switch section {
    case .playlists:
      success = await loadPlaylistIndex(scope: owner, refresh: true)
    case .genres:
      if !homeGenres.loading { loadGenres(force: true) }
      let ticket = genreRequest
      await genreTask?.value
      success = ticket == genreRequest && homeGenres.loaded && homeGenres.error == nil
    case .artists, .discover, .favorites:
      guard let shelf = section.catalogShelf else { return false }
      if shelves[shelf]?.loading != true { loadShelf(shelf, force: true) }
      let ticket = dashboardRequests[shelf]
      await dashboardTasks[shelf]?.value
      success = ticket == dashboardRequests[shelf] && shelves[shelf]?.loaded == true && shelves[shelf]?.error == nil
    case .recent, .listening, .forYou, .gems, .rediscover, .standalone: return false
    }
    return success && owner == scope && metadataIsCurrent && !Task.isCancelled
  }

  func refreshDashboard(scope owner: UUID, visibleShelves: @escaping @MainActor () async -> Void) async {
    guard scope == owner, metadataIsCurrent, authorizedLibrary != nil else { return }
    try? await dashboardRefresh.read(owner, policy: .finishInBackground) { @MainActor [weak self] in
      guard let self, self.scope == owner, self.metadataIsCurrent, self.authorizedLibrary != nil else { return }
      self.loadDashboard(force: true)
      let shelves = Array(self.dashboardTasks.values)
      let genres = self.genreTask
      await visibleShelves()
      for task in shelves { await task.value }
      await genres?.value
    }
  }

  func loadDashboard(force: Bool = false) {
    if force {
      queries.albums.invalidate(libraryID)
      queries.invalidate()
    }
    for shelf in CatalogShelf.allCases
    where !homeLayout.hidden.contains(shelf.section) && (shelf != .artists || shelves[shelf] != nil)
    {
      loadShelf(shelf, force: force)
    }
    if force, !homeLayout.hidden.contains(.genres),
      homeGenres.loaded || homeGenres.loading || homeGenres.error != nil
    {
      loadGenres(force: true)
    }
  }
  func loadShelf(_ shelf: CatalogShelf, force: Bool = false) {
    guard force || (shelves[shelf]?.loaded != true && shelves[shelf]?.loading != true) else {
      return
    }
    requestShelf(shelf, offset: 0, force: force)
  }

  func moreFavorites(after id: String) {
    guard let offset = nextFavoriteOffset, let state = shelves[.favorites],
      state.items.last?.id == id, !state.loading, state.error == nil else { return }
    requestShelf(.favorites, offset: offset)
  }

  private func requestShelf(_ shelf: CatalogShelf, offset: Int, force: Bool = false) {
    guard let service, let library = authorizedLibrary else { return }
    dashboardTasks[shelf]?.cancel()
    let owner = scope
    let ticket = UUID()
    dashboardRequests[shelf] = ticket
    var value = shelves[shelf] ?? HomeShelfState<MusicItem>()
    value.loading = true
    value.error = nil
    shelves[shelf] = value
    let favoriteOffset = nextFavoriteOffset
    dashboardTasks[shelf] = Task { [weak self, favoriteShelf, queries] in
      var state = value
      var next: Int?
      var failure: Error?
      do {
        let query = CatalogQuery(library: library, category: shelf.category, offset: offset, shelf: shelf)
        if shelf == .favorites {
          (state.items, next) = try await favoriteShelf.musicPage(
            query, from: service, previous: value.items, nextOffset: favoriteOffset,
            queries: queries, refresh: force)
        } else {
          state.items = try await queries.page(
            query, from: service, policy: QueryPolicy.display(retain: false, refresh: force)).items
        }
        state.loaded = true
      } catch {
        failure = error
      }
      guard let self, self.scope == owner, self.ownerIsCurrent(),
        self.authorizedLibrary == library, self.dashboardRequests[shelf] == ticket,
        !Task.isCancelled
      else { return }
      self.dashboardTasks[shelf] = nil
      if let failure, self.rejectAuthorization(failure) { return }
      if shelf == .favorites, failure == nil { self.nextFavoriteOffset = next }
      state.loading = false
      state.error = failure != nil ? "Couldn’t refresh this shelf." : nil
      self.shelves[shelf] = state
    }
  }
  func loadGenres(force: Bool = false) {
    guard let library = authorizedLibrary, let service, metadataIsCurrent,
      force || (!homeGenres.loading && !homeGenres.loaded)
    else { return }
    genreTask?.cancel()
    let token = UUID()
    let owner = scope
    genreRequest = token
    homeGenres.loading = true
    homeGenres.error = nil
    genreTask = Task { [weak self, queries] in
      do {
        let genres = try await queries.homeGenres.read(library, policy: force ? .reload : .browse) {
          try await service.homeGenres(library: library)
        }
        guard let self, genreRequest == token, metadataIsCurrent(scope: owner, library: library),
          !Task.isCancelled
        else { return }
        homeGenres = HomeShelfState(items: genres, loading: false, loaded: true)
      } catch {
        guard let self, genreRequest == token, metadataIsCurrent(scope: owner, library: library),
          !Task.isCancelled, !rejectAuthorization(error)
        else { return }
        homeGenres.loading = false
        homeGenres.error = "Genres couldn’t refresh."
      }
    }
  }
  func libraryGenres(offset: Int, scope owner: UUID, retry: Bool = false) async throws -> MusicGenrePage {
    try await scopedPage(offset: offset, scope: owner) { service, library in
      let key = MusicQueries.Genres(library: library, offset: offset)
      let policy = QueryPolicy.display(retain: offset == 0, refresh: retry)
      return try await queries.genres.read(key, policy: policy) {
        try await service.libraryGenres(library: library, offset: offset)
      }
    }
  }
  func cachedGenreAlbums(_ genre: HomeGenre, offset: Int, scope owner: UUID) -> CatalogPage? {
    guard offset == 0, let library = authorizedLibrary, metadataIsCurrent(scope: owner, library: library)
    else { return nil }
    return queries.pages.cached(CatalogQuery(library: library, genreID: genre.id))
  }
  func genreAlbums(_ genre: HomeGenre, offset: Int, scope owner: UUID) async throws -> CatalogPage {
    try await scopedPage(offset: offset, scope: owner) { service, library in
      let query = CatalogQuery(library: library, offset: offset, genreID: genre.id)
      return try await queries.page(query, from: service, policy: query.displayPolicy(force: false))
    }
  }
  func albumCoverPage(offset: Int, scope owner: UUID) async throws -> CatalogPage {
    try await scopedPage(offset: offset, scope: owner) { service, library in
      let query = CatalogQuery(library: library, offset: offset, albumCoverTagsOnly: true)
      return try await queries.page(query, from: service, policy: query.displayPolicy(force: false))
    }
  }
  private func scopedPage<Page: Sendable>(
    offset: Int, scope owner: UUID,
    load: @MainActor (any MusicCatalogServing, String) async throws -> Page
  ) async throws -> Page {
    guard let service, let library = authorizedLibrary,
      metadataIsCurrent(scope: owner, library: library), !Task.isCancelled, offset >= 0
    else { throw CancellationError() }
    do {
      let page = try await load(service, library)
      guard metadataIsCurrent(scope: owner, library: library), !Task.isCancelled else {
        throw CancellationError()
      }
      return page
    } catch {
      guard metadataIsCurrent(scope: owner, library: library), !Task.isCancelled else {
        throw CancellationError()
      }
      _ = rejectAuthorization(error)
      throw error
    }
  }
  private func updatePlaylistStorage(
    replacingSnapshotFor library: String? = nil,
    _ change: @escaping @Sendable (CatalogSnapshotAccess) async throws -> Void
  ) {
    guard let catalogSnapshot else { return }
    let previous = playlistWrite?.task
    if let library, library == playlistWrite?.library { previous?.cancel() }
    let task = Task {
      await previous?.value
      guard !Task.isCancelled else { return }
      try? await change(catalogSnapshot)
    }
    playlistWrite = (library, task)
  }
  private func savePlaylistSnapshot(library: String) {
    guard catalogSnapshot != nil, playlistsUpdated != nil, let items = playlistIndex.items else {
      return
    }
    let details = playlistDetails.verifiedContents
    updatePlaylistStorage(replacingSnapshotFor: library) {
      try await $0.storage.savePlaylists(items, details: details, access: $0, library: library)
    }
  }
  private func restoreSavedPlaylists(_ library: String) {
    guard let catalogSnapshot else { return }
    let owner = scope
    let pendingWrite = playlistWrite?.task
    playlistIndex.restoring = true
    playlistRestore = Task { [weak self] in
      await pendingWrite?.value
      guard !Task.isCancelled else { return }
      let saved = try? await catalogSnapshot.storage.savedPlaylists(
        catalogSnapshot, library: library, scope: owner
      ) { [weak self] playlists in
        guard let self, self.metadataIsCurrent(scope: owner, library: library),
          !Task.isCancelled, self.playlistIndex.items == nil else { return }
        self.playlistIndex.items = playlists
      }
      guard let self, self.metadataIsCurrent(scope: owner, library: library), !Task.isCancelled
      else { return }
      if let saved {
        self.playlistIndex.items = saved.playlists
        self.playlistDetails = saved.details
      }
      self.playlistIndex.restoring = false
      self.playlistRestore = nil
    }
  }
  @discardableResult
  func loadPlaylistIndex(scope owner: UUID, refresh: Bool = false) async -> Bool {
    await playlistRestore?.value
    guard let library = authorizedLibrary, metadataIsCurrent(scope: owner, library: library),
      !Task.isCancelled
    else { return false }
    if !refresh, !playlistIndexes.isPending(owner), let playlistsUpdated,
      playlistsUpdated.duration(to: .now) < QueryLifetime.fresh { return true }
    let accepted = try? await playlistIndexes.read(owner, policy: .finishInBackground) { [weak self] in
      guard let self else { return false }
      return await self.verifyPlaylistIndex(scope: owner, library: library)
    }
    await playlistWrite?.task.value
    return accepted == true
  }
  private func verifyPlaylistIndex(scope owner: UUID, library: String) async -> Bool {
    guard metadataIsCurrent(scope: owner, library: library), !Task.isCancelled else { return false }
    let keepPrevious = playlistIndex.items != nil
    let started = ContinuousClock.now
    playlistIndex.loading = true
    playlistIndex.error = nil
    defer {
      if scope == owner && !Task.isCancelled { playlistIndex.loading = false }
    }
    do {
      let items = try await playlists(
        scope: owner,
        onSongs: { [weak self] id, tracks in
          guard let self, self.metadataIsCurrent(scope: owner, library: library),
            !Task.isCancelled, !self.playlistReads.isPending(id),
            !self.playlistDetails.verified(id, since: started)
          else { return }
          self.playlistDetails.insert(
            PlaylistContents(tracks, source: .init(id: id, library: library, scope: owner)))
        }
      ) { [weak self] partial in
        guard let self, !keepPrevious, self.metadataIsCurrent(scope: owner, library: library),
          !Task.isCancelled
        else { return }
        if self.playlistIndex.items != partial { self.playlistIndex.items = partial }
      }
      guard metadataIsCurrent(scope: owner, library: library), !Task.isCancelled else {
        return false
      }
      playlistIndex.items = items
      let ids = Set(items.map(\.id))
      playlistDetails.finishIndex(ids, started: started)
      playlistIndex.revision += 1
      playlistReads.clear { !ids.contains($0) }
      playlistsUpdated = .now
      savePlaylistSnapshot(library: library)
      return true
    } catch {
      guard metadataIsCurrent(scope: owner, library: library), !Task.isCancelled,
        !(error is CancellationError)
      else { return false }
      if error as? ClientError == .forbidden {
        playlistIndex.items = []
        updatePlaylistStorage { try await $0.storage.clearPlaylists($0, library: library) }
        playlistDetails = PlaylistDetailCache()
        playlistReads.clear()
      }
      playlistsUpdated = nil
      playlistIndex.error =
        (error as? ClientError)?.localizedDescription ?? "Couldn’t refresh playlists."
      return false
    }
  }
  func playlists(scope: UUID, onSongs: PlaylistSongsUpdate? = nil, onUpdate: PlaylistUpdate? = nil)
    async throws -> [MusicPlaylist]
  {
    try await readPlaylist(scope: scope) { service, library, current in
      let publish: PlaylistUpdate?
      if let onUpdate {
        publish = { @MainActor lists in
          guard current(), !Task.isCancelled else { return }
          onUpdate(lists)
        }
      } else {
        publish = nil
      }
      return try await service.playlists(
        library: library, isCurrent: current, onUpdate: publish, onSongs: onSongs)
    }
  }
  func cachedPlaylistContents(_ playlist: MusicPlaylist, scope: UUID) -> PlaylistContents? {
    guard metadataIsCurrent(scope: scope, library: authorizedLibrary) else { return nil }
    return playlistDetails.contents(for: playlist.id)
  }
  func acceptsPlaylist(_ source: PlaylistContents.Source) -> Bool {
    guard metadataIsCurrent(scope: source.scope, library: source.library),
      playlistIndex.permitsOpening(source.id)
    else { return false }
    let cached = playlistDetails.contents(for: source.id)
    return cached == nil || cached?.source.revision == source.revision
  }
  func playlistContents(_ playlist: MusicPlaylist, scope: UUID, refresh: Bool = false) async throws
    -> PlaylistContents
  {
    guard metadataIsCurrent(scope: scope, library: authorizedLibrary), !Task.isCancelled
    else { throw CancellationError() }
    await playlistRestore?.value
    guard metadataIsCurrent(scope: scope, library: authorizedLibrary), !Task.isCancelled
    else { throw CancellationError() }
    if !refresh, let cached = playlistDetails.contents(for: playlist.id) {
      if playlistIndexes.isPending(scope) || playlistDetails.contents(for: playlist.id, freshAt: .now) != nil {
        return cached
      }
      if playlistsUpdated == nil, playlistIndex.items != nil {
        if playlistIndex.error == nil {
          Task { await loadPlaylistIndex(scope: scope) }
        }
        return cached
      }
    }
    let contents = try await playlistReads.read(playlist.id, policy: .finishInBackground) { [weak self] in
      guard let self else { throw CancellationError() }
      return try await self.verifyPlaylist(playlist, scope: scope)
    }
    try Task.checkCancellation()
    guard metadataIsCurrent(scope: scope, library: contents.source.library) else {
      throw CancellationError()
    }
    return contents
  }
  private func verifyPlaylist(_ playlist: MusicPlaylist, scope: UUID) async throws -> PlaylistContents {
    let contents = try await readPlaylistContents(playlist, scope: scope)
    guard metadataIsCurrent(scope: scope, library: contents.source.library), !Task.isCancelled
    else { throw CancellationError() }
    playlistDetails.insert(contents)
    savePlaylistSnapshot(library: contents.source.library)
    return contents
  }
  private func readPlaylistContents(_ playlist: MusicPlaylist, scope: UUID) async throws
    -> PlaylistContents
  {
    do {
      let (tracks, library) = try await readPlaylist(scope: scope) { service, library, current in
        let tracks = try await service.playlistTracks(
          library: library, playlistID: playlist.id, isCurrent: current)
        return (tracks, library)
      }
      return PlaylistContents(
        tracks, source: .init(id: playlist.id, library: library, scope: scope))
    } catch ClientError.forbidden {
      if self.scope == scope {
        playlistDetails.remove(playlist.id)
        if let library = authorizedLibrary {
          updatePlaylistStorage { try await $0.storage.clearPlaylists($0, library: library) }
        }
        playlistIndexes.clear()
        playlistIndex.loading = false
        playlistIndex.items?.removeAll { $0.id == playlist.id }
        playlistsUpdated = nil
      }
      throw ClientError.forbidden
    }

  }
  private func readPlaylist<Value: Sendable>(
    scope owner: UUID,
    _ read: (any MusicCatalogServing, String, @escaping @MainActor @Sendable () -> Bool)
      async throws -> Value
  ) async throws -> Value {
    guard let service, let library = authorizedLibrary else { throw CancellationError() }
    let current: @MainActor @Sendable () -> Bool = { [weak self] in
      self?.metadataIsCurrent(scope: owner, library: library) == true
    }
    guard current(), !Task.isCancelled else { throw CancellationError() }
    do {
      let value = try await read(service, library, current)
      guard current(), !Task.isCancelled else { throw CancellationError() }
      return value
    } catch {
      guard current(), !Task.isCancelled else { throw CancellationError() }
      if error as? ClientError == .unauthorized { rejectAuthorization(error) }
      throw error
    }
  }
  func playlistActionBrowser(library: String) -> MusicBrowser? {
    guard metadataIsCurrent, libraries.contains(where: { $0.id == library }) else { return nil }
    if library == authorizedLibrary { return self }
    guard let child = searchBrowser() else { return nil }
    child.selectLibrary(library)
    return child
  }
  func playlistEditor(_ playlist: MusicPlaylist, scope: UUID) async throws -> PlaylistEditState {
    try await readPlaylist(scope: scope) { service, library, current in
      guard let editor = service as? any MusicPlaylistEditing else {
        throw PlaylistEditError.readOnly
      }
      return try await editor.playlistEditor(
        library: library, playlist: playlist, isCurrent: current)
    }
  }
  func playlistSharing(_ playlist: MusicPlaylist, scope: UUID) async throws -> PlaylistSharing {
    try await readPlaylist(scope: scope) { service, library, current in
      guard let editor = service as? any MusicPlaylistEditing else {
        throw PlaylistEditError.readOnly
      }
      return try await editor.playlistSharing(
        library: library, playlist: playlist, isCurrent: current)
    }
  }
  func playlistSongSearch(_ query: String, offset: Int, scope: UUID) async throws -> CatalogPage {
    try await readPlaylist(scope: scope) { service, library, _ in
      try await queries.page(
        CatalogQuery(library: library, category: .songs, offset: offset, search: query),
        from: service, policy: .concurrent)
    }
  }
  func changePlaylist(_ change: PlaylistMutation, state: PlaylistEditState?, scope owner: UUID)
    async throws -> PlaylistSave
  {
    let root = preferenceRoot
    guard let library = authorizedLibrary, metadataIsCurrent(scope: owner, library: library),
      root.playlistMutation == nil
    else { throw PlaylistEditError.changed }
    let token = UUID()
    root.playlistMutation = token
    defer { if root.playlistMutation == token { root.playlistMutation = nil } }
    do {
      let saved = try await readPlaylist(scope: owner) { service, library, current in
        guard let editor = service as? any MusicPlaylistEditing else {
          throw PlaylistEditError.readOnly
        }
        return try await editor.changePlaylist(
          library: library, state: state, change: change, isCurrent: current)
      }
      if !change.changesSharingOnly {
        root.playlistChanged(id: saved.id, tracks: change.changesTracks, refreshing: self)
        await loadPlaylistIndex(scope: owner, refresh: true)
      }
      return saved
    } catch {
      if metadataIsCurrent(scope: owner, library: library), !(error is CancellationError),
        !change.changesSharingOnly,
        (error as? PlaylistEditError).map({
          $0 == .changed || $0 == .creationUnconfirmed
        }) != false
      {
        root.playlistChanged(id: state?.playlist.id, tracks: true, refreshing: self)
        Task { await self.loadPlaylistIndex(scope: owner, refresh: true) }
      }
      throw error
    }
  }
  private func playlistChanged(id: String?, tracks: Bool, refreshing caller: MusicBrowser) {
    guard metadataIsCurrent, let library = authorizedLibrary else { return }
    playlistRestore?.cancel()
    playlistRestore = nil
    playlistIndex.restoring = false
    playlistIndexes.clear()
    playlistIndex.loading = false
    if tracks, let id {
      playlistReads.clear { $0 == id }
      playlistDetails.remove(id)
    }
    playlistsUpdated = nil
    playlistIndex.revision += 1
    updatePlaylistStorage { try await $0.storage.clearPlaylists($0, library: library) }
    if self !== caller, playlistIndex.items != nil {
      let owner = scope
      Task { await loadPlaylistIndex(scope: owner, refresh: true) }
    }
    for child in scopedChildren {
      child.browser?.playlistChanged(id: id, tracks: tracks, refreshing: caller)
    }
  }
  func detail(_ album: MusicItem) -> AlbumContent? {
    guard ownerIsCurrent(), let service, let libraryID = authorizedLibrary else { return nil }
    let owner = scope
    let root = preferenceRoot
    let favorite = root.favorite(for: album, library: libraryID)
    let query = album.catalogCategory == .albums
      ? queries.albums.query(library: libraryID, album: album, favorite: favorite) : nil
    return AlbumContent(
      album: album, library: libraryID, service: service,
      isCurrent: { [weak self] in
        self?.scope == owner && self?.service != nil && self?.ownerIsCurrent() == true
      },
      rejected: { [weak self] reason in _ = self?.rejectAuthorization(reason) },
      favorite: favorite, query: query, queries: queries)
  }

  func favorite(for item: MusicItem, library: String) -> MusicFavorite {
    let key = "\(library):\(item.id)" as NSString
    if let state = favoriteStates.object(forKey: key) { return state }
    let state = MusicFavorite(
      item.favorite,
      isCurrent: { [weak self, weak favoriteStates] in
        guard let self, let favoriteStates, self.favoriteStates === favoriteStates,
          self.metadataIsCurrent else { return false }
        return self.libraries.contains { $0.id == library }
      },
      rejected: { [weak self] error in self?.rejectAuthorization(error) },
      changed: { [weak self] updated in
        guard let self else { return }
        self.favoriteShelf.record(library: library, id: updated.id, saved: updated.favorite == true)
        self.favoriteChanged(updated, library: library)
      })
    favoriteStates.setObject(state, forKey: key)
    return state
  }

  private func favoriteChanged(_ item: MusicItem, library: String) {
    guard metadataIsCurrent else { return }
    if self === preferenceRoot {
      queries.pages.invalidate()
      queries.artists.invalidate()
    }
    if authorizedLibrary == library {
      favoriteTimelineCatalog = MusicTimelineCatalog()
      let reload = windows[category]?.options.favoritesOnly == true
      for key in windows.keys where windows[key]?.options.favoritesOnly == true {
        windows[key] = nil
      }
      if reload {
        listingTask?.cancel()
        request = UUID()
        loadListing()
      }
      if self === preferenceRoot { updateFavoriteShelf(item) }
    }
    for child in scopedChildren { child.browser?.favoriteChanged(item, library: library) }
  }

  private func updateFavoriteShelf(_ item: MusicItem) {
    guard !homeLayout.hidden.contains(.favorites) else {
      dashboardTasks.removeValue(forKey: .favorites)?.cancel()
      dashboardRequests[.favorites] = nil
      shelves[.favorites] = nil
      nextFavoriteOffset = nil
      return
    }
    var state = shelves[.favorites] ?? HomeShelfState()
    state.items.removeAll { $0.id == item.id }
    if item.favorite == true {
      state.items.insert(item, at: 0)
      favoriteAddition = UUID()
    }
    shelves[.favorites] = state
    if item.favorite == false, state.loaded, !state.loading, state.error == nil,
      !state.items.isEmpty || nextFavoriteOffset == nil
    {
      nextFavoriteOffset = nextFavoriteOffset.map { max(0, $0 - 1) }
    } else {
      loadShelf(.favorites, force: true)
    }
  }

  func loadArtistMetadata(_ artist: MusicItem) async {
    guard !Task.isCancelled, ownerIsCurrent(), let service, let libraryID = authorizedLibrary,
      artist.catalogCategory == .artists, artistID == artist.id
    else { return }
    let owner = scope
    let key = MusicQueries.Artist(library: libraryID, item: artist)
    let policy: QueryPolicy = artistMetadataState == .loading ? .browse : .reload
    if policy == .browse { acceptedArtistMetadata = queries.artists.cached(key) }
    artistMetadataState = .loading
    do {
      let fresh = try await queries.artists.read(key, policy: policy) {
        try await service.artistDetail(library: libraryID, artist: artist)
      }
      guard scope == owner, ownerIsCurrent(), !Task.isCancelled else { return }
      acceptedArtistMetadata = fresh
      artistMetadataState =
        fresh.details?.hasContent(for: "MusicArtist") == true ? .available : .empty
    } catch {
      guard scope == owner, ownerIsCurrent(), !Task.isCancelled else { return }
      if error as? ClientError == .unauthorized { _ = rejectAuthorization(error) }
      if error as? ClientError == .forbidden { acceptedArtistMetadata = nil }
      artistMetadataState =
        artistMetadata?.details?.hasContent(for: "MusicArtist") == true ? .available : .unavailable
    }
  }
  func artistBrowser(_ artist: MusicItem, category: MusicCategory = .albums) -> MusicBrowser? {
    guard artist.catalogCategory == .artists, category != .artists, ownerIsCurrent(),
      authorizedLibrary != nil
    else { return nil }
    return scopedBrowser(artist: artist.id, category: category)
  }
  func rankingMetadata(_ ids: [String], category: MusicCategory, scope owner: UUID)
    async throws -> [String: MusicItem]
  {
    guard let service, let library = authorizedLibrary else { throw CancellationError() }
    var result: [String: MusicItem] = [:]
    let size = CatalogQuery.windowSize
    for start in stride(from: 0, to: ids.count, by: size) {
      guard !Task.isCancelled, metadataIsCurrent(scope: owner, library: library) else { throw CancellationError() }
      let window = ids[start..<min(start + size, ids.count)]
      do {
        let items = try await service.catalogWindow(window, library: library, category: category, sharing: queries)
        guard !Task.isCancelled, metadataIsCurrent(scope: owner, library: library) else { throw CancellationError() }
        let expected = Set(window)
        for item in items where item.kind == category.itemType {
          let key = playlistTrackKey(item.id)
          if expected.contains(key) { result[key] = item }
        }
      } catch {
        guard !Task.isCancelled, metadataIsCurrent(scope: owner, library: library) else { throw CancellationError() }
        if rejectAuthorization(error) || result.isEmpty { throw error }
        break
      }
    }
    return result
  }
  func discovery(
    scope owner: UUID, history: ListeningHistory?, shared: RankingExchange? = nil, now: Date = .now
  ) async throws -> MusicDiscovery {
    guard let service = service as? any DiscoveryServing, let library = authorizedLibrary,
      metadataIsCurrent(scope: owner, library: library) else { throw CancellationError() }
    do {
      let result = try await MusicDiscovery.load(
        from: service, library: library, history: history, recentAlbums: Set(recentAlbums.map(\.id)),
        home: (shelves[.discover]?.items ?? []) + (shelves[.favorites]?.items ?? []),
        shared: shared, now: now, queries: queries
      ) { [weak self] in self?.metadataIsCurrent(scope: owner, library: library) == true }
      guard !Task.isCancelled, metadataIsCurrent(scope: owner, library: library)
      else { throw CancellationError() }
      return result
    } catch {
      if !Task.isCancelled, metadataIsCurrent(scope: owner, library: library) {
        rejectAuthorization(error)
      }
      throw error
    }
  }
  func songsForArtist(_ artist: MusicItem) -> ArtistSongs? {
    guard artist.catalogCategory == .artists, artistID == artist.id, let service,
      let library = authorizedLibrary
    else { return nil }
    let owner = scope
    return ArtistSongs(
      service: service, library: library, artist: artist.id, queries: queries,
      isCurrent: { [weak self] in self?.metadataIsCurrent(scope: owner, library: library) == true },
      rejected: { [weak self] error in _ = self?.rejectAuthorization(error) })
  }
  func similarArtists() async -> [MusicItem] {
    guard let service = service as? any SimilarArtistServing, let library = authorizedLibrary,
      let artist = artistMetadata, artist.catalogCategory == .artists, artist.id == artistID,
      !Task.isCancelled
    else { return [] }
    let owner = scope
    let current: @MainActor @Sendable () -> Bool = { [weak self] in
      self?.metadataIsCurrent(scope: owner, library: library) == true
        && self?.artistMetadata?.id == artist.id
    }
    do {
      let matches = try await service.similarArtists(
        library: library, artist: artist, isCurrent: current)
      return !Task.isCancelled && current() ? matches : []
    } catch {
      if !Task.isCancelled, current(), error as? ClientError == .unauthorized {
        rejectAuthorization(error)
      }
      return []
    }
  }
  func searchBrowser() -> MusicBrowser? { scopedBrowser(artist: nil, search: true) }
  private func scopedBrowser(
    artist: String?, search: Bool = false, category: MusicCategory = .albums
  ) -> MusicBrowser? {
    guard ownerIsCurrent(), let service, let libraryID = authorizedLibrary else { return nil }
    let owner = scope
    let child = MusicBrowser(service: service)
    child.libraries = libraries
    child.libraryID = libraryID
    child.readSearchHistory = readSearchHistory
    child.changeSearchHistory = changeSearchHistory
    child.started = true
    child.isSearch = search
    child.artistID = artist
    child.category = category
    let root = preferenceRoot
    child.preferenceOwner = root
    root.preferenceChildren.removeAll { $0.browser == nil }
    root.preferenceChildren.append(Child(child))
    scopedChildren.removeAll { $0.browser == nil }
    scopedChildren.append(Child(child))
    child.ownerIsCurrent = { [weak self] in
      self?.scope == owner && self?.service != nil && self?.ownerIsCurrent() == true
    }
    child.authorizationFailed = { [weak self] reason in _ = self?.rejectAuthorization(reason) }
    if !search { child.loadListing() }
    return child
  }
  func relatedAlbum(_ track: MusicItem) async throws -> MusicItem? {
    guard let service, let id = track.albumID else { return nil }
    let owner = scope
    for root in libraries {
      let result = try await service.catalog(CatalogQuery(library: root.id, ids: [id]), sharing: queries)
      guard scope == owner, !Task.isCancelled else { throw CancellationError() }
      if let album = result.first(where: { $0.id == id }) {
        selectLibrary(root.id)
        return album
      }
    }
    throw ClientError.forbidden
  }
  private func retireRoots() {
    rootLoad?.cancel()
    rootLoad = nil
    loadingLibraries = false
  }
  private func invalidateLibraryScope() {
    if self === preferenceRoot { queries.clear() }
    scope = UUID()
    searchOrderQuery = nil
    request = UUID()
    listingTask?.cancel()
    listingTask = nil
    retireChildren()
    retireYears()
    retireSearchRecents()
    retireDashboard()
    timelineCatalog = MusicTimelineCatalog()
    favoriteTimelineCatalog = MusicTimelineCatalog()
    favoriteAddition = nil
    libraryPresentation = .catalog
    leaveCollection()
    appearanceRequest = UUID()
    appearancesLoading = false
    appearancePage = nil
    appearanceFailure = nil
    playlistMutation = nil
    playlistRestore?.cancel()
    playlistRestore = nil
    playlistIndexes.clear()
    playlistsUpdated = nil
    playlistIndex = MusicPlaylistIndex()
    playlistReads.clear()
    playlistDetails = PlaylistDetailCache()
  }
  private func clearLibraryContent() {
    windows = [:]
    shelves = [:]
    recentRequest = UUID()
    recentHistory = []
    recentPhase = .unread
    acceptedArtistMetadata = nil
  }
  func retire() {
    retireRoots()
    libraryRetired?()
    ownerIsCurrent = { false }
    #if DEBUG
      TransportCapture.shared.clear(retire: true)
    #endif
    invalidateLibraryScope()
    favoriteStates = .strongToWeakObjects()
    browsePreferences.favoriteCategories = nil
    service = nil
    libraries = []
    libraryID = nil
    clearLibraryContent()
    searchText = ""
  }
}

private enum RecentBatch: Sendable {
  case loaded([MusicItem])
  case retry([RecentSearchIdentity])
}

private extension MusicCatalogServing {
  func recentSearchResults(_ identities: [RecentSearchIdentity], library: String, queries: MusicQueries) async throws
    -> [RecentBatch]
  {
    var batches: [[RecentSearchIdentity]] = []
    for category in MusicCategory.allCases {
      let group = identities.filter { $0.category == category }
      if category == .artists { batches += group.map { [$0] } }
      else if !group.isEmpty { batches.append(group) }
    }
    return try await withThrowingTaskGroup(of: RecentBatch.self) { tasks in
      var result: [RecentBatch] = []
      for (index, batch) in batches.enumerated() {
        if index >= 4, let completed = try await tasks.next() { result.append(completed) }
        try Task.checkCancellation()
        tasks.addTask {
          do {
            let entry = batch[0]
            if entry.category == .artists {
              let seed = MusicCredit(id: entry.id, name: "").item
              let key = MusicQueries.Artist(library: library, item: seed)
              let artist = try await queries.artists.read(key, policy: .concurrent) {
                try await self.artistDetail(library: library, artist: seed)
              }
              return .loaded(artist.id == entry.id && artist.kind == seed.kind ? [artist] : [])
            }
            let query = CatalogQuery(library: library, category: entry.category, ids: batch.map(\.id))
            let rows = try await self.catalog(query, sharing: queries)
            return .loaded(rows.filter { $0.kind == entry.category.itemType })
          } catch {
            if error as? ClientError == .unauthorized || Task.isCancelled { throw error }
            return error as? ClientError == .forbidden ? .loaded([]) : .retry(batch)
          }
        }
      }
      for try await completed in tasks { result.append(completed) }
      return result
    }
  }
}
