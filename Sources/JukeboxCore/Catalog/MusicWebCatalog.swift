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
  var selected: String?
  private(set) var revision = 0
  private(set) var phase = Phase.idle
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
      seed(initial)
      if !favorites, let snapshot {
        let saved = try? await snapshot.storage.savedMusicWeb(snapshot, library: library)
        guard valid() else { return }
        seed(saved ?? [])
      }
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
            options: CatalogBrowseOptions(favoritesOnly: favorites)))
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
        cursors[category] = cursor
        next = other
        if !ids.isEmpty { revision += 1 }
        await Task.yield()
      }
      guard valid() else { return }
      if !unconfirmed.isEmpty || !replacements.isEmpty {
        let previous = graph
        let removed = unconfirmed
        let changes = replacements
        let work = Task.detached(priority: .utility) {
          var rebuilt = MusicWebGraph()
          for id in previous.order where !removed.contains(id) {
            try Task.checkCancellation()
            if let item = changes[id] ?? previous.items[id] { rebuilt.append(item) }
          }
          return rebuilt
        }
        let rebuilt = try await withTaskCancellationHandler {
          try await work.value
        } onCancel: {
          work.cancel()
        }
        guard valid() else { return }
        graph = rebuilt
        if let selected, graph.items[selected] == nil { self.selected = nil }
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
      if !reject(error) { phase = .failed("Couldn’t finish loading the music web.") }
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
