import Foundation
import Observation

@MainActor @Observable final class DesktopPlayer {
  var output = PlaybackOutput.phone
  private(set) var current: QueueEntry?
  private(set) var queue: DesktopPlayback.Queue?
  private(set) var selection: MacPlaybackSelection?
  private(set) var albumID: String?

  func confirm(_ source: MacPlaybackSelection?) {
    guard let source, let index = source.position(in: queue), index == source.start else {
      selection = nil
      albumID = nil
      return
    }
    selection = source
    albumID = source.pair?.first ?? source.albumID
  }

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

  func clear(output: PlaybackOutput = .phone) {
    artwork?.cancel()
    artwork = nil
    self.output = output
    queue = nil
    confirm(nil)
    current = nil
    playing = false
    seconds = 0
  }

  func accept(_ playback: DesktopPlayback, access: TransferAccess, catalog: any TransferCatalog) throws {
    guard case .active(let next) = playback else {
      clear(output: output)
      return
    }
    guard let song = access.song(next.current) else { throw TransferError.unavailable }
    for entry in next.upNext {
      if case .jellyfin = entry.source, access.song(entry) == nil { throw TransferError.account }
    }
    let changed = queue?.id.session != next.sessionId || queue?.current != next.current
    playing = next.status == .playing
    seconds = Double(next.positionMs) / 1000
    sampledAt = .now
    queue = next.queue
    if let selection {
      if let index = selection.position(in: queue) {
        if let pair = selection.pair, let boundary = selection.secondStart {
          albumID = index >= boundary ? pair.second : pair.first
        }
      } else { confirm(nil) }
    }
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
  var outputBusy: Bool { desktop?.busy == true }
  var outputName: String { desktop?.deviceName ?? "Mac" }

  func queueEditIsCurrent() -> @MainActor () -> Bool {
    if macSelected, let desktop {
      let pairing = desktop.pairing
      let access = desktop.access
      let version = desktop.remote.queue?.id
      return { [weak self, weak desktop] in
        guard let self, let desktop else { return false }
        return self.desktop === desktop && self.macSelected && !desktop.busy
          && desktop.pairing == pairing && desktop.access == access && desktop.remote.queue?.id == version
      }
    }
    let command = playbackCommandIsCurrent()
    let revision = playerContentRevision
    let membership = queueContents.id
    return { [weak self] in
      guard let self else { return false }
      return command() && !self.macSelected && !self.outputBusy
        && self.playerContentRevision == revision && self.queueContents.id == membership
    }
  }

  func toggleOutput() {
    if macSelected { desktop?.send(.transport(outputRequested ? .pause : .play), player: self) }
    else { toggle() }
  }

  func advanceOutput(forward: Bool) {
    if macSelected { desktop?.send(.transport(forward ? .next : .previous), player: self) }
    else if forward { next() }
    else { previous() }
  }

  func seekOutput(_ position: Double, occurrence: UUID) {
    guard outputEntry?.id == occurrence, position.isFinite else { return }
    if macSelected {
      guard position < Double(Int.max / 1000) else { return }
      let bounded = min(max(0, position), outputSeekLimit)
      desktop?.send(.seek(Int((bounded * 1000).rounded())), player: self)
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
