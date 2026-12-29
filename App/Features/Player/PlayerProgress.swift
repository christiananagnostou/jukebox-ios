import SwiftUI

extension PlayerPhase {
  var accessibilityDescription: String {
    switch self {
    case .paused: "Paused"
    case .preparing: "Preparing playback…"
    case .playing: "Playing"
    case .waiting: "Buffering…"
    case .failed: "Playback stopped"
    }
  }
}

struct PlayerProgress: View {
  let store: PlayerStore
  let occurrence: UUID
  let boundary: AlbumBoundary?
  let isCurrent: () -> Bool
  var compact = false
  @State private var albumID: UUID?

  private struct Scope: Hashable {
    let revision: UUID
    let membership: UUID?
  }

  var body: some View {
    let album = AlbumTimeline(store, boundary: boundary)
    PlayerSlider(store: store, occurrence: occurrence, isCurrent: isCurrent, album: album,
      albumID: $albumID, compact: compact)
      .id(Scope(revision: store.outputRevision, membership: album?.boundary.membership))
      .onChange(of: album?.boundary.id) { albumID = nil }
  }
}

private struct PlayerSlider: View {
  let store: PlayerStore
  let occurrence: UUID
  let isCurrent: () -> Bool
  let album: AlbumTimeline?
  @Binding var albumID: UUID?
  let compact: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var scrub = PlaybackScrub()

  private var timeline: AlbumTimeline? { album?.boundary.id == albumID ? album : nil }
  private var position: Double { (timeline?.offset ?? 0) + store.outputPosition }
  private var limit: Double { timeline?.duration ?? store.outputSeekLimit }
  private var displayedPosition: Double { min(scrub.preview ?? position, limit) }

  var body: some View {
    OutputClock(store: store) { progress }
  }

  private var progress: some View {
    let seconds = timeline?.duration ?? store.outputDuration
    let duration = seconds.flatMap(musicTimeText)
    let value = displayedPosition
    let elapsed = musicClockText(value)
    let label = timeline == nil ? "Playback position" : "Album position"
    let scrubber = slider
      .frame(minHeight: AppSize.target)
      .disabled(store.outputBusy)
      .tint(AppColor.tint)
      .accessibilityLabel(label)
      .accessibilityValue(duration.map { elapsed + " of " + $0 } ?? elapsed)
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: seek(position + 10)
        case .decrement: seek(position - 10)
        @unknown default: break
        }
      }
    let elapsedTime = Text(elapsed).accessibilityIdentifier("player-elapsed")
    let remaining = Text(seconds.map { "−" + musicClockText(max(0, $0 - value)) } ?? "—")
      .accessibilityLabel(duration.map { durationLabel + ": " + $0 } ?? "Duration unavailable")
      .accessibilityIdentifier("player-duration")
    return Group {
      if compact {
        HStack(spacing: AppSpacing.compact) {
          elapsedTime.lineLimit(1)
          scrubber.frame(minWidth: AppSize.primaryAction)
          if !typeSize.isAccessibilitySize { remaining.lineLimit(1) }
          if let album { timelineButton(album) }
        }
      } else {
        VStack(spacing: 0) {
          scrubber
          HStack {
            elapsedTime
            Spacer(minLength: 4)
            if let album {
              timelineButton(album)
              Spacer(minLength: 4)
            }
            remaining
          }
          .frame(minHeight: AppSize.target)
        }
      }
    }
    .font(AppType.secondary.weight(.medium).monospacedDigit()).foregroundStyle(AppColor.supporting)
  }

  @ViewBuilder private var slider: some View {
    let value = Binding(
      get: { displayedPosition },
      set: { position in
        guard isCurrent(), !store.outputBusy else { return }
        if let target = scrub.change(to: position) { seek(target) }
      })
    if let timeline {
      PlaybackSlider(
        value: value, limit: timeline.duration, ticks: timeline.ticks,
        onCancel: { scrub = PlaybackScrub() }, onEditingChanged: editingChanged)
    } else {
      Slider(value: value, in: 0...limit, onEditingChanged: editingChanged)
    }
  }

  private var durationLabel: String {
    if timeline != nil { return "Album duration" }
    return store.macSelected ? "Duration" : store.durationAccessibilityLabel
  }

  private func timelineButton(_ album: AlbumTimeline) -> some View {
    let count = album.boundary.range.count
    let number = scrub.preview.flatMap { timeline?.target(at: $0) }.map {
      $0.index - album.boundary.range.lowerBound + 1
    } ?? album.trackNumber
    let track = "Track \(number) of \(count)"
    let title = timeline == nil || scrub.preview != nil ? track : "Album · \(count) tracks"
    return Button {
      guard isCurrent(), scrub.preview == nil else { return }
      albumID = timeline == nil ? album.boundary.id : nil
    } label: {
      HStack(spacing: AppSpacing.detail) {
        Image(systemName: timeline == nil ? "waveform" : "opticaldisc")
        if !compact {
          ViewThatFits(in: .horizontal) {
            Text(title).fixedSize()
            Text(timeline == nil ? "\(number)/\(count)" : "Album")
          }
          Image(systemName: "chevron.up.chevron.down").imageScale(.small)
        }
      }
      .fontWeight(.semibold).frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .selectionHaptic(trigger: albumID)
    .accessibilityLabel(title)
    .accessibilityHint(timeline == nil ? "Scrub the entire album" : "Scrub this song")
    .accessibilityIdentifier("player-timeline-mode")
  }

  private func editingChanged(_ editing: Bool) {
    if editing {
      guard isCurrent(), !store.outputBusy else { return }
      scrub.begin(at: position)
    } else if let target = scrub.end() {
      seek(target)
    }
  }

  private func seek(_ position: Double) {
    guard isCurrent(), !store.outputBusy else { return }
    if let timeline {
      store.seekAlbum(position, in: timeline)
    } else {
      store.seekOutput(position, occurrence: occurrence)
    }
  }
}

