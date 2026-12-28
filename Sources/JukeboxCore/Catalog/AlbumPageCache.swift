import Foundation

@MainActor final class AlbumPageCache {
  private static let limit = 8
  private var entries: [AlbumQuery] = []

  func query(library: String, album: MusicItem, favorite: MusicFavorite) -> AlbumQuery {
    if let index = entries.firstIndex(where: { $0.library == library && $0.id == album.id }) {
      let entry = entries[index]
      if entry.matches(album) {
        entry.expirePage()
        if index != 0 { entries.insert(entries.remove(at: index), at: 0) }
        return entry
      }
      entries.remove(at: index).clear()
    }
    let entry = AlbumQuery(library: library, album: album, favorite: favorite)
    if entries.count == Self.limit { entries.removeLast().clear() }
    entries.insert(entry, at: 0)
    return entry
  }

  func invalidate(_ library: String?) {
    for entry in entries where entry.library == library { entry.invalidate() }
  }

  func clear() {
    for entry in entries { entry.clear() }
    entries.removeAll()
  }
}

@MainActor final class AlbumQuery {
  let library: String
  let id: String
  private let favorite: MusicFavorite
  private final class Response: Sendable {
    let page: MusicAlbumPage
    let revision: Int
    let started: ContinuousClock.Instant
    let verified = ContinuousClock.now
    init(page: MusicAlbumPage, revision: Int, started: ContinuousClock.Instant) {
      self.started = started
      self.page = page
      self.revision = revision
    }
  }
  private let pages = AlbumRead<Response>()
  private let portraits = AlbumRead<MusicItem>()
  private let tag: String?
  private let count: Int?
  private var saved: Response?
  private var invalidated = ContinuousClock.now
  var page: MusicAlbumPage? { saved?.page }
  private(set) var portrait: MusicItem?
  private(set) var portraitVerified = false

  init(library: String, album: MusicItem, favorite: MusicFavorite) {
    self.library = library
    id = album.id
    tag = album.imageTag
    count = album.trackCount
    self.favorite = favorite
  }

  func matches(_ album: MusicItem) -> Bool {
    if let newTag = album.imageTag, newTag != tag, newTag != page?.album.imageTag { return false }
    if let newCount = album.trackCount, newCount != count,
      newCount != (page?.album.trackCount ?? page?.tracks.count) { return false }
    return true
  }

  func expirePage(at time: ContinuousClock.Instant = .now) {
    if let saved, saved.verified.duration(to: time) >= .seconds(300) { discardPage() }
  }

  func fresh(at time: ContinuousClock.Instant = .now) -> Bool {
    guard let saved, saved.started >= invalidated else { return false }
    return saved.verified.duration(to: time) < .seconds(60)
  }

  func invalidate() {
    invalidated = .now
  }

  func clear() {
    pages.cancel()
    portraits.cancel()
    discardPage()
  }

  private func discardPage() {
    saved = nil
    portrait = nil
    portraitVerified = false
  }

  func read(
    _ album: MusicItem, service: any MusicCatalogServing, isCurrent: () -> Bool
  ) async throws -> MusicAlbumPage {
    let started = ContinuousClock.now
    let version = favorite.revision
    let response = try await pages.run { [library] in
      let result = try await service.albumDetail(library: library, album: album)
      try Task.checkCancellation()
      return Response(page: result.withAlbumArtwork(), revision: version, started: started)
    }
    guard isCurrent() else { throw CancellationError() }
    let result = response.page
    if saved === response { return result }
    favorite.accept(result.album.favorite, readAt: response.revision)
    if page?.album.artistCredits?.first?.id != result.album.artistCredits?.first?.id {
      portraits.cancel()
      portrait = nil
    }
    portraitVerified = false
    saved = result.tracks.count <= 2_048 ? response : nil
    return result
  }

  func artist(_ credit: MusicCredit, service: any MusicCatalogServing) async throws -> MusicItem {
    try await portraits.run { [library] in
      try await service.artistDetail(library: library, artist: credit.item)
    }
  }

  func acceptPortrait(_ artist: MusicItem) {
    guard page?.album.artistCredits?.first?.id == artist.id else { return }
    portrait = artist
    portraitVerified = true
  }
}

@MainActor private final class AlbumRead<Value: Sendable> {
  private var pending: SharedMediaRead<Value, Error>?
  private weak var latest: SharedMediaRead<Value, Error>?

  func cancel() {
    latest = nil
    pending?.cancel()
    pending = nil
  }

  func run(_ operation: @escaping @Sendable () async throws -> Value) async throws -> Value {
    let request: SharedMediaRead<Value, Error>
    if let pending, pending.join() {
      request = pending
    } else {
      request = SharedMediaRead(Task { try await operation() })
      pending = request
      latest = request
    }
    let result = await request.result()
    if pending === request { pending = nil }
    guard latest === request, !Task.isCancelled else { throw CancellationError() }
    return try result.get()
  }
}

extension MusicAlbumPage {
  func withAlbumArtwork() -> MusicAlbumPage {
    MusicAlbumPage(album: album, tracks: tracks.map { $0.inheritingArtwork(from: album) })
  }
}
