import Darwin
import Foundation

func writeProtected(_ data: Data, to url: URL) throws {
  #if os(iOS)
    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  #else
    try data.write(to: url, options: .atomic)
  #endif
}

struct CatalogSnapshotAccess: Sendable {
  let storage: LibraryStorage
  let account: String
  let lease: UUID
}

actor LibraryStorage {
  private enum QueueFile: Equatable {
    case memory
    case disk(device: dev_t, inode: ino_t)
  }
  private struct QueueVersion {
    let membership: UUID
    let playlist: String?
    let generation: UUID
    let file: QueueFile
  }
  private struct QueueSnapshot: Codable {
    let queue: QueueState
    let generation: UUID?
    private enum CodingKeys: String, CodingKey { case queueGeneration }

    init(_ queue: QueueState, generation: UUID) {
      self.queue = queue
      self.generation = generation
    }
    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      generation = try container.decodeIfPresent(UUID.self, forKey: .queueGeneration)
      queue = try QueueState(from: decoder)
      guard Set(queue.entries.lazy.map(\.id)).count == queue.entries.count else {
        throw DecodingError.dataCorrupted(
          .init(codingPath: decoder.codingPath, debugDescription: "Duplicate queue occurrence ID"))
      }
    }
    func encode(to encoder: Encoder) throws {
      try queue.encode(to: encoder)
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encodeIfPresent(generation, forKey: .queueGeneration)
    }
  }
  private struct QueueProgress: Codable {
    let generation: UUID
    let index: Int
    let occurrence: UUID?
    let position: Double
    let quality: StreamQuality

    init(_ queue: QueueState, generation: UUID) {
      self.generation = generation
      index = queue.index
      occurrence = queue.current?.id
      position = queue.position
      quality = queue.quality
    }
    func apply(to queue: inout QueueState, generation: UUID) {
      guard self.generation == generation, position.isFinite, position >= 0 else { return }
      if queue.entries.isEmpty {
        guard index == 0, occurrence == nil, position == 0 else { return }
      } else {
        guard queue.entries.indices.contains(index), queue.entries[index].id == occurrence else {
          return
        }
      }
      queue.index = index
      queue.position = position
      queue.quality = quality
    }
  }
  private var queueVersions: [String: QueueVersion] = [:]
  private var revisions: [String: UInt64] = [:]
  private var leases: [String: UUID] = [:]
  private var browseRevisions: [String: UInt64] = [:]
  private var searchRevisions: [String: UInt64] = [:]
  private var devicePreferenceRevision: UInt64 = 0
  private var recentOrder: [String: [String: UInt64]] = [:]
  private var cacheFolders: [URL: MediaCacheFolder] = [:]
  private var retainedLibraries: [String: [MediaSection: Set<String>]] = [:]
  private var memory: [URL: Data]?
  let directory: URL
  init(directory: URL) throws {
    self.directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }
  init(persistentDirectory: URL) {
    directory = persistentDirectory
  }
  init() {
    directory = URL(fileURLWithPath: "/preview-only")
    memory = [:]
  }
  private func read(_ url: URL) throws -> Data? {
    if let memory { return memory[url] }
    do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return nil }
  }
  private func write<T: Encodable>(_ value: T, to url: URL) throws {
    try writeData(JSONEncoder().encode(value), to: url)
  }
  private func writeData(_ data: Data, to url: URL) throws {
    if memory != nil {
      memory![url] = data
      return
    }
    try writeProtected(data, to: url)
  }
  private func path(_ account: String) throws -> URL {
    guard account.count == 64, account.allSatisfy({ $0.isHexDigit }) else {
      throw ClientError.invalidResponse
    }
    return directory.appendingPathComponent(account + ".json")
  }
  func downloadsDirectory(_ account: String) throws -> URL? {
    guard memory == nil else { return nil }
    _ = try path(account)
    return directory.appendingPathComponent(account + ".downloads", isDirectory: true)
  }
  func checkedDownloadDirectory(_ access: CatalogSnapshotAccess) throws -> URL {
    try Task.checkCancellation()
    guard leases[access.account] == access.lease else { throw CancellationError() }
    guard let folder = try downloadsDirectory(access.account) else { throw DownloadError.storage }
    return folder
  }
  func lease(account: String) -> UUID {
    let id = UUID()
    setLease(id, for: account)
    return id
  }
  func retire(account: String, erase: Bool) throws {
    setLease(nil, for: account)
    if erase { try self.erase(account: account) }
  }
  private func setLease(_ lease: UUID?, for account: String) {
    if leases[account] != nil { discardCacheIndexes(for: account) }
    leases[account] = lease
    retainedLibraries[account] = nil
    revisions[account] = nil
    browseRevisions[account] = nil
    searchRevisions[account] = nil
    recentOrder[account] = lease == nil ? nil : [:]
  }
  func saveIfCurrent(_ state: QueueState, account: String, lease: UUID, revision: UInt64 = 0) throws
  {
    guard leases[account] == lease, revisions[account].map({ revision > $0 }) ?? true else {
      return
    }
    try save(state, account: account)
    revisions[account] = revision
  }
  func save(_ state: QueueState, account: String) throws {
    var clean = state
    clean.normalize()
    let url = try path(account)
    if let version = queueVersions[account], version.membership == clean.membershipRevision,
      version.playlist == clean.playlistID, queueFile(at: url) == version.file
    {
      try write(QueueProgress(clean, generation: version.generation), to: progressPath(url))
    } else {
      let generation = UUID()
      try write(QueueSnapshot(clean, generation: generation), to: url)
      remember(clean, generation: generation, account: account, url: url)
    }
  }
  private func queueFile(at url: URL) -> QueueFile? {
    if let memory { return memory[url] == nil ? nil : .memory }
    var info = stat()
    guard lstat(url.path, &info) == 0 else { return nil }
    return .disk(device: info.st_dev, inode: info.st_ino)
  }
  private func remember(_ state: QueueState, generation: UUID, account: String, url: URL) {
    queueVersions[account] = queueFile(at: url).map {
      QueueVersion(
        membership: state.membershipRevision, playlist: state.playlistID, generation: generation,
        file: $0)
    }
  }
  private func progressPath(_ queueURL: URL) -> URL {
    queueURL.deletingPathExtension().appendingPathExtension("progress.json")
  }
  func restore(account: String) throws -> QueueState? {
    let url = try path(account)
    guard let data = try read(url) else {
      queueVersions[account] = nil
      return nil
    }
    let decoder = JSONDecoder()
    let snapshot = try decoder.decode(QueueSnapshot.self, from: data)
    var state = snapshot.queue
    state.normalize()
    guard let generation = snapshot.generation else {
      queueVersions[account] = nil
      return state
    }
    if let version = queueVersions[account], version.generation == generation {
      state = QueueState(restoring: state, membershipRevision: version.membership)
    } else {
      remember(state, generation: generation, account: account, url: url)
    }
    if let data = try read(progressPath(url)),
      let progress = try? decoder.decode(QueueProgress.self, from: data)
    {
      progress.apply(to: &state, generation: generation)
    }
    return state
  }
  func erase(account: String) throws {
    let catalogDirectory = try catalogDirectory(account)
    let readingDirectory = try readingDirectory(account)
    discardCacheIndexes(for: account)
    let queueURL = try path(account)
    queueVersions[account] = nil
    if let memory {
      for url in memory.keys where [catalogDirectory, readingDirectory].contains(url.deletingLastPathComponent()) {
        self.memory?[url] = nil
      }
    }
    var failure: Error?
    var paths = [
      queueURL, progressPath(queueURL), try browsePath(account), try searchPath(account),
      try recentPath(account), try favoritePath(account), try mediaPath(account),
      queueURL.deletingPathExtension().appendingPathExtension("games.json"),
      catalogDirectory, readingDirectory,
    ]
    if let folder = try downloadsDirectory(account) { paths.append(folder) }
    for url in paths {
      if memory != nil {
        memory![url] = nil
      } else if FileManager.default.fileExists(atPath: url.path) {
        do { try FileManager.default.removeItem(at: url) } catch { failure = error }
      }
    }
    if let failure { throw failure }
  }
  private func favoritePath(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("favorites.json")
  }

  func favoriteOrder(_ access: CatalogSnapshotAccess) throws -> FavoriteOrder {
    guard leases[access.account] == access.lease else { throw CancellationError() }
    guard let data = try durableData(favoritePath(access.account), maximum: 32_768),
      let order = try? JSONDecoder().decode(FavoriteOrder.self, from: data),
      order.entries.allSatisfy({ musicIdentifier($0.library) && musicIdentifier($0.id) })
    else { return FavoriteOrder() }
    return order
  }

  func recordFavorite(_ entry: FavoriteOrder.Entry, saved: Bool, access: CatalogSnapshotAccess) throws {
    guard musicIdentifier(entry.library), musicIdentifier(entry.id) else { return }
    var order = try favoriteOrder(access)
    order.record(entry, saved: saved)
    try write(order, to: favoritePath(access.account))
  }

  private struct RecentAlbum: Codable {
    let library: String
    let album: String
  }
  private struct MediaPreferences: Codable {
    static let byteLimit = 4_000_000
    struct Place: Codable {
      var library: String?
      let item: String
      let position: Double
      var savedAt: Date?
      var pageCount: Int?
      var audiobook: Bool?
    }
    var photoDestination: Data?
    var pinnedFolders: [String]?
    var finishedTimeline: Bool?
    var places: [Place] = []

    func index(of item: LibraryMedia) -> Int? {
      places.firstIndex { $0.item == item.id && $0.library == item.libraryID }
        ?? places.firstIndex { $0.item == item.id && $0.library == nil }
    }
  }
  private func mediaPath(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("media.json")
  }
  private func mediaPreferences(_ access: CatalogSnapshotAccess) throws -> MediaPreferences {
    guard leases[access.account] == access.lease else { throw CancellationError() }
    let url = try mediaPath(access.account)
    guard let data = try durableData(url, maximum: MediaPreferences.byteLimit) else { return MediaPreferences() }
    return try JSONDecoder().decode(MediaPreferences.self, from: data)
  }
  func photoDestination(_ access: CatalogSnapshotAccess) throws -> Data? {
    try mediaPreferences(access).photoDestination
  }

  func savePhotoDestination(_ data: Data?, access: CatalogSnapshotAccess) throws {
    guard (data?.count ?? 0) <= 32_000 else { throw ClientError.invalidResponse }
    var preferences = try mediaPreferences(access)
    preferences.photoDestination = data
    try writeMediaPreferences(preferences, account: access.account)
  }

  func pinnedFolders(_ access: CatalogSnapshotAccess) throws -> [String] {
    try mediaPreferences(access).pinnedFolders ?? []
  }

  func finishedTimeline(_ access: CatalogSnapshotAccess) throws -> Bool {
    try mediaPreferences(access).finishedTimeline ?? true
  }

  func saveFinishedTimeline(_ timeline: Bool, access: CatalogSnapshotAccess) throws {
    var preferences = try mediaPreferences(access)
    preferences.finishedTimeline = timeline
    try write(preferences, to: mediaPath(access.account))
  }

  func savePinnedFolders(_ ids: [String], access: CatalogSnapshotAccess) throws {
    guard ids.allSatisfy(JellyfinID.valid), ids.count <= 100 else {
      throw ClientError.invalidResponse
    }
    var preferences = try mediaPreferences(access)
    preferences.pinnedFolders = ids
    try writeMediaPreferences(preferences, account: access.account)
  }
  func restoreBookPage(_ book: LibraryMedia, pageCount: Int, legacyPages: [Int] = [],
    access: CatalogSnapshotAccess) throws -> Int {
    guard pageCount > 0 else { return 0 }
    var preferences = try mediaPreferences(access)
    guard let index = preferences.index(of: book) else { return 0 }
    let saved = preferences.places[index]
    var page = Int(exactly: saved.position) ?? 0
    if saved.pageCount == legacyPages.count, saved.pageCount != pageCount, legacyPages.indices.contains(page) {
      page = legacyPages[page]
    }
    if !(0..<pageCount).contains(page) { page = 0 }
    if saved.pageCount != pageCount || saved.library != book.libraryID || saved.position != Double(page) {
      try Task.checkCancellation()
      preferences.places[index] = .init(
        library: book.libraryID, item: book.id, position: Double(page), savedAt: saved.savedAt,
        pageCount: pageCount)
      try? writeMediaPreferences(preferences, account: access.account)
    }
    return page
  }
  func resumePosition(_ item: LibraryMedia, access: CatalogSnapshotAccess) throws -> Double {
    let preferences = try mediaPreferences(access)
    guard let index = preferences.index(of: item) else { return item.resume }
    let value = preferences.places[index]
    let place = MediaPlace(id: value.item, position: value.position, savedAt: value.savedAt)
    return place.prefersServer(item) ? item.resume : value.position
  }
  func mediaPlaces(in library: String, access: CatalogSnapshotAccess) throws -> [MediaPlace] {
    try mediaPreferences(access).places.compactMap { place in
      guard place.library == library, JellyfinID.valid(place.item) else { return nil }
      return MediaPlace(
        id: place.item, position: place.position, savedAt: place.savedAt, pageCount: place.pageCount)
    }
  }

  func downloadedBookPlaces(_ ids: Set<DownloadedBook.ID>, access: CatalogSnapshotAccess) throws
    -> [DownloadedBook.ID: MediaPlace]
  {
    let preferences = try mediaPreferences(access)
    var places: [DownloadedBook.ID: MediaPlace] = [:]
    for place in preferences.places {
      guard let library = place.library else { continue }
      let id = DownloadedBook.ID(library: library, item: place.item)
      guard ids.contains(id), places[id] == nil else { continue }
      places[id] = MediaPlace(
        id: place.item, position: place.position, savedAt: place.savedAt, pageCount: place.pageCount)
    }
    return places
  }

  func saveMediaPosition(
    _ position: Double, item: String, library: String? = nil, pageCount: Int? = nil,
    audiobook: Bool = false, access: CatalogSnapshotAccess
  ) throws {
    try Task.checkCancellation()
    guard JellyfinID.valid(item), position.isFinite, position >= 0 else {
      throw ClientError.invalidResponse
    }
    var preferences = try mediaPreferences(access)
    preferences.places.removeAll { $0.item == item && ($0.library == library || $0.library == nil) }
    preferences.places.insert(
      .init(library: library, item: item, position: position, savedAt: .now, pageCount: pageCount,
        audiobook: audiobook ? true : nil), at: 0)
    var recent = 0
    preferences.places.removeAll { place in
      if place.pageCount != nil || place.audiobook == true { return false }
      recent += 1
      return recent > 100
    }
    try writeMediaPreferences(preferences, account: access.account)
  }
  private func writeMediaPreferences(_ preferences: MediaPreferences, account: String) throws {
    let data = try JSONEncoder().encode(preferences)
    guard data.count <= MediaPreferences.byteLimit else { throw ClientError.invalidResponse }
    try writeData(data, to: mediaPath(account))
  }
  func readingDirectory(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("reading")
      .appendingPathComponent("", isDirectory: true)
  }

  private func readingFile(_ access: CatalogSnapshotAccess, book: LibraryMedia? = nil,
    creating: Bool = false) throws -> URL {
    try Task.checkCancellation()
    guard leases[access.account] == access.lease else { throw CancellationError() }
    let root = try readingDirectory(access.account)
    if memory == nil {
      var info = stat()
      if lstat(root.path, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFDIR else { throw ClientError.invalidResponse }
      } else {
        guard errno == ENOENT else { throw ClientError.invalidResponse }
        if creating { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
      }
    }
    let name = book.map { storageKey([$0.libraryID ?? "", $0.id]) } ?? "preferences"
    return root.appendingPathComponent(name + ".json")
  }

  private func listsFile(_ library: String, access: CatalogSnapshotAccess, creating: Bool = false) throws -> URL {
    guard JellyfinID.valid(library) else { throw ClientError.invalidResponse }
    return try readingFile(access, creating: creating).deletingLastPathComponent()
      .appendingPathComponent(storageKey([library]) + ".lists")
  }

  func bookLists(in library: String, access: CatalogSnapshotAccess) throws -> BookLists {
    let file = try listsFile(library, access: access)
    guard let data = try durableData(file, maximum: 2_000_000) else { return BookLists() }
    var lists = try JSONDecoder().decode(BookLists.self, from: data)
    lists.queueLegacyFinishes()
    return lists
  }

  func toggleBook(
    _ item: LibraryMedia, in list: ReadingList, removingOnly: Bool = false, access: CatalogSnapshotAccess
  ) throws -> BookLists {
    guard item.isBook, let library = item.libraryID, JellyfinID.valid(item.id) else {
      throw ClientError.invalidResponse
    }
    return try updateBookLists(in: library, access: access) { lists in
      if removingOnly && !lists.contains(item.id, in: list) { return }
      lists.toggle(item.id, in: list)
    }
  }

  func updateBookLists(
    in library: String, access: CatalogSnapshotAccess, _ update: @Sendable (inout BookLists) -> Void
  ) throws -> BookLists {
    let current = try bookLists(in: library, access: access)
    var lists = current
    update(&lists)
    guard lists != current else { return current }
    let data = try JSONEncoder().encode(lists)
    guard data.count <= 2_000_000 else { throw ClientError.invalidResponse }
    try writeData(data, to: listsFile(library, access: access, creating: true))
    return lists
  }

  #if DEBUG
    func seedUnreadableReaderPreferences(_ access: CatalogSnapshotAccess) throws {
      let file = try readingFile(access)
      memory?[file] = Data(#"{"mode":"Reader","theme":"Future","face":"Sans","spacing":"Open","size":21}"#.utf8)
    }
  #endif

  func readerPreferences(_ access: CatalogSnapshotAccess) throws -> ReaderPreferences {
    let file = try readingFile(access)
    do {
      guard let data = try durableData(file, maximum: 4096) else { return ReaderPreferences() }
      return try ReaderPreferences(restoring: data)
    } catch {
      throw ReaderPreferences.Unreadable()
    }
  }

  func saveReaderPreferences(_ value: ReaderPreferences, access: CatalogSnapshotAccess) throws {
    guard value.isValid else { throw ClientError.invalidResponse }
    _ = try readerPreferences(access)
    try write(value, to: readingFile(access, creating: true))
  }

  func resetReaderPreferences(_ access: CatalogSnapshotAccess) throws {
    let file = try readingFile(access, creating: true)
    if memory == nil {
      var info = stat()
      if lstat(file.path, &info) == 0 {
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw ClientError.invalidResponse }
      } else if errno != ENOENT {
        throw ClientError.invalidResponse
      }
    }
    try write(ReaderPreferences(), to: file)
  }

  func bookGuideKeys(_ access: CatalogSnapshotAccess) throws -> Set<String> {
    try Task.checkCancellation()
    guard allowsReading(access, in: nil) else { throw CancellationError() }
    let directory = try readingDirectory(access.account)
    let urls: [URL]
    if let memory {
      urls = memory.keys.filter { $0.deletingLastPathComponent() == directory }
    } else if FileManager.default.fileExists(atPath: directory.path) {
      urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    } else {
      return []
    }
    return Set(urls.compactMap { url in
      let name = url.deletingPathExtension().lastPathComponent
      return url.pathExtension == "json" && name.count == 64 && name.allSatisfy(\.isHexDigit) ? name : nil
    })
  }

  func bookmarkedGuides(_ items: [LibraryMedia], in library: String, keys: Set<String>,
    access: CatalogSnapshotAccess) throws -> [String: BookGuide]
  {
    try Task.checkCancellation()
    guard allowsReading(access, in: library) else { throw CancellationError() }
    guard items.count <= MediaPage.size, JellyfinID.valid(library) else { throw ClientError.invalidResponse }
    var result: [String: BookGuide] = [:]
    for item in items {
      try Task.checkCancellation()
      guard item.libraryID == library, item.kind == .book, JellyfinID.valid(item.id)
      else { throw ClientError.invalidResponse }
      guard keys.contains(storageKey([library, item.id])) else { continue }
      let guide = try bookGuide(item, access: access)
      if !guide.marks.isEmpty { result[item.id] = guide }
    }
    return result
  }

  func bookGuide(_ item: LibraryMedia, access: CatalogSnapshotAccess) throws -> BookGuide {
    guard let data = try durableData(readingFile(access, book: item), maximum: 524_288) else {
      return BookGuide()
    }
    var guide = try JSONDecoder().decode(BookGuide.self, from: data)
    guide.update(count: guide.pageCount, chapters: guide.chapters)
    return guide
  }

  func saveBookGuide(_ guide: BookGuide, for item: LibraryMedia, access: CatalogSnapshotAccess) throws {
    let data = try JSONEncoder().encode(guide)
    guard data.count <= 524_288 else { throw ClientError.invalidResponse }
    try writeData(data, to: readingFile(access, book: item, creating: true))
  }

  private func recentPath(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("recent.json")
  }
  private func recentRows(account: String) throws -> [RecentAlbum] {
    let url = try recentPath(account)
    let data: Data
    if let memory {
      guard let saved = memory[url] else { return [] }
      data = saved
    } else {
      guard FileManager.default.fileExists(atPath: url.path) else { return [] }
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      data = try file.read(upToCount: 32_769) ?? Data()
    }
    guard data.count <= 32_768 else { return [] }
    return (try? JSONDecoder().decode([RecentAlbum].self, from: data)) ?? []
  }
  func homeOpening(account: String) -> HomeOpening {
    let preferences = (try? catalogPreferences(account: account)) ?? CatalogBrowsePreferences()
    var counts: [String: Int] = [:]
    if preferences.mediaMode == .music, preferences.home?.hidden.contains(.recent) != true {
      for row in (try? recentRows(account: account)) ?? []
      where musicIdentifier(row.library) && musicIdentifier(row.album) {
        counts[row.library, default: 0] += 1
      }
    }
    return HomeOpening(preferences: preferences, recentCounts: counts)
  }
  func recentAlbums(account: String, library: String) throws -> [String] {
    guard musicIdentifier(library) else { return [] }
    var seen = Set<String>()
    return Array(
      try recentRows(account: account).filter {
        $0.library == library && musicIdentifier($0.album) && seen.insert($0.album).inserted
      }.prefix(RecentAlbumPhase.historyLimit).map(\.album))
  }
  func acceptRecentAlbum(
    account: String, lease: UUID, library: String, album: String,
    revision: UInt64? = nil
  ) throws {
    guard leases[account] == lease, musicIdentifier(library), musicIdentifier(album) else { return }
    var rows = try recentRows(account: account).filter {
      musicIdentifier($0.library) && musicIdentifier($0.album)
        && !($0.library == library && $0.album == album)
    }
    let key = library + "/" + album
    var order = recentOrder[account] ?? [:]
    if let revision, let accepted = order[key], revision <= accepted { return }
    let insertion: Int
    if let revision {
      order[key] = revision
      insertion =
        rows.firstIndex { (order[$0.library + "/" + $0.album] ?? 0) < revision }
        ?? rows.endIndex
    } else {
      insertion = 0
    }
    rows.insert(RecentAlbum(library: library, album: album), at: insertion)
    var counts: [String: Int] = [:]
    rows = rows.filter { row in
      counts[row.library, default: 0] += 1
      return counts[row.library, default: 0] <= RecentAlbumPhase.historyLimit
    }
    while try JSONEncoder().encode(rows).count > 32_768 { rows.removeLast() }
    let retained = Set(rows.map { $0.library + "/" + $0.album })
    recentOrder[account] = order.filter { retained.contains($0.key) }
    try write(rows, to: recentPath(account))
  }
  private func searchPath(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("search-recents.json")
  }
  private func searchRows(account: String) throws -> [RecentSearchIdentity] {
    let url = try searchPath(account)
    guard let data = try durableData(url, maximum: 8192) else { return [] }
    let decoded = try JSONDecoder().decode([RecentSearchIdentity].self, from: data)
    guard decoded.count <= RecentSearchIdentity.limit else { throw ClientError.invalidResponse }
    var seen = Set<RecentSearchIdentity>()
    return decoded.filter { seen.insert($0).inserted }
  }
  func searchRecents(account: String, lease: UUID, library: String) throws -> [RecentSearchIdentity]
  {
    guard leases[account] == lease else { return [] }
    return ((try? searchRows(account: account)) ?? []).filter { $0.library == library }
  }
  func changeSearchRecent(
    _ value: RecentSearchIdentity, removing: Bool, account: String, lease: UUID, revision: UInt64
  ) throws {
    guard leases[account] == lease,
      searchRevisions[account].map({ revision > $0 }) ?? true
    else { return }
    var rows = try searchRows(account: account).filter { $0 != value }
    if !removing { rows.insert(value, at: 0) }
    rows = Array(rows.prefix(RecentSearchIdentity.limit))
    try write(rows, to: searchPath(account))
    searchRevisions[account] = revision
  }
  func boundedData(_ url: URL, maximum: Int) throws -> Data? {
    do { return try durableData(url, maximum: maximum) }
    catch ClientError.invalidResponse { return nil }
  }
  func durableData(_ url: URL, maximum: Int) throws -> Data? {
    if let memory {
      guard let data = memory[url] else { return nil }
      guard (1...maximum).contains(data.count) else { throw ClientError.invalidResponse }
      return data
    }
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    if descriptor < 0 {
      guard errno != ENOENT else { return nil }
      throw ClientError.invalidResponse
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_nlink == 1, info.st_size > 0, info.st_size <= maximum,
      let data = try handle.read(upToCount: maximum + 1), data.count == info.st_size
    else { throw ClientError.invalidResponse }
    return data
  }
  private var layoutURL: URL { directory.appendingPathComponent("music-layout.json") }
  func catalogLayout(migratingFeedbackFor account: String? = nil) throws -> CatalogLayout {
    guard let data = try boundedData(layoutURL, maximum: 128) else { return .grid }
    let decoder = JSONDecoder()
    if let layout = try? decoder.decode(CatalogLayout.self, from: data) { return layout }

    struct LegacyPreferences: Decodable {
      let layout: CatalogLayout
      let selectionFeedback: Bool
    }
    guard let old = try? decoder.decode(LegacyPreferences.self, from: data) else { return .grid }
    if !old.selectionFeedback, let account, leases[account] == nil {
      var preferences = try catalogPreferences(account: account)
      if preferences.selectionHaptics == nil {
        preferences.selectionHaptics = false
        try writeCatalogPreferences(preferences, account: account)
      }
    }
    try write(old.layout, to: layoutURL)
    return old.layout
  }
  func saveCatalogLayout(_ layout: CatalogLayout, revision: UInt64) throws {
    guard revision > devicePreferenceRevision else { return }
    try write(layout, to: layoutURL)
    devicePreferenceRevision = revision
  }
  private func browsePath(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("browse.json")
  }
  private static let catalogPreferencesLimit = 32_768
  func catalogPreferences(account: String) throws -> CatalogBrowsePreferences {
    guard let data = try boundedData(browsePath(account), maximum: Self.catalogPreferencesLimit) else {
      return CatalogBrowsePreferences()
    }
    return (try? JSONDecoder().decode(CatalogBrowsePreferences.self, from: data))
      ?? CatalogBrowsePreferences()
  }
  func saveCatalogPreferencesIfCurrent(
    _ value: CatalogBrowsePreferences, account: String, lease: UUID, revision: UInt64
  ) throws {
    guard leases[account] == lease,
      browseRevisions[account].map({ revision > $0 }) ?? true
    else { return }
    try writeCatalogPreferences(value, account: account)
    browseRevisions[account] = revision
  }
  private func writeCatalogPreferences(_ value: CatalogBrowsePreferences, account: String) throws {
    let data = try JSONEncoder().encode(value)
    guard data.count <= Self.catalogPreferencesLimit else { throw ClientError.invalidResponse }
    try writeData(data, to: browsePath(account))
  }
  private func catalogDirectory(_ account: String) throws -> URL {
    try path(account).deletingPathExtension().appendingPathExtension("playlists")
      .appendingPathComponent("", isDirectory: true)
  }
  private func catalogFile(_ access: CatalogSnapshotAccess, library: String, suffix: String) throws
    -> URL?
  {
    guard leases[access.account] == access.lease, musicIdentifier(library) else { return nil }
    return try catalogDirectory(access.account).appendingPathComponent(library + "." + suffix)
  }
  private func allowsMedia(_ access: CatalogSnapshotAccess, section: MediaSection?, library: String?) -> Bool {
    guard access.storage === self, leases[access.account] == access.lease else { return false }
    guard let section, let library else { return true }
    return retainedLibraries[access.account]?[section]?.contains(library) != false
  }

  func allowsArtwork(_ key: ArtworkCache.Key, access: CatalogSnapshotAccess) -> Bool {
    allowsMedia(access, section: key.section, library: key.library)
  }

  private func artworkSuffix(_ section: MediaSection?) -> String {
    section.map { "artwork-" + $0.rawValue } ?? "artwork"
  }

  private func artworkURL(_ key: ArtworkCache.Key, access: CatalogSnapshotAccess) throws -> URL? {
    guard memory == nil, allowsArtwork(key, access: access),
      let library = key.library, let tag = key.tag, !tag.isEmpty, !key.image.isEmpty,
      let folder = try catalogFile(access, library: library, suffix: artworkSuffix(key.section))
    else { return nil }
    return folder.appendingPathComponent(storageKey([key.image, tag]) + ".cover")
  }

  func cachedArtwork(_ key: ArtworkCache.Key, access: CatalogSnapshotAccess) throws -> Data? {
    try Task.checkCancellation()
    guard let file = try artworkURL(key, access: access),
      let data = try boundedData(file, maximum: 3_000_000) else { return nil }
    let folder = file.deletingLastPathComponent()
    cacheFolders[folder, default: MediaCacheFolder(at: folder, kind: .covers)].touch(file)
    return data
  }

  func cacheArtwork(_ data: Data, key: ArtworkCache.Key, access: CatalogSnapshotAccess) throws {
    try Task.checkCancellation()
    guard !data.isEmpty, data.count <= 3_000_000,
      let file = try artworkURL(key, access: access) else { return }
    try writeCache(data, to: file, kind: .covers)
  }

  private func writeCache(_ data: Data, to file: URL, kind: MediaCacheFolder.Kind) throws {
    let folder = file.deletingLastPathComponent()
    if cacheFolders[folder] == nil || !FileManager.default.fileExists(atPath: folder.path) {
      try prepareCatalogFolder(for: file)
      cacheFolders[folder] = MediaCacheFolder(at: folder, kind: kind)
    }
    try cacheFolders[folder]?.store(data, at: file)
  }

  private func discardCacheIndexes(for account: String) {
    cacheFolders = cacheFolders.filter { url, _ in
      url.deletingLastPathComponent().deletingPathExtension().lastPathComponent != account
    }
  }

  func listeningTime(
    _ access: CatalogSnapshotAccess, adding delta: [String: Double] = [:], now: Date
  ) throws -> ListeningDevice {
    guard leases[access.account] == access.lease else { throw CancellationError() }
    let url = try catalogDirectory(access.account).appendingPathComponent("listening-time")
    let saved = try durableData(url, maximum: 32_768)
    var ledger = try saved.map { try PropertyListDecoder().decode(ListeningLedger.self, from: $0) }
      ?? ListeningLedger()
    let snapshot = ledger.update(delta, now: now)
    if saved == nil || !delta.isEmpty {
      try prepareCatalogFolder(for: url)
      try writeData(PropertyListEncoder().encode(ledger), to: url)
    }
    return snapshot
  }

  private func desktopListeningFile(_ account: String) throws -> URL {
    try catalogDirectory(account).appendingPathComponent("desktop-listening")
  }

  func clearDesktopListening(account: String) throws {
    try removeCatalogFile(desktopListeningFile(account))
  }

  func clearDesktopRankings(_ access: CatalogSnapshotAccess) throws {
    guard access.storage === self, leases[access.account] == access.lease else { throw CancellationError() }
    let file = try desktopListeningFile(access.account)
    do {
      guard let data = try durableData(file, maximum: DesktopListeningSnapshot.byteLimit) else { return }
      let saved = try JSONDecoder().decode(DesktopListeningSnapshot.self, from: data)
      guard saved.rankings != nil else { return }
      let totals = DesktopListeningSnapshot(scope: saved.scope, synced: saved.synced, peers: saved.peers, rankings: nil)
      try saveDesktopListening(totals, access: access)
    } catch {
      try removeCatalogFile(file)
    }
  }

  func desktopListening(_ access: CatalogSnapshotAccess, scope: String, sharing: Bool?, now: Date) throws
    -> DesktopListeningSnapshot?
  {
    try Task.checkCancellation()
    guard access.storage === self, leases[access.account] == access.lease else { throw CancellationError() }
    let file = try desktopListeningFile(access.account)
    guard let data = try boundedData(file, maximum: DesktopListeningSnapshot.byteLimit) else { return nil }
    let phone = try listeningTime(access, now: now)
    let snapshot: DesktopListeningSnapshot
    do {
      snapshot = try JSONDecoder().decode(DesktopListeningSnapshot.self, from: data)
      guard snapshot.scope == scope, snapshot.synced.timeIntervalSinceReferenceDate.isFinite,
        snapshot.synced >= ListeningPeriod.year.start(at: now, calendar: ListeningDay.calendar),
        snapshot.rankings?.enabled != false else { throw ClientError.invalidResponse }
      try ListeningExchange.validate(snapshot.peers + [phone], phone: phone.id)
      try snapshot.rankings?.validate(for: Set(snapshot.peers.map(\.id)))
    } catch {
      try removeCatalogFile(file)
      return nil
    }
    let retained = snapshot.retained(in: ListeningWindow(.year, now: now).availableDays, sharing: sharing == true)
    guard sharing != nil else { return retained }
    if retained.rankings != snapshot.rankings || retained.peers != snapshot.peers {
      try saveDesktopListening(retained, access: access)
    }
    return retained
  }

  func saveDesktopListening(_ value: DesktopListeningSnapshot?, access: CatalogSnapshotAccess) throws {
    guard access.storage === self, leases[access.account] == access.lease else { throw CancellationError() }
    let file = try desktopListeningFile(access.account)
    guard let value else { return try removeCatalogFile(file) }
    try Task.checkCancellation()
    let retained = value.retained(in: ListeningWindow(.year, now: value.synced).availableDays, sharing: true)
    let data = try JSONEncoder().encode(retained)
    guard data.count <= DesktopListeningSnapshot.byteLimit else { throw ClientError.invalidResponse }
    try Task.checkCancellation()
    try prepareCatalogFolder(for: file)
    try writeData(data, to: file)
  }

  private static let listeningMonths = (0..<13).map { "listens-\($0)" }
  private func listeningMonth(_ date: Date) -> Int {
    let calendar = Calendar(identifier: .gregorian)
    let year = calendar.component(.year, from: date)
    return (year * 12 + calendar.component(.month, from: date)) % Self.listeningMonths.count
  }
  private static let timeMonths = (0..<13).map { "item-time-\($0)" }
  private func itemTime(_ url: URL) throws -> [String: [String: Double]] {
    guard let data = try durableData(url, maximum: ListeningHistory.monthByteLimit) else { return [:] }
    return try PropertyListDecoder().decode([String: [String: Double]].self, from: data)
  }

  func addItemTime(_ additions: [String: Double], for slice: ListeningSlice, now: Date,
    access: CatalogSnapshotAccess) throws {
    guard let date = ListeningDay.parse(slice.day),
      date >= ListeningPeriod.year.start(at: now, calendar: ListeningDay.calendar),
      let url = try catalogFile(access, library: slice.library, suffix: Self.timeMonths[listeningMonth(date)])
    else { return }
    let first = ListeningDay.key(ListeningPeriod.year.start(at: now, calendar: ListeningDay.calendar))
    var month = try itemTime(url).filter { $0.key >= first }
    for (id, seconds) in additions where JellyfinID.valid(id) && seconds.isFinite && seconds > 0 {
      month[slice.day, default: [:]][id, default: 0] += seconds
    }
    var data = try PropertyListEncoder().encode(month)
    while data.count > ListeningHistory.monthByteLimit, let oldest = month.keys.min() {
      month.removeValue(forKey: oldest)
      data = try PropertyListEncoder().encode(month)
    }
    try prepareCatalogFolder(for: url)
    try writeData(data, to: url)
  }

  func listeningItems(libraries: [String], sharing: Bool, access: CatalogSnapshotAccess, now: Date)
    throws -> ListeningItems
  {
    let histories = try libraries.map { library in
      var history = try listeningHistory(in: library, access: access, now: now)
      for suffix in Self.timeMonths {
        try Task.checkCancellation()
        guard let url = try catalogFile(access, library: library, suffix: suffix) else { throw CancellationError() }
        history.elapsed.merge(try itemTime(url)) { first, _ in first }
      }
      return history
    }
    return ListeningItems.combining(histories, forSharing: sharing, now: now)
  }

  private func readListeningMonth(_ url: URL, now: Date) throws -> ListeningHistory {
    try Task.checkCancellation()
    guard let data = try durableData(url, maximum: ListeningHistory.monthByteLimit) else {
      return ListeningHistory()
    }
    var history = try PropertyListDecoder().decode(ListeningHistory.self, from: data)
    history.retainYear(at: now)
    return history
  }
  func listeningHistory(in library: String, access: CatalogSnapshotAccess, now: Date) throws
    -> ListeningHistory
  {
    let months = Self.listeningMonths
    let current = listeningMonth(now)
    var history = ListeningHistory()
    for offset in 1...months.count {
      let suffix = months[(current + offset) % months.count]
      guard let url = try catalogFile(access, library: library, suffix: suffix)
      else { throw CancellationError() }
      history.include(try readListeningMonth(url, now: now))
    }
    return history
  }
  func recordListening(
    _ play: ListeningHistory.Play, occurrence: UUID, start: ListeningProgress.Start,
    in library: String, access: CatalogSnapshotAccess
  ) throws {
    guard JellyfinID.valid(play.song), play.album.map(JellyfinID.valid) != false,
      play.date.timeIntervalSinceReferenceDate.isFinite else { return }
    let suffix = Self.listeningMonths[listeningMonth(play.date)]
    guard let url = try catalogFile(access, library: library, suffix: suffix) else { return }
    var history = try readListeningMonth(url, now: play.date)
    if start == .restored, history.lastOccurrence == nil {
      let prior = try listeningHistory(in: library, access: access, now: play.date)
      if prior.lastOccurrence == occurrence { return }
    }
    guard history.record(play, occurrence: occurrence, start: start) else { return }
    let data = try PropertyListEncoder().encode(history)
    guard data.count <= ListeningHistory.monthByteLimit else { throw ClientError.invalidResponse }
    try prepareCatalogFolder(for: url)
    try writeData(data, to: url)
  }
  private static let previousTimelineExtension = "web"

  private func movePreviousTimelineSeed(from previous: URL, to destination: URL) throws {
    if memory != nil {
      if let data = memory?.removeValue(forKey: previous), memory?[destination] == nil {
        memory?[destination] = data
      }
    } else if (try? previous.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
      if FileManager.default.fileExists(atPath: destination.path) {
        try removeCatalogFile(previous)
      } else {
        try FileManager.default.moveItem(at: previous, to: destination)
      }
    }
  }

  func savedTimelineSeed(_ access: CatalogSnapshotAccess, library: String) throws -> [MusicItem]? {
    guard let url = try catalogFile(access, library: library, suffix: "timeline") else {
      return nil
    }
    let previous = url.deletingPathExtension().appendingPathExtension(
      Self.previousTimelineExtension)
    try movePreviousTimelineSeed(from: previous, to: url)
    guard let data = try boundedData(url, maximum: MusicTimelineSeed.byteLimit) else { return nil }
    return try PropertyListDecoder().decode(MusicTimelineSeed.self, from: data).accepted(
      for: library)
  }
  func saveTimelineSeed(_ items: [MusicItem], access: CatalogSnapshotAccess, library: String) throws
  {
    let seed = MusicTimelineSeed(version: 1, library: library, items: items)
    guard let url = try catalogFile(access, library: library, suffix: "timeline"),
      seed.hasValidItems
    else { return }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    let data = try encoder.encode(seed)
    guard data.count <= MusicTimelineSeed.byteLimit else {
      try removeCatalogFile(url)
      return
    }
    try prepareCatalogFolder(for: url)
    try writeData(data, to: url)
  }
  func savedPlaylists(
    _ access: CatalogSnapshotAccess, library: String, scope: UUID, onIndex: PlaylistUpdate? = nil
  ) async throws -> MusicPlaylistSnapshot.Restored?
  {
    guard let url = try catalogFile(access, library: library, suffix: "plist"),
      let data = try boundedData(url, maximum: MusicPlaylistSnapshot.byteLimit)
    else { return nil }
    if let onIndex {
      guard let summaries = try MusicPlaylistSnapshot.summaries(in: data, library: library) else {
        return nil
      }
      await onIndex(summaries)
    }
    let restored = try await MusicPlaylistSnapshot.decode(data, library: library, scope: scope)
    return leases[access.account] == access.lease ? restored : nil
  }
  func savePlaylists(
    _ playlists: [MusicPlaylist], details: [PlaylistContents],
    access: CatalogSnapshotAccess, library: String
  ) throws {
    try Task.checkCancellation()
    guard let url = try catalogFile(access, library: library, suffix: "plist") else { return }
    let encoder = PropertyListEncoder()
    encoder.outputFormat = .binary
    func encoded(_ details: [PlaylistContents]) throws -> Data? {
      guard
        let snapshot = MusicPlaylistSnapshot(
          library: library, playlists: playlists, details: details)
      else { return nil }
      let data = try encoder.encode(snapshot)
      return data.count <= MusicPlaylistSnapshot.byteLimit ? data : nil
    }
    guard let data = try encoded(details) ?? (details.isEmpty ? nil : encoded([])) else {
      try removeCatalogFile(url)
      return
    }
    if (try? boundedData(url, maximum: MusicPlaylistSnapshot.byteLimit)) == data { return }
    try prepareCatalogFolder(for: url)
    try writeData(data, to: url)
  }
  private func prepareCatalogFolder(for url: URL) throws {
    if memory == nil {
      var folder = url.deletingLastPathComponent()
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      var attributes = URLResourceValues()
      attributes.isExcludedFromBackup = true
      try folder.setResourceValues(attributes)
    }
  }
  private func removeCatalogFile(_ url: URL) throws {
    if memory != nil {
      memory?[url] = nil
    } else if FileManager.default.fileExists(atPath: url.path) {
      try FileManager.default.removeItem(at: url)
    }
  }
  func clearPlaylists(_ access: CatalogSnapshotAccess, library: String) throws {
    if let url = try catalogFile(access, library: library, suffix: "plist") {
      try removeCatalogFile(url)
    }
  }
  func retainCatalogLibraries(
    _ ids: Set<String>, access: CatalogSnapshotAccess, section: MediaSection? = nil
  ) throws {
    guard !Task.isCancelled, leases[access.account] == access.lease else { return }
    if let section { retainedLibraries[access.account, default: [:]][section] = ids }
    let artwork = artworkSuffix(section)
    let folder = try catalogDirectory(access.account)
    let urls: [URL]
    if let memory {
      urls = memory.keys.filter { $0.deletingLastPathComponent() == folder }
    } else {
      guard FileManager.default.fileExists(atPath: folder.path) else { return }
      urls = try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: nil)
    }
    for url in urls {
      let suffix = url.pathExtension
      let library = url.deletingPathExtension().lastPathComponent
      guard musicIdentifier(library) else { continue }
      if suffix == artwork {
        guard !ids.contains(library) else { continue }
        cacheFolders = cacheFolders.filter { $0.key.path != url.path }
        try removeCatalogFile(url)
      } else if section != nil {
        continue
      } else if suffix == Self.previousTimelineExtension, ids.contains(library) {
        let destination = url.deletingPathExtension().appendingPathExtension("timeline")
        try? movePreviousTimelineSeed(from: url, to: destination)
      } else if !ids.contains(library),
        ["plist", "timeline", Self.previousTimelineExtension].contains(suffix)
          || Self.listeningMonths.contains(suffix) || Self.timeMonths.contains(suffix)
      {
        try removeCatalogFile(url)
      }
    }
  }
  func connections() throws -> [Connection] {
    if memory == nil {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let url = directory.appendingPathComponent("connections.json")
    guard let data = try read(url) else { return [] }
    var seen = Set<String>()
    return try JSONDecoder().decode([Connection].self, from: data).filter {
      seen.insert($0.id).inserted
    }
  }
  func removeSavedConnection(account: String) throws {
    try retire(account: account, erase: true)
    let saved = try connections()
    try saveConnections(saved.filter { $0.id != account })
  }
  func saveConnections(_ connections: [Connection]) throws {
    try write(connections, to: directory.appendingPathComponent("connections.json"))
  }
}

extension LibraryStorage {
  func allowsReading(_ access: CatalogSnapshotAccess, in library: String?) -> Bool {
    allowsMedia(access, section: .books, library: library)
  }

  private func scanDirectory(_ cache: ScanCache) throws -> URL {
    try Task.checkCancellation()
    guard allowsReading(cache.access, in: cache.library) else { throw CancellationError() }
    if memory != nil { throw ClientError.invalidResponse }
    return try readingDirectory(cache.access.account).appendingPathComponent("Text", isDirectory: true)
  }

  func readScan(_ cache: ScanCache, at index: Int) throws -> ScannedPage? {
    let folder = try scanDirectory(cache)
    let url = folder.appendingPathComponent(cache.prefix + String(index))
    guard index >= 0, let data = try boundedData(url, maximum: 100_000),
      let page = try? JSONDecoder().decode(ScannedPage.self, from: data) else { return nil }
    cacheFolders[folder, default: MediaCacheFolder(at: folder, kind: .scans)].touch(url)
    return page
  }

  func storedScans(_ cache: ScanCache) throws -> Set<Int> {
    if memory != nil {
      guard allowsReading(cache.access, in: cache.library) else { throw CancellationError() }
      return []
    }
    let folder = try scanDirectory(cache)
    do {
      let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      return Set(names.compactMap(cache.index(of:)))
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
  }

  func writeScan(_ page: ScannedPage, at index: Int, cache: ScanCache) throws {
    let folder = try scanDirectory(cache)
    guard index >= 0 else { return }
    let data = try JSONEncoder().encode(page)
    guard data.count <= 100_000 else { return }
    try writeCache(data, to: folder.appendingPathComponent(cache.prefix + String(index)), kind: .scans)
  }
}
