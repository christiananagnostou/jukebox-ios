import CoreGraphics
import Foundation
import Observation

extension String {
  var genreTitle: String {
    let title = trimmingCharacters(in: .whitespacesAndNewlines)
    switch title.uppercased() {
    case "R&B", "EDM", "IDM", "TV", "DIY", "LGBTQ", "LGBTQ+": return title.uppercased()
    default: return title.prefix(1).uppercased() + title.dropFirst().lowercased()
    }
  }
}

enum MediaMode: CaseIterable, Hashable, Sendable {
  case music
  case collection(MediaSection)

  static let allCases = [MediaMode.music] + MediaSection.allCases.map(MediaMode.collection)

  var title: String {
    switch self {
    case .music: "Music"
    case .collection(let section): section.rawValue
    }
  }

  var symbol: String {
    switch self {
    case .music: "music.note"
    case .collection(let section): section.symbol
    }
  }
}

enum MediaTab: Hashable, Sendable {
  case home, search, library
}

enum MediaSection: String, CaseIterable, Identifiable, Sendable {
  case movies = "Movies"
  case photos = "Photos"
  case books = "Books"

  var id: Self { self }

  func defaultSort(on page: MediaTab) -> MediaQuery.Sort {
    self == .photos && page == .library ? .newest : .title
  }

  var symbol: String {
    switch self {
    case .movies: "film"
    case .photos: "photo.on.rectangle"
    case .books: "book"
    }
  }
}

struct MediaLibrary: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let section: MediaSection
}

struct PhotoInfo: Hashable, Codable, Sendable {
  var parentID: String?
  var date: Date?
  var width: Int?
  var height: Int?
  var byteCount: Int64?
  var camera: String?
  var iso: Int?
  var aperture: Double?
  var exposureTime: Double?
  var focalLength: Double?
}

struct LibraryMedia: Identifiable, Hashable, Codable, Sendable {
  enum Kind: String, Codable, Sendable, CaseIterable {
    case movie = "Movie"
    case video = "Video"
    case photo = "Photo"
    case book = "Book"
    case audioBook = "AudioBook"
  }

  let id: String
  let title: String
  let kind: Kind
  var year: Int?
  var duration: Double?
  var overview: String?
  var imageTag: String?
  var movieStills: [MovieStill]?
  var format: String?
  var authors: [String] = []
  var resume: Double = 0
  var lastPlayed: Date?
  var sourceID: String?
  var libraryID: String?
  var favorite = false
  var played = false
  var genres: [String] = []
  var rating: Double?
  var sortName: String?
  var sortDate: Date?
  var photoInfo: PhotoInfo?
  var canDownload: Bool?
  var fileSize: Int64?
  var revision: String?
  var narrators: [String] = []
  var series: String?
  var volume: Int?
  var chapters: [AudioChapter] = []

  var isBook: Bool { kind == .book || kind == .audioBook }

  var subtitle: String {
    var parts: [String] = []
    if !authors.isEmpty { parts.append(authors.joined(separator: ", ")) }
    if let year { parts.append(String(year)) }
    if let duration, duration >= 60 { parts.append("\(Int(duration / 60)) min") }
    if parts.isEmpty, let format { parts.append(format.uppercased()) }
    return parts.joined(separator: " · ")
  }
}

struct MediaResumePoint: Equatable, Sendable, Identifiable {
  let seconds: Double
  let fraction: Double?
  var id: Double { seconds }

  init(_ position: Double?, duration: Double?) {
    let value = position.flatMap { $0.isFinite && $0 >= 1 && $0 < Double(Int.max) ? $0 : nil } ?? 0
    if let duration, duration.isFinite, duration > 0 {
      seconds = value < duration - 0.2 ? value : 0
      fraction = seconds / duration
    } else {
      seconds = value
      fraction = nil
    }
  }
}

@MainActor final class MediaCheckpoint {
  let item: LibraryMedia
  let access: CatalogSnapshotAccess?
  private(set) var seconds: Double?
  private(set) var pending: Task<Void, Error>?
  private var needsRetry = false

  init(item: LibraryMedia, access: CatalogSnapshotAccess?) {
    self.item = item
    self.access = access
  }

