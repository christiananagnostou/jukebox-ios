import Foundation

struct DiscoverySong: Sendable {
  let item: MusicItem
  var plays: Int = 0
  var lastPlayed: Date?
}

protocol DiscoveryServing: MusicCatalogServing {
  func discoverySongs(
    library: String, day: Int, isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoverySong]
}

struct MusicDiscovery: Sendable {
  let daily: [MusicItem]
  let onRepeat: [MusicItem]
  let rediscover: [MusicItem]
  let repeatAlbums: [MusicItem]
  var periods: [ListeningPeriod: ListeningSummary]
  let tracks: [String: MusicItem]
  let albums: [String: MusicItem]

  static func load(
    from service: any DiscoveryServing, library: String, history: ListeningHistory?,
    recentAlbums: Set<String>, now: Date = .now, calendar: Calendar = .current,
    isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> Self {
    func check() async throws {
      guard !Task.isCancelled, await isCurrent() else { throw CancellationError() }
    }
    let day = calendar.ordinality(of: .day, in: .era, for: now) ?? 1
    try await check()
    var pool = try await service.discoverySongs(library: library, day: day, isCurrent: isCurrent)
    try await check()
    let periods = try await history?.summaries(now: now, calendar: calendar) ?? [:]
    let topSongs = ListeningPeriod.allCases.flatMap { periods[$0]?.topSongs.map(\.id) ?? [] }
    let topAlbums = ListeningPeriod.allCases.flatMap { periods[$0]?.topAlbums.map(\.id) ?? [] }
    let known = Set(pool.map(\.item.id))
    let missing = Set(topSongs).subtracting(known)
    if !missing.isEmpty {
      try await check()
      let tracks = try await service.catalog(CatalogQuery(
        library: library, category: .songs, ids: missing.sorted()))
      pool += tracks.filter { missing.contains($0.id) }.map { DiscoverySong(item: $0) }
      try await check()
    }
    let ranked = rankedSongs(pool, local: periods[.month]?.topSongs ?? [])
    let cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? now
    var latest = history?.lastPlayedByAlbum ?? [:]
    for song in ranked {
      if let id = song.item.albumID, let date = song.lastPlayed {
        latest[id] = max(latest[id] ?? date, date)
      }
    }
    let old = albumIDs(
      ranked.filter {
        guard let id = $0.item.albumID, let date = latest[id], $0.lastPlayed != nil else { return false }
        return date <= cutoff && !recentAlbums.contains(id)
      }.sorted { ($0.lastPlayed ?? now) < ($1.lastPlayed ?? now) })
    let repeats = ranked.filter { $0.plays >= 2 }
    let repeatIDs = albumIDs(repeats).filter { !old.contains($0) }
    let wanted = Set(topAlbums + old + repeatIDs)
    var albums: [String: MusicItem] = [:]
    if !wanted.isEmpty {
      try await check()
      let result = try await service.catalog(CatalogQuery(library: library, ids: wanted.sorted()))
      try await check()
      for item in result where item.kind == "MusicAlbum" && wanted.contains(item.id) {
        albums[item.id] = item
      }
    }
    let daily = mix(ranked, day: day)
    let onRepeat = repeats.prefix(6).map(\.item)
    let songIDs = Set(topSongs + daily.map(\.id) + onRepeat.map(\.id))
    let tracks = ranked.map(\.item).filter { songIDs.contains($0.id) }
    return Self(
      daily: daily, onRepeat: onRepeat,
      rediscover: old.compactMap { albums[$0] }, repeatAlbums: repeatIDs.compactMap { albums[$0] },
      periods: periods, tracks: Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) }),
      albums: albums)
  }

  private static func albumIDs(_ songs: [DiscoverySong]) -> [String] {
    var seen = Set<String>()
    return Array(songs.compactMap(\.item.albumID).filter { seen.insert($0).inserted }.prefix(8))
  }

  static func rankedSongs(_ samples: [DiscoverySong], local: [ListeningRank]) -> [DiscoverySong] {
    let local = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
    var songs: [String: DiscoverySong] = [:]
    for song in samples where song.item.kind == "Audio" && !song.item.id.isEmpty {
      let id = song.item.id
      let counts = max(song.plays, songs[id]?.plays ?? 0, local[id]?.plays ?? 0)
      let date = [song.lastPlayed, songs[id]?.lastPlayed, local[id]?.lastPlayed].compactMap { $0 }.max()
      songs[id] = DiscoverySong(item: song.item, plays: counts, lastPlayed: date)
    }
    return songs.values.sorted {
      if $0.plays != $1.plays { return $0.plays > $1.plays }
      if $0.lastPlayed != $1.lastPlayed { return ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
      return $0.item.id < $1.item.id
    }
  }

  static func mix(_ ranked: [DiscoverySong], day: Int) -> [MusicItem] {
    func rotate(_ songs: [DiscoverySong]) -> [MusicItem] {
      guard !songs.isEmpty else { return [] }
      let start = day % songs.count
      return (songs.dropFirst(start) + songs.prefix(start)).map(\.item)
    }
    var familiar = rotate(ranked.filter { $0.plays > 0 || $0.item.favorite == true })
    var new = rotate(ranked.filter { $0.plays == 0 && $0.item.favorite != true })
    var result: [MusicItem] = []
    var artists = Set<String>()
    var albums = Set<String>()
    while result.count < 20 && !(familiar.isEmpty && new.isEmpty) {
      func score(_ item: MusicItem) -> Int {
        if !artists.contains(item.artist) { return 3 }
        if item.artist == result.last?.artist { return 0 }
        return albums.contains(item.albumID ?? item.album) ? 1 : 2
      }
      func best(_ choices: [MusicItem]) -> (index: Int, score: Int) {
        var best = (0, -1)
        for (index, song) in choices.enumerated() {
          let value = score(song)
          if value > best.1 { best = (index, value) }
          if value == 3 { break }
        }
        return best
      }
      let known = best(familiar)
      let fresh = best(new)
      let anchor = known.score == fresh.score ? result.count.isMultiple(of: 3) : known.score > fresh.score
      let item = anchor ? familiar.remove(at: known.index) : new.remove(at: fresh.index)
      result.append(item)
      artists.insert(item.artist)
      albums.insert(item.albumID ?? item.album)
    }
    return result
  }
}
