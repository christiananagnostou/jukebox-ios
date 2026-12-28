import Foundation

protocol SimilarArtistServing: Sendable {
  func similarArtists(
    library: String, artist: MusicItem, isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [MusicItem]
}

enum SimilarArtists {
  static let limit = 8

  static func candidates(_ items: [MusicItem], excluding artist: String) -> [MusicItem] {
    var seen: Set<String> = [artist]
    return items.filter {
      $0.kind == "MusicArtist" && JellyfinID.valid($0.id)
        && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        && seen.insert($0.id).inserted
    }
  }

  static func fromAlbums(_ albums: [MusicItem], sharing genres: [String], excluding artist: String)
    -> [MusicItem]
  {
    let wanted = Set(genres.map { $0.lowercased() })
    var overlap: [String: Set<String>] = [:]
    var artists: [MusicItem] = []
    for album in albums where album.kind == "MusicAlbum" {
      let shared = wanted.intersection((album.details?.genres ?? []).map { $0.lowercased() })
      guard !shared.isEmpty else { continue }
      for credit in album.artistCredits ?? [] where album.albumArtistIDs?.contains(credit.id) == true {
        if overlap[credit.id] == nil { artists.append(credit.item) }
        overlap[credit.id, default: []].formUnion(shared)
      }
    }
    let ranked = candidates(artists, excluding: artist).sorted {
      overlap[$0.id, default: []].count > overlap[$1.id, default: []].count
    }
    return Array(ranked.prefix(limit))
  }
}

extension FixtureCatalog: SimilarArtistServing {
  func similarArtists(
    library: String, artist: MusicItem, isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [MusicItem] {
    guard await isCurrent() else { throw CancellationError() }
    let artists = try await catalog(CatalogQuery(library: library, category: .artists))
    guard await isCurrent(), !Task.isCancelled else { throw CancellationError() }
    let profile = artists.first { $0.id == artist.id }
    let genres = Set(artist.details?.genres ?? profile?.details?.genres ?? [])
    let matches = artists.filter { !genres.isDisjoint(with: $0.details?.genres ?? []) }
    return Array(SimilarArtists.candidates(matches, excluding: artist.id).prefix(SimilarArtists.limit))
  }
}
