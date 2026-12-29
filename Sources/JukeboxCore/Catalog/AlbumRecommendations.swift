import Foundation

extension MusicItem {
  func isCurrentRecord(in entries: [QueueEntry], at index: Int, library: String) -> Bool {
    func matches(_ entry: QueueEntry) -> Bool {
      entry.libraryID == library && entry.track.albumID == id
    }
    guard kind == "MusicAlbum", entries.indices.contains(index), matches(entries[index]) else { return false }
    let count = max(1, trackCount ?? 2)
    guard entries.count >= count else { return false }
    if count == 1 { return true }
    let before = entries[..<index].suffix(count - 1).reversed().prefix(while: matches).count
    let needed = count - 1 - before
    if entries.dropFirst(index + 1).prefix(needed).prefix(while: matches).count == needed { return true }
    guard trackCount != nil else { return false }
    var tracks = Set<String>()
    for entry in entries where matches(entry) {
      tracks.insert(entry.track.id)
      if tracks.count == count { return true }
    }
    return false
  }
}

enum DiscoveryTopic: String, CaseIterable, Identifiable, Hashable, Sendable {
  case time, artist, focus, move
  var id: Self { self }
}

struct AlbumFeature: Sendable {
  let title: String
  let caption: String
  let albums: [MusicItem]
  var artist: MusicItem?

  static func pair(_ first: MusicItem, _ second: MusicItem, title: String) -> Self {
    let seconds = first.duration + second.duration
    let hasTime = first.duration > 0 && second.duration > 0 && seconds < 86400
    let caption = hasTime ? "2 albums · \(max(1, Int((seconds / 60).rounded()))) min" : "2 albums"
    return Self(title: title, caption: caption, albums: [first, second])
  }
}

struct AlbumFollowUp: Sendable {
  let sameArtist: [MusicItem]
  let related: [MusicItem]
}

struct AlbumRecommendations: Sendable {
  static let empty = Self(entries: [], songs: [], recent: [], lastPlayed: [:])
  let gems: [MusicItem]
  let rediscover: [MusicItem]
  let standalone: [MusicItem]
  let anchor: MusicItem?
  let moreLike: [RelatedAlbums]
  let shelfGems: [MusicItem]
  let shelfRediscover: [MusicItem]
  private let albums: [String: MusicItem]
  private let dates: [String: Date]
  private let candidates: [MusicItem]
  private let fullByArtist: [String: MusicItem]
  private var features: [DiscoveryTopic: [AlbumFeature]]
  private let period: Daypart

