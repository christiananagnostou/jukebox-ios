import Foundation

struct QueueContents: Sendable {
  let id: UUID
  let entries: [QueueEntry]
  let library: String?
  let duration: Double?
  private let account: UUID?
  private let tracks: [String: Int]
  private let recordCounts: [Record: Int]
  let playlistID: String?
  let runs: [Run]

  private struct Record: Hashable, Sendable {
    let library: String
    let album: String
  }

  struct Run: Identifiable, Sendable {
    let id: UUID
    let range: Range<Int>
    let isAlbum: Bool
    let showArtists: Bool
  }

  private static func group(_ entries: [QueueEntry]) -> [Run] {
    var runs: [Run] = []
    var singles = 0
    var cursor = 0
    while cursor < entries.count {
      let start = cursor
      let first = entries[start]
      cursor += 1
      guard let album = first.track.albumID, !album.isEmpty, !first.track.album.isEmpty else { continue }
      var guests = false
      while cursor < entries.count, entries[cursor].libraryID == first.libraryID,
        entries[cursor].track.albumID == album {
        if entries[cursor].track.artist != first.track.artist { guests = true }
        cursor += 1
      }
      guard cursor > start + 1 else { continue }
      if singles < start {
        runs.append(Run(id: entries[singles].id, range: singles..<start, isAlbum: false, showArtists: true))
      }
      runs.append(Run(id: first.id, range: start..<cursor, isAlbum: true, showArtists: guests))
      singles = cursor
    }
    if singles < entries.count {
      runs.append(Run(id: entries[singles].id, range: singles..<entries.count, isAlbum: false, showArtists: true))
    }
    return runs
  }

  init(_ queue: QueueState = QueueState(), account: UUID? = nil) {
    id = queue.membershipRevision
    entries = queue.entries
    runs = Self.group(queue.entries)
    playlistID = queue.playlistID
    self.account = account
    var root = entries.first?.libraryID
    var counts: [String: Int] = [:]
    var songs: [Record: Set<String>] = [:]
    var total: Double? = 0
    for entry in entries {
      if entry.libraryID != root { root = nil }
      counts[entry.track.id, default: 0] += 1
      if playlistID == nil, let library = entry.libraryID, let album = entry.track.albumID {
        songs[Record(library: library, album: album), default: []].insert(playlistTrackKey(entry.track.id))
      }
      let seconds = entry.track.duration
      if let running = total {
        total = seconds > 0 && seconds.isFinite ? running + seconds : nil
      }
    }
    tracks = counts
    recordCounts = songs.mapValues(\.count)
    library = root
    duration = total.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
  }

  func containsRecord(_ album: String, library: String, trackCount: Int) -> Bool {
    let record = Record(library: library, album: album)
    return trackCount > 0 && recordCounts[record, default: 0] >= trackCount
  }

  func matches(_ selection: PlaybackSelection, shuffled: Bool) -> Bool {
    guard account == selection.origin.account, library == selection.origin.library,
      entries.count == selection.items.count, !entries.isEmpty
    else { return false }
    if let source = selection.playlist?.id {
      guard playlistID == source else { return false }
      if !shuffled {
        return entries.lazy.map(\.track.id).elementsEqual(selection.items.lazy.map(\.id))
      }
    }
    var remaining = tracks
    for item in selection.items {
      guard let count = remaining[item.id], count > 0 else { return false }
      if count == 1 { remaining[item.id] = nil } else { remaining[item.id] = count - 1 }
    }
    return remaining.isEmpty
  }

  func search(_ text: String) async throws -> [QueueEntry] {
    let terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard !terms.isEmpty else { return entries }
    var matches = [QueueEntry]()
    for entry in entries {
      try Task.checkCancellation()
      let song = entry.track
      let included = terms.allSatisfy { term in
        song.title.localizedStandardContains(term) || song.artist.localizedStandardContains(term)
          || song.album.localizedStandardContains(term)
      }
      if included { matches.append(entry) }
    }
    return matches
  }
}

@MainActor final class QueueRestoration {
  var saved: QueueState
  enum Stage {
    case reading(String)
    case current
    case remaining([MusicItem])
  }
  var stage: Stage
  var reading: Bool {
    if case .reading = stage { return true }
    return false
  }
  var task: Task<Void, Never>?
  var actions: [(PlayerStore) -> Void] = []
  private var membership: (UUID, QueueContents)?
  init(_ saved: QueueState, stage: Stage) {
    self.saved = saved
    self.stage = stage
  }
  func checkpoint(_ ready: QueueState) -> QueueState {
    var result = saved
    result.quality = ready.quality
    if case .current = stage { return result }
    let index = ready.current.flatMap { entry in
      saved.entries.firstIndex { $0.id == entry.id }
    }
    result.index = index ?? 0
    result.position = index == nil ? 0 : ready.position
    return result
  }
  func matches(_ selection: PlaybackSelection, account: UUID) -> Bool {
    guard selection.items.count == saved.entries.count else { return false }
    if membership?.0 != saved.membershipRevision {
      membership = (saved.membershipRevision, QueueContents(saved, account: account))
    }
    return membership?.1.matches(selection, shuffled: false) == true
  }
}
