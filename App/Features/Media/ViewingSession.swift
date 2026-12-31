import AVFoundation
import Observation

@MainActor @Observable final class ViewingSession {
  enum State { case preparing, ready, failed }
  private(set) var state = State.preparing
  private(set) var player = AVPlayer()
  private(set) var chapterEnd: Double?
  private var bookRemote: AudiobookRemote?
  private var bridge: MediaHTTPBridge?
  private var status: NSKeyValueObservation?
  private var activity: NSKeyValueObservation?
  private var jumped: NSObjectProtocol?
  private var reports: JellyfinPlayback?
  private var failure: NSObjectProtocol?
  private var ended: NSObjectProtocol?
  private var observer: Any?
  private var isSeeking = false
  private var checkpoint: MediaCheckpoint?
  private var generation = UUID()
  private var startup: Task<Void, Never>?

  func start(
    _ item: LibraryMedia, at point: MediaResumePoint, service: any MediaCatalogServing,
    store: PlayerStore, space: MediaSpace?
  ) {
    guard !store.isSample else { state = .failed; return }
    stop()
    let owner = generation
    let access = store.mediaStorage
    if checkpoint?.access?.lease != access?.lease || checkpoint?.item != item {
      checkpoint = MediaCheckpoint(item: item, access: access)
    }
    let position = checkpoint?.seconds ?? point.seconds
    let downloads = item.kind == .audioBook ? store.bookDownloads : nil
    if player.status == .failed { player = AVPlayer() }
    player.isMuted = store.isFixture
    state = .preparing
    let previous = space?.pendingPositionSave
    startup = Task { [weak self] in
      await previous?.value
      guard let self else { return }
      guard generation == owner, !Task.isCancelled, access?.lease == store.mediaStorage?.lease else { return }
      store.yieldToMedia()
      do {
        try await MusicAudioSession.shared.activate(owner: owner)
        guard owner == generation, !Task.isCancelled else {
          await MusicAudioSession.shared.deactivate(owner: owner)
          return
        }
        let local = try await downloads?.file(for: item)
        guard owner == generation, !Task.isCancelled, access?.lease == store.mediaStorage?.lease
        else {
          await MusicAudioSession.shared.deactivate(owner: owner)
          return
        }
        reports = local == nil ? store.playbackReports : nil
        let transcode =
          item.kind != .audioBook
          && ["mkv", "avi", "webm", "wmv", "flv"].contains(item.format ?? "")
        try await prepare(
          item, service: service, access: access, at: position,
          transcode: transcode, owner: owner, local: local)
      } catch {
        if generation == owner, !Task.isCancelled { stop(failed: true) }
      }
    }
  }

