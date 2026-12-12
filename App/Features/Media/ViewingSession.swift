import AVFoundation
import Observation

@MainActor @Observable final class ViewingSession {
  enum State { case preparing, ready, failed }
  private(set) var state = State.preparing
  private(set) var player = AVPlayer()
  private var bookRemote: AudiobookRemote?
  private var bridge: MediaHTTPBridge?
  private var status: NSKeyValueObservation?
  private var failure: NSObjectProtocol?
  private var ended: NSObjectProtocol?
  private var observer: Any?
  private var isSeeking = false
  private var checkpoint: Double?
  private var pendingWrite: Task<Void, Never>?
  private var generation = UUID()
  private var startup: Task<Void, Never>?

  func start(
    _ item: LibraryMedia, at point: MediaResumePoint, service: any MediaCatalogServing,
    store: PlayerStore
  ) {
    let position = checkpoint ?? point.seconds
    stop()
    let owner = generation
    let access = store.mediaStorage
    if player.status == .failed { player = AVPlayer() }
    player.isMuted = store.isFixture
    state = .preparing
    startup = Task { [weak self] in
      guard let self else { return }
      guard generation == owner, !Task.isCancelled else { return }
      store.yieldToMedia()
      do {
        try await MusicAudioSession.shared.activate(owner: owner)
        guard owner == generation, !Task.isCancelled else {
          await MusicAudioSession.shared.deactivate(owner: owner)
          return
        }
        let transcode =
          item.kind != .audioBook
          && ["mkv", "avi", "webm", "wmv", "flv"].contains(item.format ?? "")
        try await prepare(
          item, service: service, access: access, at: position,
          transcode: transcode, owner: owner)
      } catch {
        if generation == owner, !Task.isCancelled { state = .failed }
      }
    }
  }

  private func prepare(
    _ item: LibraryMedia, service: any MediaCatalogServing, access: CatalogSnapshotAccess?,
    at position: Double, transcode: Bool, owner: UUID
  ) async throws {
    let source = try await service.stream(item, transcode: transcode)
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
        resetPlayer()
        startup = Task {
          do {
            try await prepare(
              item, service: service, access: access, at: position,
              transcode: true, owner: owner)
          } catch {
            if generation == owner, !Task.isCancelled { state = .failed }
          }
        }
      } else {
        recordPosition(item, access: access)
        state = .failed
        resetPlayer()
      }
    }
    player.replaceCurrentItem(with: nativeItem)
    failure = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: nativeItem, queue: .main
    ) { _ in Task { @MainActor in failed() } }
    ended = NotificationCenter.default.addObserver(
      forName: AVPlayerItem.didPlayToEndTimeNotification, object: nativeItem, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.generation == owner else { return }
        self.checkpoint = 0
        self.save(item, access: access)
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

  private func save(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    guard let access, let checkpoint else { return }
    pendingWrite?.cancel()
    pendingWrite = Task {
      guard !Task.isCancelled else { return }
      try? await access.storage.saveMediaPosition(checkpoint, item: item.id, library: item.libraryID, access: access)
    }
  }

  func recordPosition(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    let seconds = player.currentTime().seconds
    guard state == .ready, seconds.isFinite, seconds >= 0 else { return }
    let duration = player.currentItem?.duration.seconds
    let point = MediaResumePoint(
      seconds, duration: duration?.isFinite == true ? duration : item.duration)
    guard point.seconds != checkpoint else { return }
    checkpoint = point.seconds
    save(item, access: access)
  }

  func close(_ item: LibraryMedia, access: CatalogSnapshotAccess?) -> Double? {
    recordPosition(item, access: access)
    stop()
    return checkpoint
  }

  private func resetPlayer() {
    isSeeking = false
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

  private func stop() {
    let owner = generation
    generation = UUID()
    Task { await MusicAudioSession.shared.deactivate(owner: owner) }
    startup?.cancel()
    startup = nil
    resetPlayer()
  }
}
