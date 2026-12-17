import Foundation
import Observation

@MainActor @Observable final class MusicTimelineCatalog {
  enum Phase: Equatable {
    case idle, loading, ready
    case failed(String)
  }
  let id = UUID()
  @ObservationIgnored private(set) var items: [String: MusicItem] = [:]
  @ObservationIgnored private var arrivalOrder: [String] = []
  var timelineCollage: MusicTimelineCollage?
  @ObservationIgnored var timelinePosition = MusicTimelinePosition()
  private(set) var timeline: MusicReleaseTimeline?
  @ObservationIgnored private var timelineRevision = -1
  @ObservationIgnored private var projectedYears = CatalogYearRange.all
  func prepareTimeline(years: CatalogYearRange = .all) async {
    guard timelineRevision != revision || projectedYears != years else { return }
    let source = items.values
    let version = revision
    let work = Task.detached(priority: .userInitiated) { try MusicReleaseTimeline(source, years: years) }
    let result = await withTaskCancellationHandler {
      try? await work.value
    } onCancel: {
      work.cancel()
    }
    guard !Task.isCancelled, version >= timelineRevision, let result else { return }
    projectedYears = years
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
  private var revision = 0
  private(set) var phase = Phase.idle
  enum ProjectionBatch: Equatable {
    case growing(Int)
    case settled(Int)
  }
  var projectionBatch: ProjectionBatch {
    let version = revision
    guard phase == .loading else { return .settled(version) }
    let pages = max(1, (items.count + 39) / 40)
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
  @ObservationIgnored private var refreshed: ContinuousClock.Instant?

  private func store(_ record: MusicItem) {
    var item = record
    if item.kind == "MusicAlbum" {
      var seen = Set<String>()
      item.albumArtistIDs = (record.albumArtistIDs ?? []).filter {
        !$0.isEmpty && seen.insert($0).inserted
      }
    }
    if items.updateValue(item, forKey: item.id) == nil { arrivalOrder.append(item.id) }
  }

  func seed(_ records: [MusicItem]) {
    let count = items.count
    for record in records where items[record.id] == nil && MusicTimelineSeed.accepts(record) {
      store(record)
      unconfirmed.insert(record.id)
    }
    if count != items.count { revision += 1 }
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
      unconfirmed = Set(items.keys)
    }
    let token = UUID()
    request = token
    let valid = { self.request == token && current() && !Task.isCancelled }
    phase = .loading
    defer { if request == token && phase == .loading { phase = .idle } }
    if cursors.isEmpty { next = first == .artists ? .artists : .albums }
    if !restored {
      if !favorites, let snapshot {
        let saved = try? await snapshot.storage.savedTimelineSeed(snapshot, library: library)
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
            ids.allSatisfy { items[$0] != nil && !unconfirmed.contains($0) }
            ? cursor.emptyPages + 1 : 0
          guard cursor.emptyPages <= 3 else { throw ClientError.invalidResponse }
        }
        cursor.offset += result.rawCount
        for item in result.items {
          if unconfirmed.remove(item.id) != nil || items[item.id] == nil { store(item) }
        }
        cursors[category] = cursor
        next = other
        if !ids.isEmpty { revision += 1 }
        await Task.yield()
      }
      guard valid() else { return }
      if !unconfirmed.isEmpty {
        for id in unconfirmed { items.removeValue(forKey: id) }
        arrivalOrder.removeAll(where: unconfirmed.contains)
        unconfirmed.removeAll()
        revision += 1
      }
      phase = .ready
      refreshed = .now
      if !favorites, let snapshot {
        let seed = arrivalOrder.prefix(MusicTimelineSeed.limit).compactMap { items[$0] }
        try? await snapshot.storage.saveTimelineSeed(seed, access: snapshot, library: library)
      }
    } catch {
      guard valid() else { return }
      if !reject(error) { phase = .failed("Couldn’t finish loading this library view.") }
    }
  }

}

struct MusicTimelineSeed: Codable {
  static let limit = 480
  static let byteLimit = 2 * 1024 * 1024
  let version: Int
  let library: String
  let items: [MusicItem]

  static func accepts(_ item: MusicItem) -> Bool {
    !item.id.isEmpty && (item.kind == "MusicArtist" || item.kind == "MusicAlbum")
  }

  var hasValidItems: Bool { items.count <= Self.limit && items.allSatisfy(Self.accepts) }

  func accepted(for id: String) -> [MusicItem]? {
    version == 1 && library == id && hasValidItems ? items : nil
  }
}
