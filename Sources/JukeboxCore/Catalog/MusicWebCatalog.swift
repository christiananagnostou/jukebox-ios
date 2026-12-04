import Foundation
import Observation

struct MusicWebCamera: Equatable {
  let center: CGPoint
  let zoom: CGFloat
}

@MainActor @Observable final class MusicWebCatalog {
  enum Phase: Equatable {
    case idle, loading, ready
    case failed(String)
  }
  let id = UUID()
  @ObservationIgnored private(set) var graph = MusicWebGraph()
  @ObservationIgnored var camera: MusicWebCamera?
  @ObservationIgnored var lastViewportCommand: UUID?
  private(set) var genre: MusicWebGenre?
  private(set) var neighborhood: MusicWebNeighborhood?
  private(set) var neighborhoodRevision = -1
  @ObservationIgnored private var cameras: [MusicWebGenre: MusicWebCamera] = [:]
  @ObservationIgnored private var overviewCamera: MusicWebCamera?
  var timelineCollage: MusicTimelineCollage?
  @ObservationIgnored var timelinePosition = MusicTimelinePosition()
  private(set) var timeline: MusicReleaseTimeline?
  @ObservationIgnored private var timelineRevision = -1
  func prepareTimeline() async {
    guard timelineRevision != revision else { return }
    let source = graph
    let version = revision
    let work = Task.detached(priority: .userInitiated) { try MusicReleaseTimeline(source) }
    let result = await withTaskCancellationHandler {
      try? await work.value
    } onCancel: {
      work.cancel()
    }
    guard !Task.isCancelled, let result else { return }
    timelineRevision = version
    if let focus = timelineCollage {
      let albums = result.albums(in: focus.period)
      if albums.count < 2 {
        timelineCollage = nil
      } else if result.albumIndex(focus.albumID, in: focus.period) == nil {
        timelineCollage = MusicTimelineCollage(period: focus.period, albumID: albums[0].id)
      }
    }
    timeline = result
  }
  var selected: String?

  func showGenre(_ next: MusicWebGenre?) {
    guard next != genre else { return }
    if let genre { cameras[genre] = camera } else { overviewCamera = camera }
    genre = next
    camera = next.flatMap { cameras[$0] } ?? (next == nil ? overviewCamera : nil)
    neighborhood = nil
    neighborhoodRevision = -1
    lastViewportCommand = nil
    selected = nil
  }

  func prepareNeighborhood() async {
    guard let genre, neighborhoodRevision != revision else { return }
    let source = graph
    let version = revision
    let work = Task.detached(priority: .userInitiated) { try source.neighborhood(genre) }
    let result = await withTaskCancellationHandler {
      try? await work.value
    } onCancel: {
      work.cancel()
    }
    guard !Task.isCancelled, self.genre == genre, let result else { return }
    neighborhoodRevision = version
    neighborhood = result
  }

  private(set) var revision = 0
  private(set) var phase = Phase.idle
  enum ProjectionBatch: Equatable {
    case growing(Int)
    case settled(Int)
  }
  var projectionBatch: ProjectionBatch {
    let version = revision
    guard phase == .loading else { return .settled(version) }
    let pages = max(1, (graph.items.count + 39) / 40)
    return .growing(Int.bitWidth - pages.leadingZeroBitCount)
  }
  private struct Cursor {
    var offset = 0
    var ended = false
    var lastFullIDs: [String]?
    var emptyPages = 0
  }
  @ObservationIgnored private var cursors = [MusicCategory: Cursor]()
  @ObservationIgnored private var next = MusicCategory.albums
  @ObservationIgnored private var request = UUID()
  @ObservationIgnored private var restored = false
  @ObservationIgnored private var unconfirmed = Set<String>()
  @ObservationIgnored private var replacements: [String: MusicItem] = [:]
  @ObservationIgnored private var refreshed: ContinuousClock.Instant?

  func seed(_ items: [MusicItem]) {
    let before = graph.order.count
    for item in items where graph.items[item.id] == nil {
      graph.append(item)
      if graph.items[item.id] != nil { unconfirmed.insert(item.id) }
    }
    if before != graph.order.count { revision += 1 }
  }