private struct PlaybackSlider: UIViewRepresentable {
  @Binding var value: Double
  let limit: Double
  let ticks: ArraySlice<Double>
  var onCancel: () -> Void = {}
  let onEditingChanged: (Bool) -> Void

  func makeUIView(context: Context) -> Control {
    let slider = Control()
    slider.markers.zPosition = 1
    slider.layer.addSublayer(slider.markers)
    slider.addTarget(slider, action: #selector(Control.begin), for: .touchDown)
    slider.addTarget(slider, action: #selector(Control.change), for: .valueChanged)
    slider.addTarget(slider, action: #selector(Control.end), for: [.touchUpInside, .touchUpOutside])
    slider.addTarget(slider, action: #selector(Control.cancel), for: .touchCancel)
    return slider
  }

  func updateUIView(_ slider: Control, context: Context) {
    let tint = AppColor.tint.resolve(in: context.environment)
    let canvas = AppColor.canvas.resolve(in: context.environment)
    if slider.trackTint != tint || slider.canvas != canvas {
      slider.trackTint = tint
      slider.canvas = canvas
      slider.minimumTrackTintColor = UIColor(cgColor: tint.cgColor)
      slider.markers.fillColor = AppColor.tint.mix(with: AppColor.canvas, by: 0.5)
        .resolve(in: context.environment).cgColor
    }
    let direction: UISemanticContentAttribute = context.environment.layoutDirection == .rightToLeft
      ? .forceRightToLeft : .forceLeftToRight
    if slider.semanticContentAttribute != direction
      || slider.input?.limit != limit || slider.input?.ticks != ticks {
      slider.semanticContentAttribute = direction
      slider.maximumValue = Float(limit)
      slider.markers.path = nil
      slider.setNeedsLayout()
    }
    slider.input = self
    slider.isEnabled = context.environment.isEnabled
    if !slider.isTracking, slider.value != Float(value) { slider.value = Float(value) }
  }

  final class Control: UISlider {
    var input: PlaybackSlider?
    var trackTint, canvas: Color.Resolved?
    let markers = CAShapeLayer()

    @objc func begin() { input?.onEditingChanged(true) }
    @objc func change() {
      guard let input else { return }
      input.value = AlbumTimeline.sliderTime(value, ticks: input.ticks)
    }
    @objc func end() { input?.onEditingChanged(false) }
    @objc func cancel() { input?.onCancel() }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard let input, markers.path == nil || markers.frame != bounds else { return }
      markers.frame = bounds
      let track = trackRect(forBounds: bounds)
      func center(_ time: Float) -> CGFloat {
        thumbRect(forBounds: bounds, trackRect: track, value: time).midX
      }
      let start = center(minimumValue)
      let end = center(maximumValue)
      let mirror = (effectiveUserInterfaceLayoutDirection == .rightToLeft) != (start > end)
      var last = start
      let path = CGMutablePath()
      for time in input.ticks {
        let x = center(Float(time))
        guard abs(x - last) > 6, abs(end - x) > 6 else { continue }
        let marker = mirror ? start + end - x : x
        path.addRect(CGRect(x: marker - 1, y: track.midY - 3, width: 2, height: 6))
        last = x
      }
      markers.path = path
    }
  }
}

#if DEBUG
  struct AlbumBoundaryPreview: View {
    @State private var position = 90.0

    var body: some View {
      VStack(spacing: AppSpacing.block) {
        ForEach([10.0, 50.0, 90.0], id: \.self) { time in
          PlaybackSlider(value: .constant(time), limit: 100, ticks: [10, 50, 90], onEditingChanged: { _ in })
            .frame(minHeight: AppSize.target)
        }
        PlaybackSlider(value: $position, limit: 100, ticks: [25, 60, 90], onEditingChanged: { _ in })
          .environment(\.layoutDirection, .rightToLeft)
          .frame(minHeight: AppSize.target)
      }
      .tint(AppColor.tint).padding()
    }
  }

  #Preview("Album scrubber — first, middle, last and RTL boundaries") {
    AlbumBoundaryPreview()
  }
#endif

struct OutputClock<Content: View>: View {
  let store: PlayerStore
  @ViewBuilder let content: () -> Content

  var body: some View {
    if store.macSelected {
      TimelineView(.animation(minimumInterval: 0.5, paused: !store.outputRequested)) { _ in content() }
    } else {
      content()
    }
  }
}
