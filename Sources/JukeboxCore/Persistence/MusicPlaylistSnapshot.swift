import Foundation

struct MusicPlaylistSnapshot: Codable, Sendable {
  static let byteLimit = 12 * 1024 * 1024
  static let indexLimit = 2_048
  private let version: Int
  private let library: String
  private let playlists: [MusicPlaylist]
  private let songs: [MusicItem]
  private let orders: [String: [Int]]

  init?(library: String, playlists: [MusicPlaylist], details: [PlaylistContents]) {
    let ids = Set(playlists.map(\.id))
    guard playlists.count <= Self.indexLimit, ids.count == playlists.count else { return nil }
    version = 2
    self.library = library
    self.playlists = playlists
    var offsets: [String: Int] = [:]
    var songs: [MusicItem] = []
    var orders: [String: [Int]] = [:]
    var remaining = PlaylistDetailCache.occurrenceLimit
    for detail in details where detail.source.library == library && ids.contains(detail.source.id) {
      guard orders.count < PlaylistDetailCache.listLimit, detail.tracks.count <= remaining,
        detail.tracks.allSatisfy({ $0.kind == "Audio" && JellyfinID.valid($0.id) })
      else { continue }
      orders[detail.source.id] = detail.tracks.map { track in
        if let offset = offsets[track.id] { return offset }
        let offset = songs.count
        var song = track
        song.details = nil
        songs.append(song)
        offsets[song.id] = offset
        return offset
      }
      remaining -= detail.tracks.count
    }
    self.songs = songs
    self.orders = orders
  }

  private struct Index: Decodable {
    let version: Int
    let library: String
    let playlists: [MusicPlaylist]
  }

  static func summaries(in data: Data, library: String) throws -> [MusicPlaylist]? {
    let index = try PropertyListDecoder().decode(Index.self, from: data)
    guard index.version == 2, index.library == library, valid(index.playlists) else { return nil }
    return summaries(index.playlists, details: PlaylistDetailCache())
  }

  private static func valid(_ playlists: [MusicPlaylist]) -> Bool {
    playlists.count <= indexLimit && playlists.allSatisfy { JellyfinID.valid($0.id) }
      && Set(playlists.map(\.id)).count == playlists.count
  }

  @concurrent static func decode(_ data: Data, library: String, scope: UUID) async throws -> Restored? {
    try Task.checkCancellation()
    let snapshot = try PropertyListDecoder().decode(Self.self, from: data)
    try Task.checkCancellation()
    return snapshot.restore(library: library, scope: scope)
  }

  struct Restored: Sendable {
    let playlists: [MusicPlaylist]
    let details: PlaylistDetailCache
  }

  func restore(library: String, scope: UUID) -> Restored? {
    guard version == 2, self.library == library, Self.valid(playlists),
      orders.count <= PlaylistDetailCache.listLimit,
      songs.count <= PlaylistDetailCache.occurrenceLimit,
      songs.allSatisfy({
        $0.kind == "Audio" && JellyfinID.valid($0.id) && $0.details == nil
      })
    else { return nil }
    let ids = Set(playlists.map(\.id))
    guard Set(orders.keys).isSubset(of: ids) else { return nil }
    var cache = PlaylistDetailCache()
    var remaining = PlaylistDetailCache.occurrenceLimit
    for (id, indices) in orders {
      guard indices.count <= remaining, indices.allSatisfy(songs.indices.contains) else {
        return nil
      }
      remaining -= indices.count
      let contents = PlaylistContents(
        indices.map { songs[$0] }, source: .init(id: id, library: library, scope: scope))
      cache.insert(contents, at: nil)
    }
    return Restored(playlists: Self.summaries(playlists, details: cache), details: cache)
  }

  private static func summaries(_ playlists: [MusicPlaylist], details: PlaylistDetailCache)
    -> [MusicPlaylist]
  {
    playlists.map { playlist in
      var summary = playlist
      if let covers = playlist.memberCovers {
        summary.memberCovers = PlaylistMemberCover.representatives(
          covers.lazy.map {
            PlaylistMemberCover(albumID: $0.albumID, imageID: $0.imageID, tag: $0.tag)
          })
      } else if let detail = details.contents(for: playlist.id) {
        let covers = PlaylistMemberCover.fromTracks(detail.tracks)
        if !covers.isEmpty { summary.memberCovers = covers }
      }
      return summary
    }
  }
}