  private func prepare(
    _ item: LibraryMedia, service: any MediaCatalogServing, access: CatalogSnapshotAccess?,
    at position: Double, transcode: Bool, owner: UUID, local: URL? = nil
  ) async throws {
    let source: MediaSource
    if let local {
      source = MediaSource(
        url: local, quality: .original, preferPreciseTiming: true, serverDuration: item.duration)
    } else {
      source = try await service.stream(item, transcode: transcode)
    }
    try Task.checkCancellation()
    guard owner == generation else { return }
    let url: URL
    if source.usesBridge {
      let proxy = MediaHTTPBridge()
      bridge = proxy
      try await proxy.start()
      try Task.checkCancellation()
      guard owner == generation else {
        proxy.stop()
        return
      }
      url = try proxy.register(source, content: item.kind == .audioBook ? .audio : .video)
    } else {
      url = source.url
    }
    let nativeItem = AVPlayerItem(url: url)
    let failed: @MainActor @Sendable () -> Void = { [weak self, weak nativeItem] in
      guard let self, let nativeItem, generation == owner, player.currentItem === nativeItem else {
        return
      }
      if !transcode, player.status != .failed, state == .preparing, source.usesBridge {
        startup?.cancel()
        resetPlayer()
        startup = Task {
          do {
            try await prepare(
              item, service: service, access: access, at: position,
              transcode: true, owner: owner)
          } catch {
            if generation == owner, !Task.isCancelled { stop(failed: true) }
          }
        }
      } else {
        recordPosition(item, access: access)
        stop(failed: true)
      }
    }
    player.replaceCurrentItem(with: nativeItem)
    failure = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nativeItem, queue: .main
    ) { _ in Task { @MainActor in failed() } }
    ended = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: nativeItem, queue: .main
    ) { [weak self, weak nativeItem] _ in
      Task { @MainActor in
        guard let self, let nativeItem, self.generation == owner,
          self.player.currentItem === nativeItem else { return }
        if self.chapterEnd != nil {
          self.player.pause()
          self.cancelChapterTimer()
          self.recordPosition(item, access: access)
          return
        }
        let end = nativeItem.duration.seconds
        self.reports?.stop(owner, at: end.isFinite ? end : item.duration)
        self.checkpoint?.record(0)
      }
    }
    status = nativeItem.observe(\.status, options: [.initial, .new]) {
      [weak self, weak nativeItem] _, _ in
      Task { @MainActor in
        guard let self, let nativeItem, owner == self.generation,
          self.player.currentItem === nativeItem
        else { return }
        if nativeItem.status == .failed {
          failed()
          return
        }
        guard nativeItem.status == .readyToPlay, self.state == .preparing, !self.isSeeking else {
          return
        }
        if position > 0 {
          self.isSeeking = true
          let moved = await self.player.seek(
            to: CMTime(seconds: position, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero)
          guard owner == self.generation, self.player.currentItem === nativeItem else { return }
          self.isSeeking = false
          guard self.state == .preparing else { return }
          guard moved else {
            failed()
            return
          }
        }
        self.startup?.cancel()
        self.startup = nil
        self.state = .ready
        self.activity = self.player.observe(\.timeControlStatus, options: [.new]) {
          [weak self, weak nativeItem] _, _ in
          Task { @MainActor in
            guard let self, let nativeItem, self.generation == owner,
              self.player.currentItem === nativeItem else { return }
            let point = self.player.currentTime().seconds
            switch self.player.timeControlStatus {
            case .playing:
              self.reports?.playing(item.id, occurrence: owner, at: point, source: source)
            case .paused:
              self.reports?.observe(owner, at: point, paused: true)
              self.recordPosition(item, access: access)
            default: break
            }
          }
        }
        self.jumped = NotificationCenter.default.addObserver(
          forName: AVPlayerItem.timeJumpedNotification, object: nativeItem, queue: .main
        ) { [weak self] _ in
          Task { @MainActor in
            guard let self, self.generation == owner else { return }
            let position = self.player.currentTime().seconds
            if let end = self.chapterEnd, position > end + 0.05 { self.cancelChapterTimer() }
            self.reports?.observe(owner, at: position, seek: true)
          }
        }
        self.observer = self.player.addPeriodicTimeObserver(
          forInterval: CMTime(seconds: 10, preferredTimescale: 600), queue: .main
        ) { [weak self] point in
          Task { @MainActor in
            guard let self, self.generation == owner, point.seconds.isFinite, self.player.rate > 0
            else { return }
            self.recordPosition(item, access: access)
          }
        }
        if item.kind == .audioBook {
          self.bookRemote = AudiobookRemote(player: self.player, item: nativeItem, book: item)
          self.player.play()
        }
      }
    }
    try await Task.sleep(for: .seconds(20))
    if owner == generation, state == .preparing { failed() }
  }

  func recordPosition(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    let seconds = player.currentTime().seconds
    guard state == .ready, let checkpoint, checkpoint.access?.lease == access?.lease,
      seconds.isFinite, seconds >= 0 else { return }
    reports?.observe(generation, at: seconds)
    let duration = player.currentItem?.duration.seconds
    let point = MediaResumePoint(
      seconds, duration: duration?.isFinite == true ? duration : item.duration)
    checkpoint.record(point.seconds)
  }

  func close(
    _ item: LibraryMedia, store: PlayerStore, space: MediaSpace?, update: (Double) -> Void
  ) {
    recordPosition(item, access: store.mediaStorage)
    stop()
    let owner = generation
    guard let checkpoint else { return }
    checkpoint.close(in: space, current: { [self] in
      generation == owner && checkpoint.access?.lease == store.mediaStorage?.lease
    }, update: update)
  }

  func pauseAtChapterEnd(_ chapters: [AudioChapter]) {
    guard state == .ready, let current = player.currentItem,
      let end = chapters.ending(after: player.currentTime().seconds, duration: nil),
      !current.duration.seconds.isFinite || end < current.duration.seconds else { return }
    chapterEnd = end
    current.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 600)
  }

  func cancelChapterTimer() {
    guard chapterEnd != nil else { return }
    player.currentItem?.forwardPlaybackEndTime = .invalid
    chapterEnd = nil
  }

  private func resetPlayer() {
    cancelChapterTimer()
    isSeeking = false
    activity?.invalidate()
    activity = nil
    if let jumped { NotificationCenter.default.removeObserver(jumped) }
    jumped = nil
    status?.invalidate()
    status = nil
    if let failure { NotificationCenter.default.removeObserver(failure) }
    if let ended { NotificationCenter.default.removeObserver(ended) }
    if let observer { player.removeTimeObserver(observer) }
    failure = nil
    ended = nil
    observer = nil
    player.pause()
    bookRemote?.stop()
    bookRemote = nil
    player.replaceCurrentItem(with: nil)
    bridge?.stop()
    bridge = nil
  }

  private func stop(failed: Bool = false) {
    let owner = generation
    if failed { state = .failed }
    reports?.stop(owner, at: player.currentTime().seconds, failed: failed)
    reports = nil
    generation = UUID()
    Task { await MusicAudioSession.shared.deactivate(owner: owner) }
    startup?.cancel()
    startup = nil
    resetPlayer()
  }
}