  init(
    entries: [DiscoveryAlbum], songs: [DiscoverySong], recent: Set<String>, lastPlayed: [String: Date],
    now: Date = .now, calendar: Calendar = .current
  ) {
    let period = Daypart(hour: calendar.component(.hour, from: now))
    let day = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
    let cutoff = calendar.date(byAdding: .day, value: -30, to: now) ?? now
    let byAlbum = Dictionary(grouping: songs, by: \.item.albumID)
    let albums = Dictionary(entries.map { ($0.item.id, $0.item) }, uniquingKeysWith: { first, _ in first })
    var plays: [String: Int] = [:]
    for entry in entries {
      let id = entry.item.id
      let mostPlayed = byAlbum[id]?.map(\.plays).max() ?? 0
      plays[id] = max(plays[id, default: 0], entry.plays, mostPlayed)
    }
    let complete = albums.values.sorted { $0.id < $1.id }.filter { album in
      Self.isRecord(album, sample: byAlbum[album.id] ?? [])
    }
    let records = Self.rotated(complete, by: day)
    let recordIDs = Set(records.map(\.id))
    self.standalone = Self.rotated(songs.map(\.item).filter { song in
      guard let id = song.albumID else { return true }
      return albums[id]?.trackCount != nil && !recordIDs.contains(id)
    }, by: day)
    let familiar = records.sorted { plays[$0.id, default: 0] > plays[$1.id, default: 0] }
    let seeds = familiar.filter { plays[$0.id, default: 0] > 0 || $0.favorite == true || recent.contains($0.id) }
    let anchor = seeds.first
    self.anchor = anchor
    let older = familiar.filter {
      !recent.contains($0.id) && (lastPlayed[$0.id] ?? .distantFuture) <= cutoff
    }
    self.rediscover = older
    let gems = records.filter {
      !recent.contains($0.id) && lastPlayed[$0.id] == nil && $0.favorite != true && plays[$0.id, default: 0] <= 1
    }.sorted { plays[$0.id, default: 0] < plays[$1.id, default: 0] }
    self.gems = gems
    let credits = records.flatMap { album in Self.artistIDs(album).map { ($0, album) } }
    self.fullByArtist = Dictionary(credits, uniquingKeysWith: { first, _ in first })
    self.period = period
    self.albums = albums
    self.candidates = records
    self.dates = albums.compactMapValues { lastPlayed[$0.id] }
    let byExposure = Dictionary(grouping: complete.filter(Self.hasCover)) { album -> Exposure in
      let count = plays[album.id, default: 0]
      if recent.contains(album.id) || (lastPlayed[album.id] ?? .distantPast) > cutoff {
        return count > 1 ? .onRepeat : .recent
      }
      if count > 1 { return .familiar }
      return count == 0 && lastPlayed[album.id] == nil ? .unheard : .occasional
    }
    let groups = Exposure.allCases.compactMap { byExposure[$0] }
    let taste = anchor.map(Self.tags) ?? []
    let artists = groups.flatMap { Self.rotated($0, by: day) }
    var features = Self.doubleFeatures(in: groups, taste: taste, period: period, day: day)
    features[.artist] = Self.spotlights(in: artists)
    self.features = features
    let featured = Set(features.values.flatMap { $0.first?.albums.map(\.id) ?? [] })
    let gemShelf = Self.prioritize(gems, avoiding: featured).prefix(6)
    let pastShelf = Self.prioritize(older, avoiding: featured).prefix(2)
    shelfGems = Array(gemShelf)
    shelfRediscover = Array(pastShelf)
    let shown = featured.union(gemShelf.map(\.id)).union(pastShelf.map(\.id))
    moreLike = Self.relatedAlbums(seeds: seeds, candidates: records, avoiding: shown)
  }

  struct RelatedAlbums: Identifiable, Sendable {
    let seed: MusicItem
    let albums: [MusicItem]
    var id: String { seed.id }
    var canRotate: Bool { albums.count > 3 }

    func page(_ turn: Int) -> [MusicItem] {
      guard canRotate else { return albums }
      let step = min(3, albums.count - 3)
      let start = (max(0, turn) % albums.count) * step
      return Array(AlbumRecommendations.rotated(albums, by: start).prefix(3))
    }
  }

  private static func prioritize(_ albums: [MusicItem], avoiding used: Set<String>) -> [MusicItem] {
    albums.filter { !used.contains($0.id) } + albums.filter { used.contains($0.id) }
  }

  private static func relatedAlbums(
    seeds: [MusicItem], candidates: [MusicItem], avoiding used: Set<String>
  ) -> [RelatedAlbums] {
    var choices: [RelatedAlbums] = []
    for seed in seeds.prefix(12) {
      let matches = next(after: seed, in: candidates).related
      guard !matches.isEmpty else { continue }
      let genres = tags(seed)
      let shared = matches.filter { !genres.isDisjoint(with: tags($0)) }
      let others = matches.filter { genres.isDisjoint(with: tags($0)) }
      var pool = prioritize(shared, avoiding: used) + prioritize(others, avoiding: used)
      var results: [MusicItem] = []
      while !pool.isEmpty {
        let recent = results.suffix(2)
        let index = pool.firstIndex { other in !recent.contains { sameArtist($0, other) } }
          ?? pool.firstIndex { other in !results.suffix(1).contains { sameArtist($0, other) } }
          ?? 0
        results.append(pool.remove(at: index))
      }
      choices.append(RelatedAlbums(seed: seed, albums: results))
      if choices.count == 6 { break }
    }
    return choices
  }

