import Foundation

struct FavoriteOrder: Codable, Sendable {
  struct Entry: Codable, Equatable, Sendable {
    let library: String
    let id: String
  }

  private(set) var entries: [Entry] = []

  mutating func record(_ entry: Entry, saved: Bool) {
    entries.removeAll { $0 == entry }
    if saved { entries.insert(entry, at: 0) }
    entries = Array(entries.prefix(64))
  }
}

@MainActor final class FavoriteShelf {
  nonisolated static let limit = 12
  private let access: CatalogSnapshotAccess?
  private var local = FavoriteOrder()
  private var write: Task<Void, Never>?

  init(_ access: CatalogSnapshotAccess?) { self.access = access }

  func record(library: String, id: String, saved: Bool) {
    let entry = FavoriteOrder.Entry(library: library, id: id)
    local.record(entry, saved: saved)
    guard let access else { return }
    write = Task { [write] in
      await write?.value
      try? await access.storage.recordFavorite(entry, saved: saved, access: access)
    }
  }

  func ordered<Item: Identifiable>(
    _ page: [Item], libraries: Set<String>, hasMore: Bool,
    lookup: (String, [String]) async throws -> [Item]
  ) async throws -> [Item] where Item.ID == String {
    var order = local
    if let access {
      await write?.value
      if let restored = try? await access.storage.favoriteOrder(access) { order = restored }
    }
    try Task.checkCancellation()
    let recent = order.entries.filter { libraries.contains($0.library) }.prefix(Self.limit)
    guard !recent.isEmpty else { return page }
    var byID = Dictionary(page.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    if hasMore {
      let missing = recent.filter { byID[$0.id] == nil }
      for (library, group) in Dictionary(grouping: missing, by: \.library) {
        try Task.checkCancellation()
        let ids = group.map(\.id)
        for item in try await lookup(library, ids) where ids.contains(item.id) {
          byID[item.id] = item
        }
      }
    }
    let leading = recent.compactMap { byID.removeValue(forKey: $0.id) }
    return leading + page.filter { byID[$0.id] != nil }
  }
}
