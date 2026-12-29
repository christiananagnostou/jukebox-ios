import Foundation

struct DiscoveryEntry: Sendable {
  let item: MusicItem
  var plays: Int = 0
  var lastPlayed: Date?
}
typealias DiscoverySong = DiscoveryEntry
typealias DiscoveryAlbum = DiscoveryEntry

protocol DiscoveryServing: MusicCatalogServing {
  func discoverySongs(
    library: String, day: Int, isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoverySong]
  func discoveryAlbums(
    library: String, ids: [String], isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoveryAlbum]
  func spotlightAlbums(
    library: String, artistIDs: [String], isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoveryAlbum]
}

extension DiscoveryServing {
  func discoveryAlbums(
    library: String, ids: [String], isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoveryAlbum] {
    try await catalog(CatalogQuery(library: library, ids: ids)).map { DiscoveryAlbum(item: $0) }
  }

  func spotlightAlbums(
    library: String, artistIDs: [String], isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> [DiscoveryAlbum] {
    []
  }
}

struct MusicDiscovery: Sendable {
  let daily: [MusicItem]
  let onRepeat: [MusicItem]
  let rediscover: [MusicItem]
  let repeatAlbums: [MusicItem]
  let periods: [ListeningPeriod: ListeningSummary]
  let recommendations: AlbumRecommendations

  static func load(
    from service: any DiscoveryServing, library: String, history: ListeningHistory?,
    recentAlbums: Set<String>, home: [MusicItem] = [], shared: RankingExchange? = nil,
    now: Date = .now, calendar: Calendar = .current, queries: MusicQueries? = nil,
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
    let ranks = try listeningRanks(history: history, shared: shared, now: now, calendar: calendar)
    let preferred = ListeningRank.leaders(ranks, limit: 16)
    let known = Set(pool.map { playlistTrackKey($0.item.id) })
    let missing = Set((topSongs + preferred.map(\.id)).map(playlistTrackKey).filter(JellyfinID.valid))
      .subtracting(known)
    if !missing.isEmpty {
      try await check()
      let request = CatalogQuery(library: library, category: .songs, ids: missing.sorted())
      let tracks = try await service.catalog(request, sharing: queries)
      pool += tracks.filter { missing.contains(playlistTrackKey($0.id)) }.map { DiscoverySong(item: $0) }
      try await check()
    }
    let ranked = rankedSongs(pool, local: ranks)
    let cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? now
    var latest = history?.lastPlayedByAlbum ?? [:]
    for song in ranked {
      if let id = song.item.albumID, let date = song.lastPlayed {
        latest[id] = max(latest[id] ?? date, date)
      }
    }
    let olderSongs = ranked.filter {
      guard let id = $0.item.albumID, let date = latest[id], $0.lastPlayed != nil else { return false }
      return date <= cutoff && !recentAlbums.contains(id)
    }.sorted { ($0.lastPlayed ?? now) < ($1.lastPlayed ?? now) }
    let underplayed = ranked.filter { song in
      guard song.plays <= 1, let id = song.item.albumID, !recentAlbums.contains(id) else { return false }
      return (latest[id] ?? .distantPast) <= cutoff
    }.sorted { $0.plays < $1.plays }
    var candidates = topAlbums
    candidates += albumIDs(ranked, limit: 5)
    candidates += albumIDs(olderSongs, limit: 5)
    candidates += albumIDs(underplayed, limit: CatalogQuery.batchSize / 2)
    candidates += home.lazy.filter { $0.favorite == true }.compactMap {
      $0.kind == "MusicAlbum" ? $0.id : $0.albumID
    }.prefix(3)
    candidates += home.lazy.filter { $0.kind == "MusicAlbum" }.prefix(6).map(\.id)
    candidates += ranked.compactMap(\.item.albumID)
    candidates += recentAlbums.sorted()
    var allowed = Set<String>()
    var ids: [String] = []
    for id in candidates where JellyfinID.valid(id) && allowed.insert(id).inserted {
      ids.append(id)
      if ids.count == CatalogQuery.batchSize { break }
    }
    var entries: [DiscoveryAlbum] = []
    if !ids.isEmpty {
      try await check()
      let result = try await service.discoveryAlbums(library: library, ids: ids, isCurrent: isCurrent)
      try await check()
      entries = result.filter { $0.item.kind == "MusicAlbum" && allowed.contains($0.item.id) }
    }
    let artists = AlbumRecommendations.spotlightCandidates(in: entries, songs: ranked, day: day)
    if !artists.isEmpty {
      do {
        try await check()
        let more = try await service.spotlightAlbums(library: library, artistIDs: artists, isCurrent: isCurrent)
        var known = Set(entries.map(\.item.id))
        entries += more.filter { known.insert($0.item.id).inserted }
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        if let error = error as? ClientError, [.unauthorized, .forbidden].contains(error) { throw error }
      }
      try await check()
    }
    for album in entries {
      if let date = album.lastPlayed { latest[album.item.id] = max(date, latest[album.item.id] ?? date) }
    }
    let old = albumIDs(olderSongs.filter { song in
      guard let id = song.item.albumID, let date = latest[id] else { return false }
      return date <= cutoff
    })
    let repeats = ranked.filter { $0.plays >= 2 }
    let repeatIDs = albumIDs(repeats).filter { !old.contains($0) }
    let recommendations = AlbumRecommendations(
      entries: entries, songs: ranked, recent: recentAlbums, lastPlayed: latest,
      now: now, calendar: calendar)
    return Self(
      daily: mix(ranked, day: day), onRepeat: repeats.prefix(6).map(\.item),
      rediscover: old.compactMap { recommendations.album(byID: $0) },
      repeatAlbums: repeatIDs.compactMap { recommendations.album(byID: $0) },
      periods: periods, recommendations: recommendations)
  }

