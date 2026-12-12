import AVKit
import SwiftUI

struct MediaDetail: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let store: PlayerStore
  @State private var showingPlayer = false
  @State private var resume: Double?
  @State private var tone: ArtworkTone?

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        MediaCover(
          item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3.0, radius: 12
        ) { tone = $0 }
        .frame(maxWidth: 234).shadow(color: .black.opacity(0.17), radius: 15, y: 9)
        VStack(spacing: 6) {
          Text(item.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
          if !item.subtitle.isEmpty {
            Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
          }
        }.multilineTextAlignment(.center)
        Button {
          showingPlayer = true
        } label: {
          Label(playTitle, systemImage: "play.fill").font(.headline).padding(.horizontal, 10)
        }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
          .accessibilityIdentifier("media-play")
        if let overview = item.overview, !overview.isEmpty {
          Text(overview).font(.body).lineSpacing(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }.padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
    }
    .background {
      ArtworkToneGradient(tone: tone).background(MusicUI.canvas).ignoresSafeArea()
    }
    .navigationBarTitleDisplayMode(.inline)
    .fullScreenCover(isPresented: $showingPlayer) {
      MediaPlayerView(item: item, artwork: artwork, store: store)
    }
    .task(id: showingPlayer) {
      if !showingPlayer, let access {
        resume = try? await access.storage.mediaPosition(item.id, access: access)
      }
    }
  }

  private var playTitle: String {
    let point = resume ?? item.resume
    if point > 0, let time = listeningTime(point) { return "Resume at \(time)" }
    return item.kind == .audioBook ? "Listen" : "Play"
  }
}

@MainActor @Observable private final class ViewingSession {
  enum State { case preparing, ready, failed }
  private(set) var state = State.preparing
  let player = AVPlayer()
  private var bridge: MediaHTTPBridge?
  private var status: NSKeyValueObservation?
  private var failure: NSObjectProtocol?
  private var ended: NSObjectProtocol?
  private var observer: Any?
  private var isTranscoding = false
  private var checkpoint: Double?
  private var generation = UUID()
  private var startup: Task<Void, Never>?

  func start(_ item: LibraryMedia, service: any MediaCatalogServing, store: PlayerStore) {
    stop()
    let owner = generation
    let access = store.mediaStorage
    player.isMuted = store.isFixture
    state = .preparing
    startup = Task { [weak self] in
      guard let self else { return }
      let saved =
        if let access {
          try? await access.storage.mediaPosition(item.id, access: access)
        } else { Optional<Double>.none }
      guard generation == owner, !Task.isCancelled else { return }
      let position = saved ?? item.resume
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
    isTranscoding = transcode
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
      if !isTranscoding, state == .preparing, source.usesBridge {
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
        state = .failed
        player.pause()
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
        guard nativeItem.status == .readyToPlay, self.state == .preparing else { return }
        if position > 0 {
          let moved = await self.player.seek(
            to: CMTime(seconds: position, preferredTimescale: 600),
            toleranceBefore: .zero, toleranceAfter: .zero)
          guard owner == self.generation, self.player.currentItem === nativeItem else { return }
          guard moved else {
            failed()
            return
          }
        }
        self.state = .ready
        self.observer = self.player.addPeriodicTimeObserver(
          forInterval: CMTime(seconds: 10, preferredTimescale: 600), queue: .main
        ) { [weak self] point in
          Task { @MainActor in
            guard let self, self.generation == owner, point.seconds.isFinite, self.player.rate > 0
            else { return }
            self.checkpoint = point.seconds
            self.save(item, access: access)
          }
        }
        self.player.play()
      }
    }
    try await Task.sleep(for: .seconds(20))
    if owner == generation, state == .preparing { failed() }
  }

  private func save(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    guard let access, let checkpoint else { return }
    Task { try? await access.storage.saveMediaPosition(checkpoint, item: item.id, access: access) }
  }

  func close(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    let seconds = player.currentTime().seconds
    if state == .ready, seconds.isFinite, seconds > 0 {
      let duration = player.currentItem?.duration.seconds ?? 0
      checkpoint = duration.isFinite && duration > 0 && seconds >= duration - 0.2 ? 0 : seconds
      save(item, access: access)
    }
    stop()
  }

  private func resetPlayer() {
    status?.invalidate()
    status = nil
    if let failure { NotificationCenter.default.removeObserver(failure) }
    if let ended { NotificationCenter.default.removeObserver(ended) }
    if let observer { player.removeTimeObserver(observer) }
    failure = nil
    ended = nil
    observer = nil
    player.pause()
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

struct MediaPlayerView: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let store: PlayerStore
  @State private var session = ViewingSession()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button("Close player", systemImage: "xmark") { dismiss() }
          .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
          .accessibilityIdentifier("media-close")
        Text(item.kind == .audioBook ? "Audiobook" : item.title).font(.headline).lineLimit(1)
        Spacer()
      }.padding(.horizontal, 16).padding(.vertical, 6)
      ZStack {
        switch session.state {
        case .preparing:
          MusicSkeleton(radius: 12).aspectRatio(16.0 / 9, contentMode: .fit)
            .accessibilityLabel("Preparing playback")
        case .failed:
          ContentUnavailableView {
            Label("Couldn’t start playback", systemImage: "play.slash")
          } description: {
            Text("Check the connection and that Jellyfin can play this format.")
          } actions: {
            Button("Try again") { session.start(item, service: artwork.service, store: store) }
          }
        case .ready:
          if item.kind == .audioBook {
            AudiobookPlayer(item: item, artwork: artwork, player: session.player)
          } else {
            VideoPlayer(player: session.player)
              .accessibilityIdentifier("media-player")
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(.black).preferredColorScheme(.dark)
    .onAppear { session.start(item, service: artwork.service, store: store) }
    .onDisappear { session.close(item, access: store.mediaStorage) }
    .onChange(of: store.playbackRequested) { _, music in if music { dismiss() } }
  }
}
