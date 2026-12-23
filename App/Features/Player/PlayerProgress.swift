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
  var preparationMessage: String? {
    switch self {
    case .preparing, .waiting: accessibilityDescription
    case .paused, .playing, .failed: nil
    }
  }
}

struct PlayerProgress: View {
  let store: PlayerStore
  let occurrence: UUID
  let recommendations: AlbumRecommendations
  let isCurrent: () -> Bool
  @State private var albumID: UUID?

  private struct Scope: Hashable {
    let revision: UUID
    let membership: UUID?
  }

  var body: some View {
    let album = AlbumTimeline(store, recommendations: recommendations)
    PlayerSlider(store: store, occurrence: occurrence, isCurrent: isCurrent, album: album, albumID: $albumID)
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
  @State private var scrub = PlaybackScrub()
  @Environment(\.layoutDirection) private var direction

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
    return VStack(spacing: 0) {
      Slider(
        value: Binding(
          get: { displayedPosition },
          set: { position in
            guard isCurrent(), !store.outputBusy else { return }
            if let target = scrub.change(to: position) { seek(target) }
          }), in: 0...limit, onEditingChanged: editingChanged
      )
      .overlay {
        if let timeline { albumDividers(timeline, position: value) }
      }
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
      HStack {
        Text(elapsed).accessibilityIdentifier("player-elapsed")
        Spacer(minLength: 4)
        if !store.macSelected, let status = store.phase.preparationMessage {
          Text(status).textSwap(status).multilineTextAlignment(.center)
            .accessibilityIdentifier("player-preparation-status")
          Spacer(minLength: 4)
        } else if let album {
          timelineButton(album)
          Spacer(minLength: 4)
        }
        Text(seconds.map { "−" + musicClockText(max(0, $0 - value)) } ?? "—").accessibilityLabel(
          duration.map { durationLabel + ": " + $0 } ?? "Duration unavailable"
        ).accessibilityIdentifier("player-duration")
      }
      .font(AppType.secondary.weight(.medium).monospacedDigit()).foregroundStyle(AppColor.supporting)
      .frame(minHeight: AppSize.target)
    }
  }

  private func albumDividers(_ album: AlbumTimeline, position: Double) -> some View {
    Canvas { context, size in
      let scale = size.width / album.duration
      let thumb = position * scale
      var last = 0.0
      var cuts = Path()
      for time in album.ticks {
        let x = time * scale
        guard x - last > 6, size.width - x > 6, abs(x - thumb) > AppSize.target / 2 else { continue }
        let center = direction == .leftToRight ? x : size.width - x
        cuts.addRect(CGRect(x: center - 1.5, y: 0, width: 3, height: size.height))
        last = x
      }
      context.fill(cuts, with: .color(AppColor.canvas))
    }
    .frame(height: 6).allowsHitTesting(false).accessibilityHidden(true)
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
        ViewThatFits(in: .horizontal) {
          Text(title).fixedSize()
          Text(timeline == nil ? "\(number)/\(count)" : "Album")
        }
        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
      }
      .fontWeight(.semibold).frame(minHeight: AppSize.target).contentShape(.rect)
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
