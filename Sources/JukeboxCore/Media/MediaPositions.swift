import Foundation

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
    ServerProgress(item).isNewer(than: self)
  }
}

struct ServerProgress {
  let id: String
  private let updated: Date?

  init(_ item: LibraryMedia) {
    id = item.id
    let hasProgress = item.resume > 0 || (item.kind != .audioBook && item.played)
    updated = item.kind != .book && hasProgress ? item.lastPlayed : nil
  }

  func isNewer(than place: MediaPlace) -> Bool {
    guard place.id == id, let updated, let savedAt = place.savedAt else { return false }
    return updated > savedAt
  }
}

struct DownloadedBookPlaces {
  private let lease: UUID
  private let places: [DownloadedBook.ID: MediaPlace]

  init(_ ids: Set<DownloadedBook.ID>, access: CatalogSnapshotAccess, cached: Self?) async {
    lease = access.lease
    do {
      places = try await access.storage.downloadedBookPlaces(ids, access: access)
    } catch {
      if !(error is CancellationError), let cached, cached.lease == lease {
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

struct MediaPositions {
  private var history: [MediaPlace] = []
  private var indices: [String: Int] = [:]

  init(_ latestFirst: [MediaPlace] = []) {
    history.reserveCapacity(latestFirst.count)
    indices.reserveCapacity(latestFirst.count)
    for place in latestFirst.reversed() { record(place) }
  }

  var latestFirst: ReversedCollection<[MediaPlace]> { history.reversed() }
  subscript(id: String) -> MediaPlace? { indices[id].map { history[$0] } }

  func readingIDs(including remote: [ServerProgress], excluding finished: [String]) -> [String] {
    var seen = Set(finished)
    var ids: [String] = []
    for place in latestFirst where place.position > 0 && seen.insert(place.id).inserted {
      ids.append(place.id)
    }
    for progress in remote where seen.insert(progress.id).inserted {
      if let local = self[progress.id], !progress.isNewer(than: local) { continue }
      ids.append(progress.id)
    }
    return ids
  }

  static func readingOrder(_ places: some Sequence<MediaPlace>, excluding finished: Set<String>) -> [String] {
    var reading: [String] = []
    var lastPage: [String] = []
    for place in places where place.position > 0 && !finished.contains(place.id) {
      if place.bookProgress?.fraction == 1 { lastPage.append(place.id) }
      else { reading.append(place.id) }
    }
    reading.append(contentsOf: lastPage)
    return reading
  }

  mutating func record(_ place: MediaPlace) {
    if let index = indices[place.id] {
      if index == history.count - 1 {
        history[index] = place
        return
      }
      history.remove(at: index)
      for i in index..<history.count { indices[history[i].id] = i }
    }
    indices[place.id] = history.count
    history.append(place)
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
