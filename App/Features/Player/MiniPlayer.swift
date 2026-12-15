import SwiftUI
import UIKit

struct PlaybackInset: ViewModifier {
  let player: MiniPlayer?
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View {
    content.safeAreaInset(edge: .bottom, spacing: 0) {
      ZStack {
        if let player {
          player
            .frame(maxWidth: 520)
            .padding(.horizontal, 14).padding(.bottom, 6)
            .transition(reduced ? .opacity : .offset(y: 24).combined(with: .opacity))
        }
      }.animation(player == nil || reduced ? nil : .smooth(duration: 0.23), value: player != nil)
    }
  }
}

struct MiniPlayer: View {
  let store: PlayerStore
  @Binding var dock: HorizontalEdge?
  let hide: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced

  private var compact: Bool { dock != nil }
  private var sizeAction: String { compact ? "Expand player" : "Minimize player" }
  private var hideTitle: String { store.playbackRequested ? "Pause and hide player" : "Hide player" }

  var body: some View {
    HStack(spacing: 4) {
      Button {
        if compact { dock = nil } else { store.showPlayer = true }
      } label: {
        HStack(spacing: 9) {
          CoverArt(data: store.playbackArtwork, demo: store.isFixture, cornerRadius: 13)
            .frame(width: 40, height: 40)
            .frame(width: 44, height: 44)
          if !compact { metadata.transition(.opacity) }
        }.contentShape(.rect)
      }.buttonStyle(MusicButtonStyle())
        .accessibilityLabel(compact ? "Expand player" : "Open now playing")
        .accessibilityValue(store.current.map { "\($0.track.title), \($0.track.artist)" } ?? "")
        .accessibilityHint(compact ? "Swipe up for Now Playing." : "Swipe sideways to minimize.")

      Button { store.toggle() } label: {
        MusicTransportSymbol(name: store.playbackRequested ? "pause.fill" : "play.fill", size: 16)
          .offset(x: store.playbackRequested ? 0 : 1)
          .frame(width: 44, height: 44)
          .background { MiniProgress(store: store) }
      }.buttonStyle(MusicButtonStyle(radius: 22))
        .accessibilityLabel(store.playbackRequested ? "Pause" : "Play")
        .accessibilityIdentifier("mini-toggle")

      if !compact {
        Button { store.next() } label: {
          MusicTransportSymbol(name: "forward.end.fill", size: 18).frame(width: 44, height: 44)
        }.buttonStyle(MusicButtonStyle(radius: 22))
          .accessibilityLabel("Next track").transition(.opacity)
      }
    }
    .padding(.horizontal, 7).padding(.vertical, 5)
    .modifier(BrowseControlGlass())
    .accessibilityElement(children: .contain).accessibilityIdentifier("mini-player")
    .accessibilityAction(named: Text(sizeAction), resize)
    .accessibilityAction(named: Text(hideTitle), hide)
    .contextMenu {
      Button(sizeAction, systemImage: compact ? "arrow.up.left.and.arrow.down.right"
        : "arrow.down.right.and.arrow.up.left", action: resize)
      if compact {
        Button("Now playing", systemImage: "music.note") { store.showPlayer = true }
        Button("Next track", systemImage: "forward.end.fill") { store.next() }
      }
      Button(hideTitle, systemImage: "chevron.down", action: hide)
    }
    .modifier(PlayerSwipe(store: store, dock: $dock, hide: hide))
    .frame(maxWidth: .infinity, alignment: dock == .trailing ? .trailing : .leading)
    .animation(reduced ? nil : .smooth(duration: 0.27), value: dock)
  }

  private func resize() {
    dock = compact ? nil : .leading
  }

