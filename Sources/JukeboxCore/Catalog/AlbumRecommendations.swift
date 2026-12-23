import Foundation

enum DiscoveryTopic: String, CaseIterable, Identifiable, Hashable, Sendable {
  case time, artist, focus, move
  var id: Self { self }
}

struct AlbumFeature: Sendable {
  let title: String
  let caption: String
  let subtitle: String
  let reason: String
  let albums: [MusicItem]
  var artist: MusicItem?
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
  let similar: [MusicItem]
  private let albums: [String: MusicItem]
  private let dates: [String: Date]
  private let candidates: [MusicItem]
  private let fullByArtist: [String: MusicItem]
  private let features: [DiscoveryTopic: [AlbumFeature]]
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
    let ordered = Self.rotated(albums.values.sorted { $0.id < $1.id }, by: day)
    let records = ordered.filter { album in
      Self.isRecord(album, sample: byAlbum[album.id] ?? [])
    }
    let recordIDs = Set(records.map(\.id))
    self.standalone = Self.rotated(songs.map(\.item).filter { song in
      guard let id = song.albumID else { return true }
      return albums[id]?.trackCount != nil && !recordIDs.contains(id)
    }, by: day)
    let familiar = records.sorted { plays[$0.id, default: 0] > plays[$1.id, default: 0] }
    let anchor = familiar.first { plays[$0.id, default: 0] > 0 || $0.favorite == true || recent.contains($0.id) }
    self.anchor = anchor
    self.similar = anchor.map { Self.next(after: $0, in: records).related } ?? []
    let older = familiar.filter {
      guard !recent.contains($0.id), let date = lastPlayed[$0.id], date <= cutoff else { return false }
      return plays[$0.id, default: 0] > 0 || $0.favorite == true
    }
    self.rediscover = older
    let past = Set(older.map(\.id))
    self.gems = records.filter {
      !recent.contains($0.id) && !past.contains($0.id) && $0.favorite != true && plays[$0.id, default: 0] <= 1
    }.sorted { plays[$0.id, default: 0] < plays[$1.id, default: 0] }
    let credits = records.flatMap { album in Self.artistIDs(album).map { ($0, album) } }
    self.fullByArtist = Dictionary(credits, uniquingKeysWith: { first, _ in first })
    self.period = period
    self.albums = albums
    self.candidates = records
    self.dates = albums.compactMapValues { lastPlayed[$0.id] }
    var features: [DiscoveryTopic: [AlbumFeature]] = [.artist: Self.spotlights(in: familiar)]
    func add(_ topic: DiscoveryTopic, _ title: String, _ genres: Set<String>, offset: Int) {
      let pairs = Self.pairs(in: Self.rotated(records, by: offset), title: title, genres: genres, anchor: anchor)
      let used = features.values.compactMap { $0.first.map { Set($0.albums.map(\.id)) } }
      let first = pairs.firstIndex { !used.contains(Set($0.albums.map(\.id))) }
      if first != nil || topic == .time { features[topic] = Self.rotated(pairs, by: first ?? 0) }
    }
    add(.time, period.title, period.genres, offset: period.rawValue)
    add(.focus, "Quiet hours", ["ambient", "classical", "instrumental", "chamber", "piano"], offset: 4)
    add(.move, "In motion", ["dance", "rock", "funk", "electronic", "pop", "hip hop"], offset: 5)
    self.features = features
  }

  func label(for topic: DiscoveryTopic) -> String {
    topic == .time ? period.label : topic.rawValue.capitalized
  }

  static func daypart(at date: Date, calendar: Calendar = .current) -> String {
    Daypart(hour: calendar.component(.hour, from: date)).label
  }

  static func nextChange(after date: Date, calendar: Calendar = .current) -> Date {
    let day = calendar.startOfDay(for: date)
    return Daypart.allCases.compactMap {
      calendar.date(bySettingHour: $0.rawValue, minute: 0, second: 0, of: day)
    }.first { $0 > date } ?? calendar.date(byAdding: .day, value: 1, to: day) ?? .distantFuture
  }

  func feature(_ topic: DiscoveryTopic, turn: Int = 0) -> AlbumFeature? {
    guard let choices = features[topic], !choices.isEmpty else { return nil }
    return choices[max(0, turn) % choices.count]
  }

  func canShuffle(_ topic: DiscoveryTopic) -> Bool { (features[topic]?.count ?? 0) > 1 }
  func album(byID id: String) -> MusicItem? { albums[id] }
  func album(for song: MusicItem) -> MusicItem? { song.albumID.flatMap { albums[$0] } }
  func trackCount(for song: MusicItem) -> Int? { album(for: song)?.trackCount }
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

  static func canPlayAlbum(_ album: MusicItem, tracks: [MusicItem]) -> Bool {
    guard album.kind == "MusicAlbum", JellyfinID.valid(album.id), tracks.count >= 3,
      (album.trackCount ?? tracks.count) == tracks.count,
      Set(tracks.map { playlistTrackKey($0.id) }).count == tracks.count,
      tracks.allSatisfy({ $0.kind == "Audio" && JellyfinID.valid($0.id) && ($0.albumID ?? album.id) == album.id })
    else { return false }
    var disc = 1
    var index = 1
    for track in tracks {
      let current = max(1, track.details?.disc ?? 1)
      if current != disc {
        guard current == disc + 1, index > 1 else { return false }
        disc = current
        index = 1
      }
      guard track.number == 0 || track.number == index else { return false }
      index += 1
    }
    return true
  }
}

