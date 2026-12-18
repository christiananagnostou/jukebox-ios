import Foundation
import Observation

@MainActor @Observable final class DesktopPlayer {
  var output = PlaybackOutput.phone
  private(set) var current: QueueEntry?
  private(set) var session: DesktopPlayback.Session?
  private(set) var playing = false
  private var sampledAt = ContinuousClock.now
  private var seconds = 0.0
  @ObservationIgnored private var artwork: Task<Void, Never>?

  var position: Double {
    let delta = sampledAt.duration(to: .now).components
    let elapsed = playing ? Double(delta.seconds) + Double(delta.attoseconds) / 1e18 : 0
    return min(seconds + elapsed, duration ?? .greatestFiniteMagnitude)
  }

  var duration: Double? {
    guard let time = current?.track.duration, time > 0 else { return nil }
    return time
  }

  func freeze() {
    seconds = position
    playing = false
  }

  func clear() {
    artwork?.cancel()
    artwork = nil
    output = .phone
    session = nil
    current = nil
    playing = false
    seconds = 0
  }

  func accept(_ playback: DesktopPlayback, access: TransferAccess, catalog: any TransferCatalog) throws {
    guard case .active(let next) = playback else {
      let selected = output
      clear()
      output = selected
      return
    }
    guard let song = access.song(next.current) else { throw TransferError.unavailable }
    let changed = session?.sessionId != next.sessionId || session?.current != next.current
    playing = next.status == .playing
    seconds = Double(next.positionMs) / 1000
    sampledAt = .now
    session = next
    guard changed else { return }
    artwork?.cancel()
    let row = next.current
    let entry = QueueEntry(MusicItem(id: song.itemId, title: row.title, artist: row.artist ?? "",
      album: "", duration: Double(row.durationMs ?? 0) / 1000, number: 0, kind: "Audio", imageID: nil, imageTag: nil))
    current = entry
    artwork = Task { [weak self] in
      guard let track = try? await catalog.verifiedTracks(ids: [song.itemId]).first,
        !Task.isCancelled, self?.current?.id == entry.id,
        playlistTrackKey(track.track.id) == playlistTrackKey(song.itemId), track.track.kind == "Audio"
      else { return }
      self?.current = QueueEntry(track.track, id: entry.id, libraryID: track.library)
    }
  }
}

extension PlayerStore {
  var macSelected: Bool { desktop?.remote.output == .desktop }
  var outputEntry: QueueEntry? { macSelected ? desktop?.remote.current : current }
  var outputRevision: UUID { macSelected ? desktop?.remote.current?.id ?? playerContentRevision : playerContentRevision }
  var outputRequested: Bool { macSelected ? desktop?.remote.playing == true : playbackRequested }
  var outputPosition: Double { macSelected ? desktop?.remote.position ?? 0 : playbackPosition }
  var outputDuration: Double? { macSelected ? desktop?.remote.duration : playbackDuration }
  var outputSeekLimit: Double { macSelected ? max(1, outputDuration ?? 0) : seekUpperBound }
  var outputBusy: Bool { desktop?.move.busy == true || (macSelected && desktop?.commandBusy == true) }
  var outputName: String { desktop?.deviceName ?? "Mac" }

  func toggleOutput() {
    if macSelected { desktop?.send(outputRequested ? .pause : .play, player: self) }
    else { toggle() }
  }

  func advanceOutput(forward: Bool) {
    if macSelected { desktop?.send(forward ? .next : .previous, player: self) }
    else if forward { next() }
    else { previous() }
  }

  func seekOutput(_ position: Double, occurrence: UUID) {
    guard outputEntry?.id == occurrence, position.isFinite else { return }
    if macSelected {
      guard position >= 0, position < Double(Int.max / 1000) else { return }
      desktop?.send(.seek, player: self, positionMs: Int((min(position, outputSeekLimit) * 1000).rounded()))
    } else {
      seek(position, occurrence: occurrence)
    }
  }

  func presence(for access: TransferAccess, output: PlaybackOutput) -> PhonePresence {
    var report = PhonePresence(serverId: access.serverId, userId: access.userId,
      status: .stopped, phoneState: phoneState, output: output)
    guard let song = current?.track, JellyfinID.valid(song.id), song.kind == "Audio",
      let position = transferPosition else { return report }
    let upcoming = queue.entries.dropFirst(queue.index + 1)
    let ids = upcoming.prefix(TransferRequest.nextLimit).map(\.track.id).prefix(while: JellyfinID.valid)
    report = PhonePresence(serverId: access.serverId, userId: access.userId,
      status: playbackRequested ? .playing : .paused, phoneState: report.phoneState, output: output)
    report.itemId = playlistTrackKey(song.id)
    report.positionMs = position
    report.title = PhonePresence.label(song.title)
    report.artist = PhonePresence.label(song.artist)
    if let duration = playbackDuration, duration.isFinite, duration > 0, duration < Double(Int.max / 1000) {
      report.durationMs = Int((duration * 1000).rounded())
    }
    report.nextItemIds = ids.map(playlistTrackKey)
    report.hasMore = upcoming.count > ids.count
    return report
  }
}