  static func spotlightCandidates(in entries: [DiscoveryAlbum], songs: [DiscoverySong], day: Int) -> [String] {
    let samples = Dictionary(grouping: songs, by: \.item.albumID)
    var releases: [String: Set<String>] = [:]
    for album in entries.map(\.item) where hasCover(album) && isRecord(album, sample: samples[album.id] ?? []) {
      for credit in credits(album) where !credit.name.isEmpty && JellyfinID.valid(credit.id) {
        releases[credit.id, default: []].insert(album.id)
      }
    }
    guard releases.values.count(where: { $0.count > 1 }) < 6 else { return [] }
    let singles = releases.compactMap { $0.value.count == 1 ? $0.key : nil }.sorted()
    return Array(rotated(singles, by: day).prefix(CatalogQuery.batchSize / 2))
  }

  func label(for topic: DiscoveryTopic) -> String {
    topic == .time ? period.label : topic.rawValue.capitalized
  }

  func excludingFailedCovers(_ failed: Set<String>) -> Self {
    guard !failed.isEmpty else { return self }
    var result = self
    guard failed.count < 3 else {
      result.features = [:]
      return result
    }
    result.features = features.mapValues { choices in
      choices.filter { pair in !pair.albums.contains { failed.contains($0.id) } }
    }
    return result
  }

  static func rotated<T>(_ values: [T], by seed: Int) -> [T] {
    guard !values.isEmpty else { return [] }
    let offset = seed % values.count
    return Array(values.dropFirst(offset) + values.prefix(offset))
  }

  static func nextChange(after date: Date, calendar: Calendar = .current) -> Date {
    let day = calendar.startOfDay(for: date)
    return Daypart.allCases.compactMap {
      calendar.date(bySettingHour: $0.rawValue, minute: 0, second: 0, of: day)
    }.first { $0 > date } ?? calendar.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
  }

  func feature(_ topic: DiscoveryTopic, turn: Int = 0, secondTurn: Int? = nil) -> AlbumFeature? {
    guard let choices = features[topic], !choices.isEmpty else { return nil }
    let first = choices[max(0, turn) % choices.count]
    guard topic != .artist, let secondTurn, secondTurn != turn,
      let left = first.albums.first,
      let right = choices[max(0, secondTurn) % choices.count].albums.last else { return first }
    return .pair(left, right, title: first.title)
  }

  func canShuffle(_ topic: DiscoveryTopic) -> Bool { (features[topic]?.count ?? 0) > 1 }
  func album(byID id: String) -> MusicItem? { albums[id] }
  func album(for song: MusicItem) -> MusicItem? { song.albumID.flatMap { albums[$0] } }
  func lastPlayed(for album: MusicItem) -> Date? { dates[album.id] }
  func fullAlbum(for song: MusicItem) -> MusicItem? {
    let source = album(for: song) ?? song
    return Self.artistIDs(source).lazy.compactMap { fullByArtist[$0] }.first { $0.id != song.albumID }
  }

  func next(after track: MusicItem) -> AlbumFollowUp {
    Self.next(after: album(for: track) ?? track, in: candidates)
  }

  func next(after albumID: String) -> AlbumFollowUp {
    guard let album = albums[albumID] else { return AlbumFollowUp(sameArtist: [], related: []) }
    return Self.next(after: album, in: candidates)
  }

  enum TrackOrder { case consecutive, ascending }

  static func canPlayAlbum(
    _ album: MusicItem, tracks: [MusicItem], order: TrackOrder = .consecutive
  ) -> Bool {
    guard album.kind == "MusicAlbum", JellyfinID.valid(album.id), tracks.count >= 3,
      (album.trackCount ?? tracks.count) == tracks.count,
      Set(tracks.map { playlistTrackKey($0.id) }).count == tracks.count,
      tracks.allSatisfy({ $0.kind == "Audio" && JellyfinID.valid($0.id) && ($0.albumID ?? album.id) == album.id })
    else { return false }
    var disc = 1
    var index = 0
    for track in tracks {
      let current = max(1, track.details?.disc ?? 1)
      if current != disc {
        guard current > disc, order == .ascending || (current == disc + 1 && index > 0) else { return false }
        disc = current
        index = 0
      }
      guard index < Int.max else { return false }
      let number = track.number == 0 ? index + 1 : track.number
      guard number > index, order == .ascending || number == index + 1 else { return false }
      index = number
    }
    return true
  }
}

