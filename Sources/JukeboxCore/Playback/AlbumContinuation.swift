import Foundation

enum AlbumPairState: Hashable {
  case ready, loading, playing, paused, failed(album: String)
}

struct AlbumPair: Equatable {
  let origin: PlaybackOrigin
  let first: String
  let second: String

  init?(_ albums: [MusicItem], origin: PlaybackOrigin?) {
    guard let origin, albums.count == 2, albums.allSatisfy({ $0.kind == "MusicAlbum" }),
      albums[0].id != albums[1].id else { return nil }
    self.origin = origin
    first = albums[0].id
    second = albums[1].id
  }
}

struct MacPlaybackSelection {
  let session: String
  let origin: PlaybackOrigin
  let tracks: [String]
  let start: Int
  let playlistID: String?
  let albumID: String?
  let pair: AlbumPair?
  let secondStart: Int?

  func position(in queue: DesktopPlayback.Queue?) -> Int? {
    guard let queue, queue.id.session == session, tracks.indices.contains(start) else { return nil }
    var visible: [String] = []
    for entry in [queue.current] + queue.upNext {
      guard case .jellyfin(_, _, let item) = entry.source else { return nil }
      visible.append(playlistTrackKey(item))
    }
    guard let current = visible.first else { return nil }
    let index = queue.hasMore ? tracks[start...].firstIndex(of: current) : tracks.count - visible.count
    guard let index, index >= start, index < tracks.count,
      tracks[index...].starts(with: visible), queue.hasMore == (tracks.count - index > visible.count)
    else { return nil }
    return index
  }

  func matches(_ selection: PlaybackSelection) -> Bool {
    albumID == nil && pair == nil && selection.origin == origin && selection.playlist?.id == playlistID
      && tracks.count == selection.items.count && tracks.elementsEqual(selection.items.lazy.map { playlistTrackKey($0.id) })
  }
}

extension AlbumContent {
  func canQueue(_ requested: MusicItem, order: AlbumRecommendations.TrackOrder) -> Bool {
    guard error == nil, album.id == requested.id,
      (requested.trackCount ?? tracks.count) == tracks.count else { return false }
    let counted = requested.trackCount != nil || album.trackCount != nil
    return AlbumRecommendations.canPlayAlbum(album, tracks: tracks, order: counted ? order : .consecutive)
  }
}

struct AlbumContinuation: Equatable {
  let album: MusicItem?
}

struct AlbumBoundary: Identifiable {
  let origin: PlaybackOrigin
  let membership: UUID
  let album: MusicItem
  let range: Range<Int>
  let id: UUID
  let queued: MusicItem?
  let decision: AlbumContinuation?
  let tracksAfterQueuedAlbum: Int
  var fixed: Bool { queued != nil && decision == nil }

  init?(
    contents: QueueContents, index: Int, origin: PlaybackOrigin, decision: AlbumContinuation?,
    recommendations: AlbumRecommendations
  ) {
    let entries = contents.entries
    guard contents.playlistID == nil, contents.library == origin.library, entries.indices.contains(index),
      let albumID = entries[index].track.albumID, !albumID.isEmpty else { return nil }
    var first = index
    while first > 0 && entries[first - 1].track.albumID == albumID { first -= 1 }
    var end = index + 1
    while end < entries.count && entries[end].track.albumID == albumID { end += 1 }
    guard let album = Self.record(entries[first..<end], recommendations) else { return nil }
    self.origin = origin
    membership = contents.id
    self.album = album
    range = first..<end
    id = entries[end - 1].id
    self.decision = decision
    guard end < entries.count else {
      queued = nil
      tracksAfterQueuedAlbum = 0
      return
    }
    if let chosen = decision?.album {
      queued = chosen
      tracksAfterQueuedAlbum = 0
    } else {
      guard let nextID = entries[end].track.albumID, !nextID.isEmpty else { return nil }
      let nextTracks = entries[end...].prefix { $0.track.albumID == nextID }
      guard let next = Self.record(nextTracks, recommendations) else { return nil }
      queued = next
      tracksAfterQueuedAlbum = entries.endIndex - nextTracks.endIndex
    }
  }

  private static func record(
    _ entries: ArraySlice<QueueEntry>, _ recommendations: AlbumRecommendations
  ) -> MusicItem? {
    guard let track = entries.first?.track, let id = track.albumID else { return nil }
    let tracks = entries.map(\.track)
    let album = recommendations.album(byID: id) ?? MusicItem(
      id: id, title: track.album, artist: track.artist, album: track.album,
      duration: tracks.reduce(0) { $0 + $1.duration }, number: 0, kind: "MusicAlbum",
      imageID: track.imageID, imageTag: track.imageTag, artistCredits: track.artistCredits,
      albumArtistIDs: track.albumArtistIDs)
    return AlbumRecommendations.canPlayAlbum(album, tracks: tracks) ? album : nil
  }
}

enum AlbumContinuationError: LocalizedError {
  case queueChanged, unavailable
  var errorDescription: String? {
    switch self {
    case .queueChanged: "The queue changed. Choose a new album."
    case .unavailable: "Couldn’t load the full album. Try again or choose another."
    }
  }
}
