import AVFoundation
import SwiftUI

struct AudiobookPlayer: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let player: AVPlayer
  @State private var tone: ArtworkTone?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    GeometryReader { geometry in
      let wide = geometry.size.width > 540 && !size.isAccessibilitySize
      let layout =
        wide ? AnyLayout(HStackLayout(spacing: 30)) : AnyLayout(VStackLayout(spacing: 26))
      ScrollView {
        layout {
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: 14) { tone = $0 }
            .frame(maxWidth: wide ? 190 : 300)
            .shadow(color: .black.opacity(0.27), radius: 18, y: 10)
          VStack(spacing: AppSpacing.section) {
            VStack(spacing: AppSpacing.detail) {
              Text(item.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
              if !item.authors.isEmpty {
                Text(item.authors.joined(separator: ", ")).foregroundStyle(.secondary)
              }
            }.multilineTextAlignment(.center)
            ListeningControls(player: player, duration: item.duration)
          }
        }
        .padding(AppSpacing.section)
        .frame(maxWidth: wide ? 840 : 480)
        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
      }
    }
    .background { ArtworkToneGradient(tone: tone).ignoresSafeArea() }
    .accessibilityIdentifier("media-player")
  }
}

private struct ListeningControls: View {
  let player: AVPlayer
  let duration: Double?
  private var transport: AudiobookTransport {
    AudiobookTransport(player: player, duration: duration)
  }
  @State private var clock = 0.0
  @State private var dragging: Double?
  @State private var length = 0.0
  @State private var running = false
  @State private var speed: Float = 1
  @State private var observer: Any?
  @State private var status: NSKeyValueObservation?

  var body: some View {
    VStack(spacing: AppSpacing.block) {
      VStack(spacing: 0) {
        if length > 0 {
          Slider(
            value: Binding(get: { min(dragging ?? clock, length) }, set: { dragging = $0 }),
            in: 0...length
          ) { editing in
            if !editing, let target = dragging {
              seek(target)
              dragging = nil
            }
          }.accessibilityLabel("Position")
            .accessibilityValue(listeningTime(dragging ?? clock) ?? "")
            .accessibilityAdjustableAction { direction in
              skip(direction == .increment ? 15 : -15)
            }
        }
        HStack {
          Text(listeningTime(dragging ?? clock) ?? "0:00")
            .accessibilityIdentifier("book-elapsed")
          Spacer()
          if length > 0 { Text(listeningTime(length) ?? "") }
        }.monospacedDigit().font(AppType.notice).foregroundStyle(.secondary)
      }
      HStack(spacing: 25) {
        Button("Back 15 seconds", systemImage: "gobackward.15") { skip(-15) }
          .frame(minWidth: AppSize.target, minHeight: AppSize.target).accessibilityIdentifier("book-back")
        Button(running ? "Pause" : "Play", systemImage: running ? "pause.fill" : "play.fill") {
          transport.toggle()
        }.symbolSwap(running)
          .buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.extraLarge)
          .accessibilityIdentifier("book-toggle")
        Button("Forward 30 seconds", systemImage: "goforward.30") { skip(30) }
          .frame(minWidth: AppSize.target, minHeight: AppSize.target).accessibilityIdentifier("book-forward")
      }.labelStyle(.iconOnly).font(.title).foregroundStyle(.white)
      Menu {
        Picker("Playback speed", selection: $speed) {
          ForEach([Float(0.75), 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
            Text("\(rate.formatted())×").tag(rate)
          }
        }
      } label: {
        Label("\(speed.formatted())×", systemImage: "speedometer").font(
          .subheadline.weight(.medium)
        )
        .padding(.horizontal, AppSpacing.group).frame(minHeight: AppSize.target)
      }
      .accessibilityLabel("Playback speed").accessibilityValue("\(speed.formatted()) times")
      .onChange(of: speed) { _, rate in
        player.defaultRate = rate
        if running { player.rate = rate }
      }
    }
    .onAppear {
      length = transport.length ?? 0
      let start = player.currentTime().seconds
      if start.isFinite { clock = max(0, start) }
      speed = player.defaultRate
      status = player.observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
        Task { @MainActor in running = player.timeControlStatus != .paused }
      }
      observer = player.addPeriodicTimeObserver(
        forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
      ) { time in
        Task { @MainActor in if time.seconds.isFinite { clock = max(0, time.seconds) } }
      }
    }
    .onDisappear {
      status?.invalidate()
      status = nil
      if let observer { player.removeTimeObserver(observer) }
      observer = nil
    }
  }

  private func skip(_ interval: Double) {
    if let target = transport.skip(interval) { clock = target }
  }

  private func seek(_ value: Double) {
    if let target = transport.seek(value) { clock = target }
  }
}
