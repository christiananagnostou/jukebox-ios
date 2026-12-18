import Foundation

struct VerifiedTrack: Sendable {
  let track: MusicItem
  let library: String
}

protocol TransferCatalog: MusicCatalogServing {
  func verifyTransfer(_ access: TransferAccess) async throws
  func verifiedTracks(ids: [String]) async throws -> [VerifiedTrack]
}

extension JellyfinClient: TransferCatalog {}

#if DEBUG
  extension FixtureCatalog: TransferCatalog {
    func verifyTransfer(_ access: TransferAccess) throws {
      guard access.matches(server: "invented-server", user: "invented-listener") else {
        throw TransferError.account
      }
    }
    func verifiedTracks(ids: [String]) async throws -> [VerifiedTrack] {
      try await validate(ids: ids).map { VerifiedTrack(track: $0, library: "fixture-music") }
    }
  }
#endif

struct PlaybackBuffer: Sendable {
  let source: MediaSource
  let ready: @MainActor @Sendable () -> Bool
  let start: @MainActor @Sendable (PreparedEntry, Double) async throws -> Void
}

struct IncomingPlayback: Sendable {
  let audio: PlaybackBuffer
  let position: Double
}

extension MediaSource {
  func canResumeBuffer(at position: Double, target: MediaSource) -> Bool {
    guard timeOrigin == target.timeOrigin, !target.preferPreciseTiming || preferPreciseTiming else {
      return false
    }
    return !serverTimeSeek || abs(timeOrigin - position) < 0.0001
  }
}

struct IncomingQueue: Sendable {
  let entries: [QueueEntry]
  let audio: PlaybackBuffer
  let current: @MainActor @Sendable () -> Bool
}

struct TransferAnchor: Sendable {
  let catalog: any TransferCatalog
  let current: @MainActor @Sendable () -> Bool
}

extension TransferCatalog {
  func resolveQueue(_ receipt: TransferReceipt) async throws -> [QueueEntry] {
    let keys = ([receipt.source.itemId] + receipt.nextItemIds).map(playlistTrackKey)
    let tracks = try await verifiedTracks(ids: keys)
    var found: [String: VerifiedTrack] = [:]
    for track in tracks where track.track.kind == "Audio" {
      found[playlistTrackKey(track.track.id)] = track
    }
    return try keys.map {
      guard let song = found[$0] else { throw TransferError.unavailable }
      return QueueEntry(song.track, libraryID: song.library)
    }
  }
}
