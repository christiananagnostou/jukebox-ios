import Foundation
import Observation

struct MediaPlace: Sendable, Equatable, Identifiable {
  let id: String
  let position: Double
}

enum MediaLayout: String, CaseIterable, Sendable {
  case grid = "Grid"
  case list = "List"
  case wall = "Wall"
  case index = "Overview"
}

enum MediaShelf: CaseIterable, Identifiable, Sendable {
  case local, resume, newest, favorites, unwatched, recordings, videos

  var id: Self { self }

  func request(in library: MediaLibrary, places: [MediaPlace]) -> MediaQuery? {
    var query = MediaQuery(library: library, sort: .newest, limit: 12)
    switch self {
    case .local:
      query.ids = places.filter { $0.position > 0 }.prefix(query.limit).map(\.id)
      if query.ids.isEmpty { return nil }
    case .resume:
      guard library.section != .photos else { return nil }
      query.playback = .resume
    case .newest: break
    case .favorites: query.favorites = true
    case .unwatched:
      guard library.section == .movies else { return nil }
      query.playback = .unplayed
      query.sort = .rating
    case .recordings:
      guard library.section == .books else { return nil }
      query.kind = .audioBook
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
  let library: MediaBrowser
  let search: MediaBrowser
  let shelves: [MediaShelf: MediaBrowser]
  private(set) var libraries: [MediaLibrary] = []
  private(set) var selected: MediaLibrary?
  private(set) var phase: Phase = .idle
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
  @ObservationIgnored private var generation = UUID()
  @ObservationIgnored private var scope = UUID()
  @ObservationIgnored private var indexRequest: UUID?
  @ObservationIgnored private var placeRequest: UUID?

  init(section: MediaSection, service: any MediaCatalogServing) {
    self.section = section
    self.service = service
    if section == .photos { searchLayout = .grid }
    library = MediaBrowser(section: section, service: service)
    search = MediaBrowser(section: section, service: service)
    shelves = Dictionary(
      uniqueKeysWithValues: MediaShelf.allCases.map {
        ($0, MediaBrowser(section: section, service: service))
      })
    for feed in feeds { feed.revoked = { [weak self] in self?.revoke() } }
  }

  private var feeds: [MediaBrowser] { [library, search] + shelves.values }

  func open(refresh: Bool = false) async {
    if !refresh, phase != .idle, phase != .opening { return }
    if selected == nil {
      phase = .opening
    } else {
      for feed in feeds { feed.stopPaging() }
    }
    let ticket = UUID()
    generation = ticket
    defer {
      if ticket == generation && phase == .opening { phase = .idle }
    }
    do {
      let available = try await service.mediaLibraries(for: section)
      guard generation == ticket, !Task.isCancelled else { return }
      let previous = selected
      libraries = available.filter { $0.section == section }
      guard let next = libraries.first(where: { $0.id == previous?.id }) ?? libraries.first else {
        clear()
        phase = .empty
        return
      }
      if previous != next {
        select(next)
      } else {
        changes.removeAll()
        indexRequest = nil
        index = nil
        indexFailed = false
        for feed in feeds { feed.markForRefresh() }
      }
    } catch {
      guard ticket == generation, !Task.isCancelled else { return }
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
    clear()
    selected = target
    for feed in feeds { feed.connect(target) }
    libraryOptions = MediaQuery(library: target, sort: section == .photos ? .newest : .title)
    searchOptions = MediaQuery(library: target)
    phase = .ready
  }

  private func clear() {
    generation = UUID()
    scope = UUID()
    indexRequest = nil
    placeRequest = nil
    selected = nil
    index = nil
    indexFailed = false
    places = []
    searchText = ""
    libraryOptions = nil
    searchOptions = nil
    searchAnchor = nil
    libraryAnchor = nil
    notice = nil
    changes = [:]
    edits = []
    for feed in feeds { feed.connect(nil) }
  }

  private func denied(_ error: Error) -> Bool {
    error as? ClientError == .forbidden || error as? ClientError == .unauthorized
  }

  private func revoke() {
    libraries = []
    clear()
    phase = .failed("This library is unavailable. Check your account and try again.")
  }

  func request(for page: MediaTab) -> MediaQuery? {
    guard page != .home else { return nil }
    if page == .library { return libraryOptions }
    guard var request = searchOptions else { return nil }
    request.text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return request
  }

  func configure(_ query: MediaQuery, on page: MediaTab) {
    guard query.library == selected else { return }
    if page == .search {
      searchOptions = query
      searchAnchor = nil
    } else {
      libraryOptions = query
      libraryAnchor = nil
      if layout == .index { layout = .grid }
    }
  }

  func loadIndex() async {
    guard let selected, index == nil else { return }
    let ticket = UUID()
    indexRequest = ticket
    indexFailed = false
    defer { if indexRequest == ticket { indexRequest = nil } }
    do {
      let result = try await service.mediaIndex(selected)
      if ticket == indexRequest, !Task.isCancelled { index = result }
    } catch {
      guard indexRequest == ticket, !Task.isCancelled else { return }
      if denied(error) { revoke() } else { indexFailed = true }
    }
  }

  func loadPlaces(_ access: CatalogSnapshotAccess?) async {
    guard let access, let selected else { return }
    let ticket = UUID()
    placeRequest = ticket
    let values = try? await access.storage.mediaPlaces(in: selected.id, access: access)
    guard !Task.isCancelled, ticket == placeRequest, let values else { return }
    if places != values { places = values }
  }

  func homeRows(_ target: MediaShelf) -> [LibraryMedia] {
    guard let selected else { return [] }
    var seen = Set<String>()
    for shelf in MediaShelf.allCases {
      guard let query = shelf.request(in: selected, places: places), let feed = shelves[shelf],
        feed.query == query
      else { continue }
      var items = Array(feed.items.prefix(query.limit))
      if shelf == .local {
        items = query.ids.compactMap { id in items.first { $0.id == id } }
      } else if shelf == .resume {
        items.removeAll { item in places.contains { $0.id == item.id } }
      }
      let rows = items.filter { seen.insert($0.id).inserted }
      if shelf == target { return rows }
    }
    return []
  }

  func has(_ mark: MediaMark, on item: LibraryMedia) -> Bool {
    changes[mark]?[item.id] ?? (mark == .favorite ? item.favorite : item.played)
  }

  func toggle(_ mark: MediaMark, on item: LibraryMedia) async {
    guard let library = selected, library.id == item.libraryID, mark.allows(item.kind),
      edits.insert(item.id).inserted
    else { return }
    let value = !has(mark, on: item)
    let owner = scope
    defer { if scope == owner { edits.remove(item.id) } }
    do {
      try await service.setMediaMark(mark, item: item, in: library, value: value)
      guard scope == owner else { return }
      changes[mark, default: [:]][item.id] = value
      for feed in feeds {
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