private extension AlbumRecommendations {
  static func hasCover(_ album: MusicItem) -> Bool {
    guard let id = album.imageID, JellyfinID.valid(id),
      let tag = album.imageTag, tag.utf8.count <= 128 else { return false }
    return !tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  enum Exposure: CaseIterable {
    case unheard, occasional, familiar, recent, onRepeat
  }

  static func isRecord(_ album: MusicItem, sample: [DiscoverySong]) -> Bool {
    guard let count = album.trackCount else {
      return sample.count >= 3 || album.duration >= 15 * 60
    }
    guard count >= 3, sample.count <= count, !sample.contains(where: { $0.item.number > count }) else {
      return false
    }
    guard sample.count == count else { return true }
    let tracks = sample.map(\.item).sorted {
      ($0.details?.disc ?? 1, $0.number) < ($1.details?.disc ?? 1, $1.number)
    }
    return canPlayAlbum(album, tracks: tracks)
  }

  enum Daypart: Int, CaseIterable {
    case morning = 5, afternoon = 12, evening = 17, night = 22

    init(hour: Int) {
      self = Self.allCases.last { $0.rawValue <= hour } ?? .night
    }
    var label: String {
      switch self {
      case .morning: "Morning"
      case .afternoon: "Afternoon"
      case .evening: "Evening"
      case .night: "Night"
      }
    }
    var title: String {
      switch self {
      case .morning: "Good morning"
      case .afternoon: "Good afternoon"
      case .evening: "Good evening"
      case .night: "Good night"
      }
    }
    var genres: Set<String> {
      switch self {
      case .morning: ["acoustic", "folk", "piano", "instrumental"]
      case .afternoon: ["pop", "rock", "soul", "jazz"]
      case .evening: ["blues", "jazz", "chamber", "instrumental"]
      case .night: ["ambient", "classical", "piano", "new age"]
      }
    }
  }

  static func credits(_ item: MusicItem) -> [MusicCredit] {
    let ids = item.albumArtistIDs ?? []
    return (item.artistCredits ?? []).filter { ids.isEmpty || ids.contains($0.id) }
  }

  static func artistIDs(_ item: MusicItem) -> [String] {
    if let ids = item.albumArtistIDs, !ids.isEmpty { return ids }
    return item.artistCredits?.map(\.id) ?? []
  }

  static func sameArtist(_ left: MusicItem, _ right: MusicItem) -> Bool {
    let a = artistIDs(left)
    let b = artistIDs(right)
    if !a.isEmpty, !b.isEmpty { return !Set(a).isDisjoint(with: b) }
    return !left.artist.isEmpty && left.artist != "Unknown artist"
      && left.artist.caseInsensitiveCompare(right.artist) == .orderedSame
  }

  static func tags(_ album: MusicItem) -> Set<String> {
    Set((album.details?.genres ?? []).map { $0.lowercased() })
  }

  static func next(after item: MusicItem, in choices: [MusicItem]) -> AlbumFollowUp {
    let genres = tags(item)
    var same: [MusicItem] = []
    var matches: [(album: MusicItem, score: Int)] = []
    for other in choices where other.id != (item.albumID ?? item.id) {
      if sameArtist(item, other) {
        same.append(other)
        continue
      }
      var score = genres.intersection(tags(other)).count * 2
      if let year = item.details?.year, let otherYear = other.details?.year,
        year > 0, otherYear > 0, abs(year - otherYear) <= 2 { score += 1 }
      if score > 0 { matches.append((other, score)) }
    }
    return AlbumFollowUp(sameArtist: same, related: matches.sorted { $0.score > $1.score }.map(\.album))
  }

  static func spotlights(in records: [MusicItem]) -> [AlbumFeature] {
    var groups: [String: [MusicItem]] = [:]
    var artists: [MusicCredit] = []
    for album in records {
      for credit in credits(album) where !credit.name.isEmpty && JellyfinID.valid(credit.id) {
        if groups[credit.id] == nil { artists.append(credit) }
        if groups[credit.id]?.last?.id != album.id { groups[credit.id, default: []].append(album) }
      }
    }
    var used = Set<String>()
    return artists.compactMap { artist in
      let choices = groups[artist.id, default: []].filter { !used.contains($0.id) }
      guard choices.count >= 2 else { return nil }
      let pair = Array(choices.prefix(2))
      used.formUnion(pair.map(\.id))
      return AlbumFeature(title: artist.name, caption: "Artist spotlight", albums: pair, artist: artist.item)
    }
  }

  static func ranked(_ records: [MusicItem], genres: Set<String>, taste: Set<String>, seed: Int) -> [MusicItem] {
    let scores = Dictionary(grouping: records) { album in
      let styles = tags(album)
      let mood = genres.isDisjoint(with: styles) ? 0 : 2
      return mood + (taste.isDisjoint(with: styles) ? 0 : 1)
    }
    return scores.keys.sorted(by: >).flatMap { rotated(scores[$0] ?? [], by: seed) }
  }

  static func doubleFeatures(
    in groups: [[MusicItem]], taste: Set<String>, period: Daypart, day: Int
  ) -> [DiscoveryTopic: [AlbumFeature]] {
    let topics: [(DiscoveryTopic, String, Set<String>, Int)] = [
      (.time, period.title, period.genres, period.rawValue),
      (.focus, "Quiet hours", ["ambient", "classical", "instrumental", "chamber", "piano"], 4),
      (.move, "In motion", ["dance", "rock", "funk", "electronic", "pop", "hip hop"], 5),
    ]
    let exposure = Dictionary(uniqueKeysWithValues: groups.enumerated().flatMap { rank, group in
      group.map { ($0.id, rank) }
    })
    var rotation = PairRotation(exposure: exposure)
    var features: [DiscoveryTopic: [AlbumFeature]] = [:]
    let leadCount = max(1, exposure.count / (2 * topics.count))
    for (topic, title, genres, offset) in topics {
      let ordered = groups.flatMap { ranked($0, genres: genres, taste: taste, seed: 2 * day + offset) }
      let pairs = rotation.deal(ordered, title: title)
      features[topic] = pairs
      for pair in pairs.prefix(leadCount) {
        for album in pair.albums { rotation.shown[album.id, default: 0] += 1 }
      }
    }
    return features
  }

  struct PairRotation {
    let exposure: [String: Int]
    var shown: [String: Int] = [:]
    var pairs = Set<Set<String>>()

    mutating func deal(_ records: [MusicItem], title: String) -> [AlbumFeature] {
      var remaining = ArraySlice(records.sorted { shown[$0.id, default: 0] < shown[$1.id, default: 0] })
      var result: [AlbumFeature] = []
      while remaining.count >= 2 {
        let first = remaining.removeFirst()
        guard let index = partner(for: first, in: remaining) else { continue }
        let second = index == remaining.startIndex ? remaining.removeFirst() : remaining.remove(at: index)
        pairs.insert([first.id, second.id])
        result.append(.pair(first, second, title: title))
      }
      return result
    }

    func partner(for first: MusicItem, in choices: ArraySlice<MusicItem>) -> Int? {
      let group = choices.prefix(4).prefix { shown[$0.id] == shown[first.id] }
      let finalThree = group.count == 3 ? Set(group.map(\.id)) : nil
      var best: (index: Int, rank: (Int, Int, Int, Int))?
      for index in choices.indices {
        let other = choices[index]
        guard !pairs.contains([first.id, other.id]) else { continue }
        let repeatsLastPair = finalThree.map { pairs.contains($0.subtracting([other.id])) } == true
        let repeatsArtist = sameArtist(first, other)
        let rank = (shown[other.id, default: 0], repeatsLastPair ? 1 : 0,
          exposure[other.id, default: 0], repeatsArtist ? 1 : 0)
        if let best, best.rank <= rank { continue }
        if !repeatsLastPair && !repeatsArtist { return index }
        best = (index, rank)
      }
      return best?.index
    }
  }
}