private extension AlbumRecommendations {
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
      case .morning: "First light"
      case .afternoon: "Open air"
      case .evening: "After sunset"
      case .night: "Moonlit"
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

  static func rotated<T>(_ values: [T], by seed: Int) -> [T] {
    guard !values.isEmpty else { return [] }
    let offset = seed % values.count
    return Array(values.dropFirst(offset) + values.prefix(offset))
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
      return AlbumFeature(title: artist.name, caption: "Artist spotlight",
        subtitle: "Two albums by \(artist.name).",
        reason: "Explore two records from the same artist in your library.",
        albums: pair, artist: artist.item)
    }
  }

  static func pairs(
    in records: [MusicItem], title: String, genres: Set<String>, anchor: MusicItem?
  ) -> [AlbumFeature] {
    let favoriteTags = anchor.map(tags) ?? []
    let scored = records.map { album in
      let tags = tags(album)
      let mood = genres.isDisjoint(with: tags) ? 0 : 4
      let familiarity = favoriteTags.isDisjoint(with: tags) ? 0 : 1
      return (album, mood + familiarity + (album.favorite == true ? 1 : 0))
    }
    var remaining = scored.sorted { $0.1 > $1.1 }.map(\.0)
    var features: [AlbumFeature] = []
    while remaining.count >= 2 {
      let first = remaining.removeFirst()
      let index = remaining.firstIndex { !sameArtist(first, $0) } ?? 0
      let second = remaining.remove(at: index)
      let seconds = first.duration + second.duration
      let hasTime = first.duration > 0 && second.duration > 0 && seconds < 86400
      let caption = hasTime ? "2 albums · \(max(1, Int((seconds / 60).rounded()))) min" : "2 albums"
      let styles = [first, second].flatMap { $0.details?.genres ?? [] }
      let reason: String
      if let anchor, anchor.id != first.id, anchor.id != second.id,
        let style = styles.first(where: { favoriteTags.contains($0.lowercased()) }) {
        reason = "Picked for the “\(style)” tag shared with \(anchor.title)."
      } else if let style = styles.first(where: { genres.contains($0.lowercased()) }) {
        reason = "The “\(style)” tag inspired this pair. Both albums play in track order."
      } else if let favorite = [first, second].first(where: { $0.favorite == true }) {
        reason = "Built around \(favorite.title), one of your favorites."
      } else {
        reason = "Two albums from your library, rotated daily and played in track order."
      }
      let subtitle = sameArtist(first, second)
        ? "Two albums by \(first.artist)." : "From \(first.artist) to \(second.artist)."
      features.append(AlbumFeature(title: title, caption: caption, subtitle: subtitle, reason: reason,
        albums: [first, second]))
    }
    return features
  }
}