  func load(
    library: String, favorites: Bool, snapshot: CatalogSnapshotAccess?,
    initial: [MusicItem], first: MusicCategory,
    current: @escaping @MainActor () -> Bool,
    page: (CatalogQuery) async throws -> CatalogPage,
    reject: (Error) -> Bool
  ) async {
    guard current(), !Task.isCancelled else { return }
    if let refreshed, ContinuousClock.now - refreshed < .seconds(300), phase == .ready { return }
    if phase == .ready {
      cursors = [:]
      unconfirmed = Set(graph.order)
    }
    let token = UUID()
    request = token
    let valid = { self.request == token && current() && !Task.isCancelled }
    phase = .loading
    defer { if request == token && phase == .loading { phase = .idle } }
    if cursors.isEmpty { next = first == .artists ? .artists : .albums }
    if !restored {
      if !favorites, let snapshot {
        let saved = try? await snapshot.storage.savedMusicWeb(snapshot, library: library)
        guard valid() else { return }
        seed(saved ?? [])
      }
      seed(initial)
      restored = true
    }
    do {
      while valid() {
        let category = next
        let other: MusicCategory = category == .artists ? .albums : .artists
        var cursor = cursors[category] ?? Cursor()
        if cursor.ended {
          if cursors[other]?.ended == true { break }
          next = other
          continue
        }
        let result = try await page(
          CatalogQuery(
            library: library, category: category, offset: cursor.offset,
            includeGenres: true, options: CatalogBrowseOptions(favoritesOnly: favorites)))
        guard valid() else { return }
        guard (0...40).contains(result.rawCount), result.items.count <= result.rawCount,
          result.items.allSatisfy({ $0.kind == category.itemType && !$0.id.isEmpty })
        else { throw ClientError.invalidResponse }
        let ids = result.items.map(\.id)
        cursor.ended = result.rawCount < 40
        if !cursor.ended {
          guard ids.isEmpty || cursor.lastFullIDs != ids else { throw ClientError.invalidResponse }
          cursor.lastFullIDs = ids
          cursor.emptyPages =
            ids.allSatisfy { graph.items[$0] != nil && !unconfirmed.contains($0) }
            ? cursor.emptyPages + 1 : 0
          guard cursor.emptyPages <= 3 else { throw ClientError.invalidResponse }
        }
        cursor.offset += result.rawCount
        for item in result.items {
          if unconfirmed.remove(item.id) != nil, graph.items[item.id] != item {
            replacements[item.id] = item
          }
          graph.append(item)
        }
        if !replacements.isEmpty && graph.items.count <= MusicWebSeed.limit {
          let richer = try await rebuild(removing: [])
          guard valid() else { return }
          accept(richer)
          replacements.removeAll()
        }
        cursors[category] = cursor
        next = other
        if !ids.isEmpty { revision += 1 }
        await Task.yield()
      }
      guard valid() else { return }
      if !unconfirmed.isEmpty || !replacements.isEmpty {
        let rebuilt = try await rebuild(removing: unconfirmed)
        guard valid() else { return }
        accept(rebuilt)
        unconfirmed = []
        replacements = [:]
        revision += 1
      }
      phase = .ready
      refreshed = .now
      if !favorites, let snapshot {
        let seed = graph.order.prefix(MusicWebSeed.limit).compactMap { graph.items[$0] }
        try? await snapshot.storage.saveMusicWeb(seed, access: snapshot, library: library)
      }
    } catch {
      guard valid() else { return }
      if !reject(error) { phase = .failed("Couldn’t finish loading this library view.") }
    }
  }
  private func accept(_ updated: MusicWebGraph) {
    graph = updated
    if let genre, graph.genres[genre].map({ $0.albums.isEmpty && $0.artists.isEmpty }) != false {
      showGenre(nil)
    }
    if let selected, graph.items[selected] == nil { self.selected = nil }
  }

  private func rebuild(removing removed: Set<String>) async throws -> MusicWebGraph {
    let previous = graph
    let changes = replacements
    let work = Task.detached(priority: .utility) {
      var result = MusicWebGraph()
      for id in previous.order where !removed.contains(id) {
        try Task.checkCancellation()
        if let record = changes[id] ?? previous.items[id] { result.append(record) }
      }
      return result
    }
    return try await withTaskCancellationHandler {
      try await work.value
    } onCancel: {
      work.cancel()
    }
  }

}

struct MusicWebSeed: Codable {
  static let limit = 480
  static let byteLimit = 2 * 1024 * 1024
  let version: Int
  let library: String
  let items: [MusicItem]
  func accepted(for id: String) -> [MusicItem]? {
    guard version == 1, library == id, items.count <= Self.limit,
      items.allSatisfy({ !$0.id.isEmpty && ["MusicArtist", "MusicAlbum"].contains($0.kind) })
    else { return nil }
    return items
  }
}
