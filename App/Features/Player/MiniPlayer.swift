import SwiftUI

extension EnvironmentValues {
  @Entry var miniPlayerTop: CGFloat? = nil
}

struct PlaybackInset: ViewModifier {
  let player: MiniPlayer?
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var playerTop: CGFloat?

  func body(content: Content) -> some View {
    content.environment(\.miniPlayerTop, player == nil ? nil : playerTop)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        ZStack {
          if let player {
            player
              .frame(maxWidth: 520)
              .padding(.horizontal, 14).padding(.bottom, 6)
              .transition(reduced ? .opacity : .offset(y: 24).combined(with: .opacity))
          }
        }.animation(player == nil || reduced ? nil : .smooth(duration: 0.23), value: player != nil)
          .onGeometryChange(for: CGFloat?.self) { slot in
            slot.size.height > 0 ? slot.frame(in: .global).minY : nil
          } action: { playerTop = $0 }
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
  private var hideTitle: String { store.outputRequested ? "Pause and hide player" : "Hide player" }
  private var detailTransition: AnyTransition {
    guard !reduced else { return .identity }
    return .asymmetric(
      insertion: .opacity.animation(.easeIn(duration: 0.11).delay(0.14)),
      removal: .opacity.animation(.easeOut(duration: 0.07)))
  }

  var body: some View {
    PlayerSlot(edge: dock) {
      controls
    }
  }

  private var controls: some View {
    HStack(spacing: PlayerSlot.spacing) {
      Button {
        if compact { resize() } else { store.showPlayer = true }
      } label: {
        HStack(spacing: 9) {
          Group {
            if store.macSelected, let entry = store.outputEntry {
              CatalogCover(store: store, item: entry.track,
                origin: store.playbackOrigin(library: entry.libraryID), cornerRadius: 13)
            } else {
              CoverArt(data: store.playbackArtwork, demo: store.isFixture, cornerRadius: 13)
            }
          }
            .frame(width: 40, height: 40)
            .frame(width: PlayerSlot.target, height: PlayerSlot.target)
          if !compact { metadata.transition(detailTransition) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped().contentShape(.rect)
      }.buttonStyle(MusicButtonStyle())
        .accessibilityLabel(compact ? "Expand player" : "Open now playing")
        .accessibilityValue(store.outputEntry.map { "\($0.track.title), \($0.track.artist)" } ?? "")
        .accessibilityHint(compact ? "Swipe up for Now Playing." : "Swipe sideways to minimize.")

      Button { store.toggleOutput() } label: {
        MusicTransportSymbol(name: store.outputRequested ? "pause.fill" : "play.fill", size: 16)
          .offset(x: store.outputRequested ? 0 : 1)
          .frame(width: PlayerSlot.target, height: PlayerSlot.target)
          .background { OutputClock(store: store) { MiniProgress(store: store) } }
      }.buttonStyle(MusicButtonStyle(radius: 22))
        .accessibilityLabel(store.outputRequested ? "Pause" : "Play")
        .disabled(store.outputBusy).accessibilityIdentifier("mini-toggle")

      if !compact {
        Button { store.advanceOutput(forward: true) } label: {
          MusicTransportSymbol(name: "forward.end.fill", size: 18)
            .frame(width: PlayerSlot.target, height: PlayerSlot.target)
        }.buttonStyle(MusicButtonStyle(radius: 22))
          .disabled(store.outputBusy).accessibilityLabel("Next track").transition(detailTransition)
      }
    }
    .padding(.horizontal, PlayerSlot.margin).padding(.vertical, 5)
    .clipShape(.capsule)
    .modifier(BrowseControlGlass())
    .accessibilityElement(children: .contain).accessibilityIdentifier("mini-player")
    .contentShape(.accessibility, Capsule())
    .accessibilityAction(named: Text(sizeAction), resize)
    .accessibilityAction(named: Text(hideTitle), requestHide)
    .geometryGroup()
    .contextMenu {
      Button(sizeAction, systemImage: compact ? "arrow.up.left.and.arrow.down.right"
        : "arrow.down.right.and.arrow.up.left", action: resize)
      if compact {
        Button("Now playing", systemImage: "music.note") { store.showPlayer = true }
        Button("Next track", systemImage: "forward.end.fill") { store.advanceOutput(forward: true) }
          .disabled(store.outputBusy)
      }
      Button(hideTitle, systemImage: "chevron.down", action: requestHide)
        .disabled(store.outputBusy)
    }
    .modifier(PlayerSwipe(store: store, dock: $dock, hide: hide))
  }

  private func requestHide() {
    store.pauseOutputForHiding { if $0 != nil { hide() } }
  }

  private func resize() {
    withAnimation(reduced ? nil : .smooth(duration: 0.27)) {
      dock = compact ? nil : .leading
    }
  }

  private var metadata: some View {
    let title = store.outputEntry?.track.title ?? ""
    let artist = store.outputEntry?.track.artist ?? ""
    let subtitle = store.macSelected
      ? [store.outputName, artist].filter { !$0.isEmpty }.joined(separator: " · ")
      : store.phase.preparationMessage ?? artist
    return VStack(alignment: .leading, spacing: 2) {
      MusicOverflowText(text: title, context: .reading).textSwap(title)
        .font(MusicType.primary.weight(.semibold)).accessibilityIdentifier("mini-title")
      MusicOverflowText(text: subtitle, context: .reading).textSwap(subtitle)
        .font(MusicType.secondary).foregroundStyle(.secondary).lineLimit(1)
        .accessibilityIdentifier("mini-artist")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct PlayerSlot: Layout {
  static let target: CGFloat = 44
  static let spacing: CGFloat = 4
  static let margin: CGFloat = 7
  var animatableData: CGFloat

  init(edge: HorizontalEdge?) {
    animatableData = switch edge {
    case .leading: -1
    case .trailing: 1
    case nil: 0
    }
  }

  private func inset(for width: CGFloat) -> CGFloat {
    let compactWidth = 2 * Self.target + Self.spacing + 2 * Self.margin
    return max(0, width - compactWidth) * animatableData
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let width = proposal.width, width.isFinite else { return subviews[0].sizeThatFits(proposal) }
    let player = ProposedViewSize(width: width - abs(inset(for: width)), height: proposal.height)
    return CGSize(width: width, height: subviews[0].sizeThatFits(player).height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let inset = inset(for: bounds.width)
    subviews[0].place(
      at: CGPoint(x: bounds.minX + max(0, inset), y: bounds.minY),
      proposal: ProposedViewSize(width: bounds.width - abs(inset), height: bounds.height))
  }
}

private struct MiniProgress: View {
  let store: PlayerStore

  var body: some View {
    Circle().fill(.primary.opacity(0.08))
      .overlay {
        if let duration = store.outputDuration, duration > 0 {
          Circle().stroke(.primary.opacity(0.13), lineWidth: 1.5)
          Circle().trim(from: 0, to: min(1, max(0, store.outputPosition / duration)))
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
    case idle, horizontal(CGFloat), vertical(CGFloat), opening, pausing, dismissing

    static let exitDistance: CGFloat = 68

    var finishing: Bool {
      switch self {
      case .pausing, .dismissing: true
      default: false
      }
    }

    var offset: CGSize {
      switch self {
      case .idle, .opening, .pausing: .zero
      case .horizontal(let distance): CGSize(width: min(12, max(-12, distance * 0.16)), height: 0)
      case .vertical(let distance): CGSize(width: 0, height: min(Self.exitDistance, max(0, distance)))
      case .dismissing: CGSize(width: 0, height: Self.exitDistance)
      }
    }

    func tracking(_ shift: CGSize) -> Motion {
      switch self {
      case .idle: abs(shift.width) > abs(shift.height) ? .horizontal(shift.width) : .vertical(shift.height)
      case .horizontal: .horizontal(shift.width)
      case .vertical: .vertical(shift.height)
      case .opening, .pausing, .dismissing: self
      }
    }
  }

  let store: PlayerStore
  @Binding var dock: HorizontalEdge?
  let hide: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction
  @GestureState private var touching = false
  @State private var motion = Motion.idle

  func body(content: Content) -> some View {
    content
      .offset(reduced ? .zero : motion.offset)
      .opacity(1 - max(0, motion.offset.height) / Motion.exitDistance)
      .allowsHitTesting(!motion.finishing)
      .highPriorityGesture(
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
          .updating($touching) { _, active, _ in active = true }
          .onChanged { value in
            let next = motion.tracking(value.translation)
            if case .vertical(let distance) = next, distance <= -24 {
              motion = .opening
              store.showPlayer = true
            } else if motion != next {
              motion = next
            }
          }
          .onEnded(release))
      .onChange(of: touching) { _, active in
        if !active && !motion.finishing && motion != .idle { settle() }
      }
  }

  private func release(_ value: DragGesture.Value) {
    switch motion.tracking(value.translation) {
    case .horizontal(let distance):
      let projected = distance + value.velocity.width * 0.08
      if abs(distance) > 14, abs(projected) > 42, distance.sign == projected.sign {
        let leading = (distance < 0) == (direction == .leftToRight)
        let edge: HorizontalEdge = leading ? .leading : .trailing
        if dock != edge {
          withAnimation(reduced ? nil : .smooth(duration: 0.27)) {
            motion = .idle
            dock = dock == nil ? edge : nil
          }
          return
        }
      }
    case .vertical(let distance):
      let projected = distance + value.velocity.height * 0.08
      if distance > 12 && projected > 38 {
        dismiss()
        return
      }
      if distance < -12 && projected < -32 { store.showPlayer = true }
    case .idle, .pausing, .dismissing: return
    case .opening: break
    }
    settle()
  }

  private func settle() {
    withAnimation(reduced ? nil : .smooth(duration: 0.2)) { motion = .idle }
  }

  private func dismiss() {
    if store.macSelected && store.outputRequested {
      withAnimation(reduced ? nil : .smooth(duration: 0.2)) { motion = .pausing }
    }
    store.pauseOutputForHiding { occurrence in
      guard let occurrence else { return settle() }
      withAnimation(reduced ? .easeOut(duration: 0.12) : .smooth(duration: 0.18)) {
        motion = .dismissing
      } completion: {
        guard store.outputEntry?.id == occurrence, !store.outputRequested else { return settle() }
        hide()
      }
    }
  }
}