  private var metadata: some View {
    VStack(alignment: .leading, spacing: 2) {
      MusicOverflowText(text: store.current?.track.title ?? "", context: .reading)
        .font(MusicType.primary.weight(.semibold)).accessibilityIdentifier("mini-title")
      MusicOverflowText(
        text: store.phase.preparationMessage ?? store.current?.track.artist ?? "", context: .reading
      ).font(MusicType.secondary).foregroundStyle(.secondary).lineLimit(1)
        .accessibilityIdentifier("mini-artist")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .musicTextMotion(allowed: !store.showPlayer && !store.showQueue)
  }
}

private struct MiniProgress: View {
  let store: PlayerStore

  var body: some View {
    Circle().fill(.primary.opacity(0.08))
      .overlay {
        if let duration = store.playbackDuration, duration > 0 {
          Circle().stroke(.primary.opacity(0.13), lineWidth: 1.5)
          Circle().trim(from: 0, to: min(1, max(0, store.playbackPosition / duration)))
            .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
        }
      }
      .frame(width: 36, height: 36)
      .accessibilityHidden(true)
  }
}

private struct PlayerSwipe: ViewModifier {
  private enum Motion: Equatable {
    case idle, horizontal(CGFloat), vertical(CGFloat), dismissing

    var offset: CGSize {
      switch self {
      case .idle: .zero
      case .horizontal(let distance): CGSize(width: min(24, max(-24, distance * 0.28)), height: 0)
      case .vertical(let distance): CGSize(width: 0, height: min(Self.exitDistance, max(-16, distance)))
      case .dismissing: CGSize(width: 0, height: Self.exitDistance)
      }
    }
    static let exitDistance: CGFloat = 68
  }

  let store: PlayerStore
  @Binding var dock: HorizontalEdge?
  let hide: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction
  @State private var motion = Motion.idle

  func body(content: Content) -> some View {
    content
      .offset(reduced ? .zero : motion.offset)
      .opacity(1 - max(0, motion.offset.height) / Motion.exitDistance)
      .allowsHitTesting(motion != .dismissing)
      .gesture(PlayerPan(update: update))
  }

  private func update(_ pan: UIPanGestureRecognizer) {
    guard motion != .dismissing else { return }
    let shift = pan.translation(in: nil)
    switch pan.state {
    case .began, .changed:
      var transaction = Transaction()
      transaction.isContinuous = true
      withTransaction(transaction) {
        switch motion {
        case .idle: motion = abs(shift.x) > abs(shift.y) ? .horizontal(shift.x) : .vertical(shift.y)
        case .horizontal: motion = .horizontal(shift.x)
        case .vertical: motion = .vertical(shift.y)
        case .dismissing: break
        }
      }
    case .ended:
      let velocity = pan.velocity(in: nil)
      if case .vertical = motion, shift.y > 12, shift.y + velocity.y * 0.08 > 38 {
        dismiss()
        return
      }
      if case .vertical = motion, shift.y < -12, shift.y + velocity.y * 0.08 < -32 {
        store.showPlayer = true
      }
      if case .horizontal = motion, abs(shift.x) > 14 {
        let projected = shift.x + velocity.x * 0.08
        if abs(projected) > 42, shift.x.sign == projected.sign {
          let leading = (shift.x < 0) == (direction == .leftToRight)
          let edge: HorizontalEdge = leading ? .leading : .trailing
          if dock != edge { dock = dock == nil ? edge : nil }
        }
      }
      settle()
    case .cancelled, .failed: settle()
    default: break
    }
  }

  private func settle() {
    withAnimation(reduced ? nil : .smooth(duration: 0.2)) { motion = .idle }
  }

  private func dismiss() {
    let song = store.playerContentRevision
    if store.playbackRequested { store.pause() }
    withAnimation(reduced ? .easeOut(duration: 0.12) : .smooth(duration: 0.18)) {
      motion = .dismissing
    } completion: {
      guard store.playerContentRevision == song, !store.playbackRequested else {
        settle()
        return
      }
      hide()
    }
  }
}

private struct PlayerPan: UIGestureRecognizerRepresentable {
  let update: (UIPanGestureRecognizer) -> Void

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    return pan
  }

  func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
    update(recognizer)
  }
}
