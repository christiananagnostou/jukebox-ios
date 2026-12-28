import Foundation

struct ListeningHighlights: Sendable {
  struct Sources: Equatable, Sendable {
    private let peers: Set<String>

    init(_ shared: RankingExchange?) {
      peers = Set(shared?.devices.map(\.deviceId) ?? [])
    }

    func permits(_ peer: ListeningDevice?) -> Bool {
      guard let peer else { return true }
      return peers.contains(peer.id)
    }

    func retains(_ previous: Self) -> Bool { previous.peers.isSubset(of: peers) }
  }

  struct Rank: Identifiable, Sendable, Equatable {
    let id: String
    var plays = 0
    var listenedMs = 0

    mutating func add(_ item: ListeningItem) {
      plays += item.plays
      listenedMs += item.listenedMs
    }

    static func sorted(_ values: [String: Rank]) -> [Rank] {
      values.values.filter { $0.plays > 0 }.sorted {
        if $0.plays != $1.plays { return $0.plays > $1.plays }
        if $0.listenedMs != $1.listenedMs { return $0.listenedMs > $1.listenedMs }
        return $0.id < $1.id
      }
    }
  }

  let plays: Int
  let songCount: Int
  let albumCount: Int
  let songs: [Rank]
  let albums: [Rank]
  let artists: [Rank]
  let discovered: [Rank]
  let rediscovered: [Rank]
  let credits: [String: MusicCredit]
  let partial: Bool

  func missingAlbums(in metadata: [String: MusicItem]) -> Set<String> {
    Set((albums + rediscovered.prefix(6)).map(\.id).filter { metadata[$0] == nil })
  }

  private static func rankingRows(_ entries: ListeningItems, window: ListeningWindow)
    -> some Sequence<ListeningItem>
  {
    let hasPlays = entries.items.contains { $0.plays > 0 && window.contains($0.date) }
    let rows = hasPlays ? entries.items : []
    return rows.lazy.filter { item in
      guard window.availableDays.contains(item.date), item.date < window.days.upperBound else { return false }
      return item.plays > 0 || (item.listenedMs > 0 && window.days.contains(item.date))
    }
  }

  @concurrent static func trackIDs(_ entries: ListeningItems, window: ListeningWindow,
    known: [String: MusicItem]) async -> [String] {
    var seen = Set<String>()
    return rankingRows(entries, window: window).compactMap { row in
      guard known[row.itemId] == nil, seen.insert(row.itemId).inserted else { return nil }
      return row.itemId
    }
  }

  @concurrent static func build(window: ListeningWindow, items: ListeningItems,
    tracks: [String: MusicItem]) async -> Self {
    Self(window: window, items: items, tracks: tracks)
  }

  init(window: ListeningWindow, items: ListeningItems, tracks: [String: MusicItem]) {
    var songRanks: [String: Rank] = [:]
    var albumRanks: [String: Rank] = [:]
    var artistRanks: [String: Rank] = [:]
    var newToLibrary = Set<String>()
    var returningAlbums = Set<String>()
    var lastAlbum: [String: String] = [:]
    var seenArtists = Set<String>()
    var info: [String: MusicCredit] = [:]
    var missing = items.partial
    var count = 0
    var cutoffs: [String: String] = [:]
    for item in Self.rankingRows(items, window: window).sorted(by: { $0.date < $1.date }) {
      guard let track = tracks[item.itemId], track.kind == "Audio" else {
        missing = true
        continue
      }
      let within = window.days.contains(item.date)
      if within {
        count += item.plays
        songRanks[item.itemId, default: Rank(id: item.itemId)].add(item)
      }
      if let album = track.albumID.map(playlistTrackKey) {
        if within { albumRanks[album, default: Rank(id: album)].add(item) }
        if item.plays > 0 {
          if within, let prior = lastAlbum[album], prior != item.date, !returningAlbums.contains(album) {
            if cutoffs[item.date] == nil,
              let day = ListeningDay.parse(item.date, in: window.calendar),
              let cutoff = window.calendar.date(byAdding: .day, value: -30, to: day) {
              cutoffs[item.date] = ListeningDay.key(cutoff, in: window.calendar)
            }
            if let cutoff = cutoffs[item.date], prior <= cutoff { returningAlbums.insert(album) }
          }
          lastAlbum[album] = item.date
        }
      }
      if let artist = track.artistCredits?.first {
        let id = playlistTrackKey(artist.id)
        if item.plays > 0, seenArtists.insert(id).inserted, within { newToLibrary.insert(id) }
        if within {
          info[id] = artist
          artistRanks[id, default: Rank(id: id)].add(item)
        }
      }
    }
    plays = count
    partial = missing
    credits = info
    let rankedSongs = Rank.sorted(songRanks)
    let rankedAlbums = Rank.sorted(albumRanks)
    let rankedArtists = Rank.sorted(artistRanks)
    songCount = rankedSongs.count
    albumCount = rankedAlbums.count
    songs = Array(rankedSongs.prefix(8))
    albums = Array(rankedAlbums.prefix(6))
    artists = Array(rankedArtists.prefix(6))
    discovered = rankedArtists.filter { newToLibrary.contains($0.id) }
    rediscovered = rankedAlbums.filter { returningAlbums.contains($0.id) }
  }
}