  func record(_ value: Double) {
    guard value != seconds || needsRetry else { return }
    seconds = value
    guard let access else { return }
    pending?.cancel()
    needsRetry = false
    pending = Task {
      do {
        try await access.storage.saveMediaPosition(
          value, item: item.id, library: item.libraryID, audiobook: item.kind == .audioBook, access: access)
        try Task.checkCancellation()
      } catch {
        if !Task.isCancelled, !(error is CancellationError) { needsRetry = true }
        throw error
      }
    }
  }

  func finish() async throws -> Double? {
    guard let seconds else { return nil }
    do {
      try await pending?.value
    } catch {
      guard needsRetry, seconds == self.seconds, !Task.isCancelled else { throw error }
      record(seconds)
      try await pending?.value
    }
    try Task.checkCancellation()
    return seconds == self.seconds ? seconds : nil
  }

  func close(in space: MediaSpace?, current: @escaping @MainActor () -> Bool, update: (Double) -> Void) {
    guard let seconds, current() else { return }
    update(seconds)
    let previous = space?.pendingPositionSave
    let save = Task {
      await previous?.value
      do {
        _ = try await finish()
      } catch is CancellationError {
      } catch {
        guard current(), let space, space.libraries.contains(where: { $0.id == item.libraryID }) else { return }
        space.notice = "Couldn’t save your playback position."
      }
    }
    space?.pendingPositionSave = save
  }
}

struct MediaIndex: Sendable, Equatable {
  struct Genre: Identifiable, Decodable, Sendable, Hashable {
    let id: String
    let name: String
    enum CodingKeys: String, CodingKey {
      case id = "Id"
      case name = "Name"
    }
  }

  struct Decade: Equatable, Sendable {
    let start: Int
    let years: [Int]
  }
  let years: [Int]
  let decades: [Decade]
  let genres: [Genre]

