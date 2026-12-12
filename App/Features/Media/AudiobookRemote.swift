import AVFoundation
import MediaPlayer

@MainActor struct AudiobookTransport {
  let player: AVPlayer
  let duration: Double?

  var length: Double? {
    if let length = player.currentItem?.duration.seconds, length.isFinite, length > 0 {
      return length
    }
    guard let duration, duration.isFinite, duration > 0 else { return nil }
    return duration
  }

  func play() {
    if let length, player.currentTime().seconds >= length - 0.1 { seek(0) }
    player.play()
  }

  func toggle() {
    if player.timeControlStatus == .paused { play() } else { player.pause() }
  }

  @discardableResult func skip(_ seconds: Double) -> Double? {
    seek(player.currentTime().seconds + seconds)
  }

  @discardableResult func seek(_ seconds: Double) -> Double? {
    guard seconds.isFinite else { return nil }
    let target = max(0, min(seconds, length ?? seconds))
    let time = CMTime(seconds: target, preferredTimescale: 600)
    guard time.isNumeric else { return nil }
    player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    return target
  }
}

@MainActor final class AudiobookRemote {
  private let transport: AudiobookTransport
  private let session: MPNowPlayingSession
  private weak var item: AVPlayerItem?
  private var bindings: [(MPRemoteCommand, Any)] = []

  init(player: AVPlayer, item: AVPlayerItem, book: LibraryMedia) {
    self.item = item
    transport = AudiobookTransport(player: player, duration: book.duration)
    session = MPNowPlayingSession(players: [player])
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: book.title,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
    ]
    if !book.authors.isEmpty {
      info[MPMediaItemPropertyArtist] = book.authors.joined(separator: ", ")
    }
    item.nowPlayingInfo = info
    session.automaticallyPublishesNowPlayingInfo = true
    let center = session.remoteCommandCenter
    center.skipBackwardCommand.preferredIntervals = [15]
    center.skipForwardCommand.preferredIntervals = [30]
    bind(center.playCommand) { $0.play() }
    bind(center.pauseCommand) { $0.player.pause() }
    bind(center.togglePlayPauseCommand) { $0.toggle() }
    bind(center.skipBackwardCommand) { $0.skip(-15) }
    bind(center.skipForwardCommand) { $0.skip(30) }
    let position = center.changePlaybackPositionCommand
    position.isEnabled = true
    let target = position.addTarget { [weak self] event in
      guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime,
        seconds.isFinite
      else { return .commandFailed }
      Task { @MainActor in self?.apply { $0.seek(seconds) } }
      return .success
    }
    bindings.append((position, target))
    session.becomeActiveIfPossible(completion: nil)
  }

  private func bind(
    _ command: MPRemoteCommand,
    _ action: @escaping @MainActor @Sendable (AudiobookTransport) -> Void
  ) {
    command.isEnabled = true
    let target = command.addTarget { [weak self] _ in
      Task { @MainActor in self?.apply(action) }
      return .success
    }
    bindings.append((command, target))
  }

  private func apply(_ action: (AudiobookTransport) -> Void) {
    guard let item, item === transport.player.currentItem else { return }
    action(transport)
  }

  func stop() {
    guard !bindings.isEmpty else { return }
    for (command, target) in bindings { command.removeTarget(target) }
    bindings.removeAll()
    item?.nowPlayingInfo = nil
    item = nil
    session.removePlayer(transport.player)
  }
}
