import AVFoundation
import SwiftUI

#if DEBUG
  #Preview("Books — audiobook chapters and sleep timer") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    let item = LibraryMedia(
      id: "sound", title: "A field recording", kind: .audioBook, duration: 18,
      imageTag: "portrait", authors: ["A. Rowan"], chapters: [
        AudioChapter(start: 0, title: "The jetty"), AudioChapter(start: 6, title: "Open water"),
        AudioChapter(start: 12, title: "The crossing"),
      ])
    AudiobookPlayer(item: item, artwork: MediaArtwork(service: catalog), session: ViewingSession())
      .tint(AppColor.tint).preferredColorScheme(.dark)
  }
#endif

struct AudiobookPlayer: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let session: ViewingSession
  @State private var tone: ArtworkTone?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    GeometryReader { geometry in
      let wide = geometry.size.width > 540 && !size.isAccessibilitySize
      let layout =
        wide ? AnyLayout(HStackLayout(spacing: AppSpacing.section))
        : AnyLayout(VStackLayout(spacing: AppSpacing.section))
      ScrollView {
        layout {
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: 14) { tone = $0 }
            .frame(maxWidth: wide ? 190 : min(300, max(128, geometry.size.height * 0.36)))
            .shadow(color: .black.opacity(0.27), radius: 18, y: 10)
          VStack(spacing: AppSpacing.section) {
            VStack(spacing: AppSpacing.detail) {
              Text(item.title).font(AppType.identity).accessibilityAddTraits(.isHeader)
              if !item.authors.isEmpty {
                Text(item.authors.joined(separator: ", ")).foregroundStyle(.secondary)
              }
            }.multilineTextAlignment(.center)
            ListeningControls(session: session, item: item)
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
  let session: ViewingSession
  let item: LibraryMedia
  private var player: AVPlayer { session.player }
  private var transport: AudiobookTransport {
    AudiobookTransport(player: player, duration: item.duration)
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
        if !item.chapters.isEmpty { chapterPicker }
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
      HStack(spacing: AppSpacing.section) {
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
      HStack(spacing: AppSpacing.group) {
        Menu {
          Picker("Playback speed", selection: $speed) {
            ForEach([Float(0.75), 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
              Text("\(rate.formatted())×").tag(rate)
            }
          }
        } label: {
          Label("\(speed.formatted())×", systemImage: "speedometer")
            .padding(.horizontal, AppSpacing.group).frame(minHeight: AppSize.target)
        }
        .accessibilityLabel("Playback speed").accessibilityValue("\(speed.formatted()) times")
        .onChange(of: speed) { _, rate in
          player.defaultRate = rate
          if running { player.rate = rate }
        }
        if item.chapters.count > 1 { timer }
      }.font(AppType.control)
    }
    .onAppear {
      length = transport.length ?? 0
      let start = player.currentTime().seconds
      if start.isFinite { clock = max(0, start) }
      speed = player.defaultRate
      status = player.observe(\.timeControlStatus, options: [.initial, .new]) { player, _ in
        Task { @MainActor in
          running = player.timeControlStatus != .paused
          let time = player.currentTime().seconds
          if !running, time.isFinite { clock = max(0, time) }
        }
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

  private var chapterPicker: some View {
    let current = item.chapters.last { $0.start <= (dragging ?? clock) }
    return Menu {
      ForEach(item.chapters) { chapter in
        Button {
          seek(chapter.start)
        } label: {
          if current == chapter {
            Label(chapter.title, systemImage: "checkmark")
          } else {
            Text(chapter.title)
          }
          Text(listeningTime(chapter.start) ?? "")
        }.accessibilityIdentifier("audio-chapter-\(chapter.start)")
      }
    } label: {
      Label(current?.title ?? "Chapters", systemImage: "list.bullet")
        .font(AppType.control).lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: AppSize.target)
        .contentShape(.rect)
    }
    .accessibilityLabel("Chapters")
    .accessibilityValue(current?.title ?? "")
    .accessibilityIdentifier("audio-chapters")
  }

  private var timer: some View {
    let active = session.chapterEnd != nil
    return Menu {
      Button("End of chapter") { session.pauseAtChapterEnd(item.chapters) }
      if active { Button("Off") { session.cancelChapterTimer() } }
    } label: {
      Label(active ? "Chapter end" : "Sleep timer", systemImage: active ? "moon.zzz.fill" : "moon.zzz")
        .frame(minHeight: AppSize.target)
    }
    .disabled(!active && item.chapters.ending(after: clock, duration: nil) == nil)
    .accessibilityLabel("Sleep timer")
    .accessibilityValue(active ? "End of chapter" : "Off")
    .accessibilityIdentifier("audio-sleep")
  }

  private func skip(_ interval: Double) {
    seek(player.currentTime().seconds + interval)
  }

  private func seek(_ value: Double) {
    if let end = session.chapterEnd, item.chapters.ending(after: value, duration: nil) != end {
      session.cancelChapterTimer()
    }
    if let target = transport.seek(value) { clock = target }
  }
}