  init(years: [Int], genres: [Genre]) {
    self.years = Set(years.filter { (1...9999).contains($0) }).sorted(by: >)
    let groups = Dictionary(grouping: self.years) { $0 / 10 * 10 }
    decades = groups.keys.sorted(by: >).map { Decade(start: $0, years: groups[$0] ?? []) }
    var seen: Set<String> = []
    self.genres = genres.filter {
      JellyfinID.valid($0.id) && !$0.name.isEmpty && seen.insert($0.id).inserted
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}

enum MediaMark: Sendable {
  case favorite, played

  func allows(_ kind: LibraryMedia.Kind) -> Bool {
    self == .favorite || kind == .movie || kind == .video
  }
}

struct MediaQuery: Hashable, Sendable {
  var needsUserData: Bool {
    switch projection {
    case .credits: false
    case .sortKeys: sort == .recent || favorites || playback != .any
    case .display, .progress: true
    }
  }

  var maximumLimit: Int {
    projection == .credits && library.section == .books && ids.isEmpty ? MediaPage.size * 4 : MediaPage.size
  }

  enum Projection: Sendable {
    case display, credits, sortKeys, progress
  }

  enum Playback: String, Sendable, CaseIterable {
    case any = "Any"
    case unplayed = "Unplayed"
    case played = "Played"
    case resume = "In progress"
  }
  enum Sort: String, CaseIterable, Sendable {
    case title = "Title"
    case newest = "Recently added"
    case released = "Release date"
    case rating = "Top rated"
    case time = "Shortest first"
    case recent = "Recently played"
    case random = "Shuffle"
  }
  var library: MediaLibrary
  var sources: [MediaLibrary] = []
  var folder: MediaFolder?
  var text = ""
  var sort = Sort.title
  var favorites = false
  var kind: LibraryMedia.Kind?
  var playback = Playback.any
  var year: Int?
  var genre: MediaIndex.Genre?
  var ids: [String] = []
  var bookTab = BookTab.all
  var credit: BookCredit?
  var bookFormat: BookFormat?
  var selection: [String]?
  var projection = Projection.display
  var limit = MediaPage.size

  var kinds: [LibraryMedia.Kind] {
    if library.section == .books, bookTab == .audio { return [.audioBook] }
    guard let kind else { return library.section.kinds }
    return library.section.kinds.contains(kind) ? [kind] : []
  }

  var hasFacetFilters: Bool {
    credit != nil || bookFormat != nil || kind != nil || playback != .any || year != nil || genre != nil
  }

  var filtered: Bool { favorites || hasFacetFilters }

  var canMatchBookTitles: Bool {
    library.section == .books && !text.isEmpty && !filtered && bookTab == .all
      && ids.isEmpty && selection == nil && sources.isEmpty && folder == nil && projection == .display
  }

  var supportsPlaybackFilter: Bool {
    library.section == .movies || bookTab == .audio || kind == .audioBook || kind == .video
  }

  func resettingFilters(on page: MediaTab) -> MediaQuery {
    MediaQuery(
      library: library, sources: sources, folder: folder, text: text,
      sort: library.section.defaultSort(on: page), ids: ids, bookTab: bookTab, limit: limit)
  }
}

struct MediaPage: Sendable {
  static let size = 60
  let items: [LibraryMedia]
  let next: Int?
  var total: Int?
}

protocol MediaPageReading: Sendable {
  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage
}

protocol MediaCatalogServing: MediaPageReading {
  func mediaLibraries(for section: MediaSection) async throws -> [MediaLibrary]
  func mediaLibraries(for section: MediaSection, refresh: Bool) async throws -> [MediaLibrary]
  func mediaFolders(_ library: MediaLibrary) async throws -> [MediaFolder]
  func mediaIndex(_ library: MediaLibrary) async throws -> MediaIndex
  func photoYears(in library: MediaLibrary) async throws -> [Int]
  func setMediaMark(_ mark: MediaMark, item: LibraryMedia, in library: MediaLibrary, value: Bool)
    async throws
  func setBookFinished(id: String, kind: LibraryMedia.Kind?, in library: MediaLibrary, value: Bool, at date: Date?)
    async throws -> Date?
  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data
  func mediaImage(_ item: LibraryMedia, still: MovieStill) async throws -> Data
  func stream(_ item: LibraryMedia, transcode: Bool) async throws -> MediaSource
  func document(_ item: LibraryMedia) async throws -> URL
  func pdfCover(_ item: LibraryMedia) async throws -> CGImage
}

extension MediaCatalogServing {
  func photoYears(in library: MediaLibrary) async throws -> [Int] {
    try await mediaIndex(library).years
  }

  func mediaImage(_ item: LibraryMedia, still: MovieStill) async throws -> Data {
    throw ClientError.unavailable
  }

  func mediaLibraries(for section: MediaSection, refresh: Bool) async throws -> [MediaLibrary] {
    try await mediaLibraries(for: section)
  }

  func setBookFinished(_ item: LibraryMedia, in library: MediaLibrary, value: Bool, at date: Date = .now)
    async throws -> Date?
  {
    guard item.isBook, library.id == item.libraryID else { throw ClientError.forbidden }
    return try await setBookFinished(id: item.id, kind: item.kind, in: library, value: value, at: date)
  }
}

struct PhotoSequence: Sendable {
  private(set) var images: [LibraryMedia] = []
  private var indices: [String: Int] = [:]

  mutating func append(_ items: [LibraryMedia]) {
    for photo in items where photo.kind == .photo && indices[photo.id] == nil {
      indices[photo.id] = images.count
      images.append(photo)
    }
  }

  func index(of id: String?) -> Int? { id.flatMap { indices[$0] } }

  func image(_ id: String?) -> LibraryMedia? {
    index(of: id).map { images[$0] }
  }

  func isNearEnd(_ id: String?) -> Bool {
    guard let index = index(of: id) else { return false }
    return images.count - index <= 3
  }
}

@MainActor @Observable final class MediaBrowser {
  enum Phase: Equatable {
    case opening, ready, loadingMore
    case failed(String)
  }

  enum PageAction: Equatable {
    case loadMore(Int), retryFirst(String), retryMore(String)
  }

  var pageAction: PageAction? {
    switch phase {
    case .opening: nil
    case .ready, .loadingMore: nextOffset.map(PageAction.loadMore)
    case .failed(let message): nextOffset == nil ? .retryFirst(message) : .retryMore(message)
    }
  }

  private let section: MediaSection
  private let service: any MediaCatalogServing
  private var library: MediaLibrary?
  private(set) var query: MediaQuery?
  private(set) var items: [LibraryMedia] = []
  private(set) var photos = PhotoSequence()
  private(set) var phase = Phase.opening
  private(set) var hasPage = false
  private(set) var nextOffset: Int?
  private(set) var total: Int?
  @ObservationIgnored var revoked: (() -> Void)?
  private enum Freshness { case stale, current, pagingInterrupted }
  private var freshness = Freshness.stale
  var hasCurrentPage: Bool { hasPage && freshness == .current }
  @ObservationIgnored private var generation = UUID()
  @ObservationIgnored private var seen = Set<String>()
  @ObservationIgnored private var combined = CombinedPhotoPage()
  @ObservationIgnored private var selectionCursor = SelectedBooks()
  @ObservationIgnored var bookMatches: (@MainActor @Sendable (MediaQuery) async throws -> [String])?
  private let pageRead = MediaRead()
  private let pages: MediaPageReader.Cache
  private(set) var refreshToken = 0

  private let favoriteShelf: FavoriteShelf?

  init(
    section: MediaSection, service: any MediaCatalogServing, pages: MediaPageReader.Cache = .init(),
    favoriteShelf: FavoriteShelf? = nil
  ) {
    self.section = section
    self.service = service
    self.pages = pages
    self.favoriteShelf = favoriteShelf
  }

  func favoriteChanged(_ item: LibraryMedia, saved: Bool) {
    guard let favoriteShelf, let library = item.libraryID else { return }
    favoriteShelf.record(library: library, id: item.id, saved: saved)
    guard let query, query.favorites else { return }
    items.removeAll { $0.id == item.id }
    if saved {
      var updated = item
      updated.favorite = true
      items.insert(updated, at: 0)
    }
    if section == .photos {
      photos = PhotoSequence()
      photos.append(items)
    }
  }

  func preserveMarks(_ changes: [MediaMark: [String: Bool]]) {
    guard changes.values.contains(where: { !seen.isDisjoint(with: $0.keys) }) else { return }
    var cached = items
    for index in cached.indices {
      let id = cached[index].id
      if let favorite = changes[.favorite]?[id] { cached[index].favorite = favorite }
      if let played = changes[.played]?[id] { cached[index].played = played }
    }
    items = cached
    if section == .photos {
      photos = PhotoSequence()
      photos.append(cached)
    }
  }

  func connect(_ target: MediaLibrary?) {
    pageRead.cancel()
    generation = UUID()
    library = target?.section == section ? target : nil
    query = nil
    resetItems()
    phase = .opening
    freshness = .stale
  }

  func stopPaging() {
    guard nextOffset != nil else { return }
    pageRead.cancel()
    generation = UUID()
    nextOffset = nil
    freshness = .pagingInterrupted
    phase = .ready
  }

  func offerInterruptedPageRetry() {
    guard freshness == .pagingInterrupted else { return }
    phase = .failed("Couldn’t refresh this list. Retry to load it from the start.")
  }

  func markForRefresh() {
    pageRead.cancel()
    generation = UUID()
    freshness = .stale
    refreshToken &+= 1
  }

  func prepare(_ request: MediaQuery, debounce: Bool = false) async {
    if query == request {
      guard freshness != .current else { return }
      if await pageRead.join() { return }
    }
    await load(request, offset: 0, refresh: false, debounce: debounce)
  }

  func reload(_ request: MediaQuery, debounce: Bool = false) async {
    await load(request, offset: 0, refresh: true, debounce: debounce)
  }

  private func load(_ request: MediaQuery, offset: Int, refresh: Bool, debounce: Bool = false) async {
    guard !Task.isCancelled, library == request.library else { return }
    let ticket = UUID()
    generation = ticket
    if offset == 0 {
      phase = .opening
      freshness = .stale
      nextOffset = nil
      if query != request { resetItems() }
      query = request
      if !hasPage, request.sources.isEmpty, request.displayPolicy(offset: 0, refresh: refresh) == .browse,
        let snapshot = pages.snapshot(.init(query: request, offset: 0)) {
        let page = snapshot.value
        items = page.items.filter { seen.insert($0.id).inserted }
        if section == .photos { photos.append(items) }
        total = page.total
        hasPage = true
        if snapshot.isFresh {
          pageRead.cancel()
          nextOffset = request.sort == .random ? nil : page.next
          freshness = .current
          phase = .ready
          return
        }
      }
    } else {
      phase = .loadingMore
    }
    await pageRead.run(replacing: true) { [self] in
      do {
        if debounce { try await Task.sleep(for: .milliseconds(250)) }
        try await fetch(request, offset: offset, ticket: ticket, refresh: refresh)
      } catch { fail(error, ticket: ticket) }
    }
    if generation == ticket, phase == .loadingMore { phase = .ready }
  }

  func pendingPhotoPage(near id: String?) -> Int? {
    photos.isNearEnd(id) ? nextOffset : nil
  }

  func retry() async {
    guard let query else { return }
    if nextOffset != nil { await more() } else { await reload(query) }
  }

  func more() async {
    guard let query, let nextOffset, phase == .ready || canRetryPage else { return }
    await load(query, offset: nextOffset, refresh: canRetryPage)
  }

  private var canRetryPage: Bool {
    if case .failed = phase { return true }
    return false
  }

  private func resetItems() {
    hasPage = false
    items = []
    total = nil
    photos = PhotoSequence()
    combined = CombinedPhotoPage()
    selectionCursor = SelectedBooks()
    seen.removeAll()
    nextOffset = nil
  }

  private func fetch(_ request: MediaQuery, offset: Int, ticket: UUID, refresh: Bool) async throws {
    guard ticket == generation else { return }
    try Task.checkCancellation()
    var cursor = offset == 0 ? CombinedPhotoPage() : combined
    var books = offset == 0 ? SelectedBooks() : selectionCursor
    let reader = MediaPageReader(
      service: service, cache: pages, policy: request.displayPolicy(offset: offset, refresh: refresh))
    let result: MediaPage
    if let selection = request.selection {
      result = try await books.load(selection, matching: request, offset: offset, from: reader)
    } else if let bookMatches, request.canMatchBookTitles {
      result = try await books.search(request, offset: offset, from: reader, fallback: bookMatches)
    } else if request.sources.isEmpty {
      result = try await reader.mediaPage(request, offset: offset)
    } else {
      result = try await cursor.load(request, service: reader, offset: offset)
    }
    guard ticket == generation else { return }
    try Task.checkCancellation()
    if let next = result.next, next <= offset || result.items.isEmpty {
      throw ClientError.invalidResponse
    }
    var rows = result.items
    if offset == 0, let favoriteShelf, request.favorites {
      let roots = request.sources.isEmpty ? [request.library] : request.sources
      rows = try await favoriteShelf.ordered(
        rows, libraries: Set(roots.map(\.id)), hasMore: result.next != nil || rows.count > request.limit
      ) { library, ids in
        guard let root = roots.first(where: { $0.id == library }) else { return [] }
        let check = MediaQuery(library: root, favorites: true, ids: ids, limit: ids.count)
        return try await reader.mediaPage(check, offset: 0).items
      }
      guard ticket == generation else { return }
      try Task.checkCancellation()
    }
    if offset == 0 {
      resetItems()
    } else if favoriteShelf != nil, items.count > offset, let next = result.next,
      rows.allSatisfy({ seen.contains($0.id) })
    {
      combined = cursor
      nextOffset = next
      try await fetch(request, offset: next, ticket: ticket, refresh: refresh)
      return
    }
    let additions = rows.filter { seen.insert($0.id).inserted }
    guard result.next == nil || !additions.isEmpty else { throw ClientError.invalidResponse }
    items.append(contentsOf: additions)
    if section == .photos { photos.append(additions) }
    combined = cursor
    selectionCursor = books
    nextOffset = request.sort == .random ? nil : result.next
    total = result.total
    hasPage = true
    freshness = .current
    phase = .ready
  }

  private func fail(_ error: Error, ticket: UUID) {
    guard generation == ticket else { return }
    if error is CancellationError || Task.isCancelled {
      phase = .ready
    } else if error as? ClientError == .unauthorized || error as? ClientError == .forbidden {
      connect(nil)
      revoked?()
    } else if case PlaybackProblem.httpStatus(let code) = error {
      phase = .failed("Jellyfin couldn’t load these items (HTTP \(code)). Try again.")
    } else if error is DecodingError || error as? ClientError == .invalidResponse {
      phase = .failed("Jellyfin returned an unexpected list of items. Try again.")
    } else {
      phase = .failed("Couldn’t reach this library. Check your connection and try again.")
    }
  }
}