  static func listeningRanks(history: ListeningHistory?, shared: RankingExchange?, now: Date,
    calendar: Calendar) throws -> [String: ListeningRank] {
    var ranks: [String: ListeningRank] = [:]
    let first = ListeningPeriod.year.start(at: now, calendar: calendar)
    func add(_ id: String, plays: Int, date: Date) {
      guard date >= first, date <= now, plays > 0 else { return }
      var value = ranks[id] ?? ListeningRank(id: id, plays: 0, lastPlayed: date)
      value.plays += plays
      value.lastPlayed = max(date, value.lastPlayed)
      ranks[id] = value
    }
    for play in history?.plays ?? [] {
      add(playlistTrackKey(play.song), plays: 1, date: play.date)
    }
    guard let shared, shared.enabled else { return ranks }
    var wireCalendar = ListeningDay.calendar
    wireCalendar.timeZone = calendar.timeZone
    var dates: [String: Date] = [:]
    for device in shared.devices {
      try Task.checkCancellation()
      for row in device.items where row.plays > 0 {
        guard let date = dates[row.date] ?? ListeningDay.parse(row.date, in: wireCalendar) else { continue }
        dates[row.date] = date
        add(row.itemId, plays: row.plays, date: date)
      }
    }
    return ranks
  }

  private static func albumIDs(_ songs: [DiscoverySong], limit: Int = 8) -> [String] {
    var seen = Set<String>()
    var ids: [String] = []
    for song in songs {
      guard let id = song.item.albumID, seen.insert(id).inserted else { continue }
      ids.append(id)
      if ids.count == limit { break }
    }
    return ids
  }

  static func rankedSongs(_ samples: [DiscoverySong], local: [String: ListeningRank]) -> [DiscoverySong] {
    var songs: [String: DiscoverySong] = [:]
    for song in samples where song.item.kind == "Audio" && !song.item.id.isEmpty {
      let id = playlistTrackKey(song.item.id)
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
    struct Track {
      let item: MusicItem
      let artist: String
      let album: String

      init(_ song: DiscoverySong) {
        let item = song.item
        self.item = item
        artist = item.albumArtistIDs?.first ?? item.artistCredits?.first?.id ?? item.artist.lowercased()
        album = item.albumID ?? (item.album.isEmpty ? item.id : item.album.lowercased())
      }
    }
    func rotate(_ songs: [DiscoverySong]) -> [Track] {
      AlbumRecommendations.rotated(songs, by: day).map(Track.init)
    }
    var familiar = rotate(ranked.filter { $0.plays > 0 || $0.item.favorite == true })
    var new = rotate(ranked.filter { $0.plays == 0 && $0.item.favorite != true })
    var result: [MusicItem] = []
    var artists = Set<String>()
    var albums = Set<String>()
    var recent: [Track] = []
    while result.count < 20 && !(familiar.isEmpty && new.isEmpty) {
      func score(_ track: Track) -> Int {
        if track.album == recent.last?.album { return 0 }
        if track.artist == recent.last?.artist {
          return recent.contains(where: { $0.album == track.album }) ? 1 : 2
        }
        if !artists.contains(track.artist) { return 6 }
        if recent.contains(where: { $0.artist == track.artist }) { return 3 }
        return albums.contains(track.album) ? 4 : 5
      }
      func best(_ choices: [Track]) -> (index: Int, score: Int) {
        var best = (0, -1)
        for (index, song) in choices.enumerated() {
          let value = score(song)
          if value > best.1 { best = (index, value) }
          if value == 6 { break }
        }
        return best
      }
      let known = best(familiar)
      let fresh = best(new)
      let anchor = known.score == fresh.score ? result.count.isMultiple(of: 3) : known.score > fresh.score
      let track = anchor ? familiar.remove(at: known.index) : new.remove(at: fresh.index)
      result.append(track.item)
      artists.insert(track.artist)
      albums.insert(track.album)
      recent.append(track)
      if recent.count > 2 { recent.removeFirst() }
    }
    return result
  }
}
