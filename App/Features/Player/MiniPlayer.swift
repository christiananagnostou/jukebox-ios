import SwiftUI

struct PlaybackInset<Player: View>: ViewModifier {
  let player: Player?
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var playerTop: CGFloat?

  func body(content: Content) -> some View {
    content.environment(\.pageFooterTop, player == nil ? nil : playerTop)
      .pageBar(.bottom) {
        ZStack {
          if let player {
            player
              .transition(reduced ? .opacity : .offset(y: AppSpacing.section).combined(with: .opacity))
          }
        }.animation(player == nil || reduced ? nil : AppMotion.presentation, value: player != nil)
          .onGeometryChange(for: CGFloat?.self) { slot in
            slot.size.height > 0 ? slot.frame(in: .global).minY : nil
          } action: { playerTop = $0 }
      }
  }
}

struct MiniPlayer: View {
  let store: PlayerStore
  @Binding var compact: Bool
  let hide: () -> Void
  var present: ((Namespace.ID) -> Void)? = nil
  var menu = BarMenu()
  var shellSource: Namespace.ID?
  @Namespace private var localSource
  private var source: Namespace.ID { shellSource ?? localSource }
  @Environment(\.accessibilityReduceMotion) private var reduced

  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @ScaledMetric(relativeTo: .body) private var textHeight = AppBar.textHeight
  var drag: Binding<CGFloat> = .constant(0)
  var edgeOffset: Binding<CGFloat> = .constant(0)

  var coverSpace: Namespace.ID?
  var expandedWidth: CGFloat?
  var horizontalInset = AppBar.inset

  func following(
    _ distance: Binding<CGFloat>, edgeOffset: Binding<CGFloat>, width: CGFloat, cell: CGFloat, coverSpace: Namespace.ID?
  ) -> Self {
    var player = self
    player.coverSpace = coverSpace
    player.drag = distance
    player.edgeOffset = edgeOffset
    player.expandedWidth = width
    player.horizontalInset = min(AppSpacing.compact, max(0, (cell - 2 * AppSize.target) / 2))
    return player
  }

  var body: some View {
    controls
      .matchedTransitionSource(id: "now-playing", in: source)
  }

  var standalone: some View {
    frame(maxWidth: compact ? AppBar.standaloneDock : AppBar.standaloneMax)
      .frame(maxWidth: AppBar.standaloneMax, alignment: .trailing)
      .padding(.horizontal, AppSpacing.edge).padding(.bottom, AppSpacing.inset)
  }

  private var artwork: some View {
    Group {
      if let coverSpace {
        MiniCover(store: store).equatable().clipShape(.circle)
          .matchedGeometryEffect(id: "mini-cover", in: coverSpace)
      } else {
        MiniCover(store: store).equatable().clipShape(.circle)
      }
    }
      .frame(width: AppBar.cover, height: AppBar.cover)
      .frame(width: AppSize.target, height: AppSize.target)
    .overlay { OutputClock(store: store) { MiniProgress(store: store) } }
    .overlay(alignment: .bottomTrailing) {
      if compact && store.macSelected {
        Image(systemName: "laptopcomputer").font(.caption2.bold()).padding(AppSpacing.hair)
          .background(.regularMaterial, in: .circle)
      }
    }
    .contentShape(.rect)
  }

  private func dismissActions() {
    if menu.active == .player { menu.dismiss() }
  }

  private func openPlayer() {
    dismissActions()
    if let present { present(source) }
    else { store.showPlayer = true }
  }

  private func choose(_ action: BarChoice) {
    guard menu.active == .player, store.outputEntry != nil else { return }
    menu.dismiss()
    switch action {
    case .nowPlaying: openPlayer()
    case .next where !store.outputBusy: store.advanceOutput(forward: true)
    case .hide: hide()
    default: break
    }
  }

  func actionMenu(size: CGSize, clearance: CGFloat) -> some View {
    PressMenuPanel(menu: menu, anchor: .player, title: "Player actions",
      size: size, clearance: clearance, edge: store.isOffline ? .trailing : .leading) {
      action(.nowPlaying, "Now playing", "music.note")
      action(.next, "Next track", "forward.end").disabled(store.outputBusy)
      action(.hide, "Hide player", "eye.slash")
    }
  }

  private func action(_ choice: BarChoice, _ title: String, _ symbol: String) -> some View {
    Button { choose(choice) } label: {
      PressMenuLabel(menu: menu, anchor: .player, choice: choice, title: title, symbol: symbol)
    }
    .accessibilityLabel(title)
    .accessibilityIdentifier("player-action-" + symbol)
  }

  private func playerButton<Label: View>(
    action: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label
  ) -> some View {
    MenuPress(menu: menu, anchor: .player, perform: choose, action: action, label: label)
  }

  private var controls: some View {
    let compact = self.compact
    return HStack(spacing: 0) {
      playerButton(action: openPlayer) {
        let cover = artwork.frame(minWidth: AppSize.target, maxWidth: .infinity, alignment: .leading)
        PlayerLiftReader(compact: compact, drag: drag) { lift in
          cover.frame(height: AppSize.target + max(0, textHeight - AppSize.target) * lift.span)
        }
      }
      .modifier(PlayerSwipe(enabled: compact && menu.active != .player, compact: compact,
          drag: drag, edgeOffset: edgeOffset, settle: settle, openPlayer: openPlayer))
      .accessibilityLabel("Open now playing")
      .accessibilityValue(playbackDescription)
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: settle(to: false)
        case .decrement: settle(to: true)
        @unknown default: break
        }
      }
      .accessibilityAction(named: "Hide player", hide)
      .overlay(alignment: .leading) {
        PlayerLiftReader(compact: compact, drag: drag) { lift in
          if !compact || lift.span > 0 {
            MiniMetadata(store: store)
              .frame(width: expandedWidth.map { max(1, $0 - AppBar.metadataInset) }, alignment: .leading)
              .padding(.leading, AppSize.target + AppSpacing.compact)
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
              .clipped()
              .opacity(lift.detailOpacity)
              .allowsHitTesting(false)
              .accessibilityHidden(compact || voiceOver)
          }
        }
      }

      PlayerToggle(store: store) { icon in
        playerButton { dismissActions(); store.toggleOutput() } label: {
          icon.frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .highPriorityGesture(DragGesture(minimumDistance: 6).onEnded { _ in }, isEnabled: compact)
        .accessibilityLabel(toggleLabel)
        .disabled(store.outputBusy).accessibilityIdentifier("mini-toggle")
      }

      let next = playerButton { dismissActions(); store.advanceOutput(forward: true) } label: {
        MusicTransportSymbol(name: "forward.end.fill", size: AppSymbol.skipSize)
          .foregroundStyle(AppColor.foreground)
          .frame(width: AppSize.target, height: AppSize.target)
      }
      .disabled(compact || store.outputBusy).accessibilityLabel("Next track")
      PlayerLiftReader(compact: compact, drag: drag) { lift in
        if !compact || lift.span > 0 {
          next.frame(width: AppSize.target * lift.span, alignment: .trailing)
            .opacity(lift.detailOpacity)
            .accessibilityHidden(compact || lift.span < 1).allowsHitTesting(!compact && lift.span == 1)
            .transition(.identity)
        }
      }
    }
    .padding(.horizontal, horizontalInset)
    .padding(.vertical, AppBar.inset)
    .contentShape(.capsule)
    .accessibilityElement(children: .contain).accessibilityIdentifier("mini-player")
    .contentShape(.accessibility, Capsule())
    .controlGlass(in: Capsule())
    .geometryGroup()
    .accessibilityAction(named: "Player actions") { menu.show(.player) }
    .modifier(PlayerSwipe(enabled: !compact && menu.active != .player, compact: compact,
          drag: drag, edgeOffset: edgeOffset, settle: settle, openPlayer: openPlayer))
  }

  private var playbackDescription: String {
    guard let item = store.outputEntry else { return "" }
    let track = "\(item.track.title), \(item.track.artist)"
    return store.macSelected ? "\(store.outputName), \(track)" : track
  }

  private var toggleLabel: Text {
    if store.macSelected {
      return store.outputRequested ? Text("Pause on \(store.outputName)") : Text("Play on \(store.outputName)")
    }
    return store.outputRequested ? Text("Pause") : Text("Play")
  }

  private func settle(to docked: Bool) {
    if compact != docked { dismissActions() }
    let animation = edgeOffset.wrappedValue == 0 ? AppMotion.settle : AppMotion.edgeReturn
    withAnimation(reduced ? nil : animation) {
      drag.wrappedValue = 0
      edgeOffset.wrappedValue = 0
      compact = docked
    }
  }
}

private struct MiniMetadata: View {
  let store: PlayerStore

  var body: some View {
    let entry = store.outputEntry
    let title = entry?.track.title ?? ""
    let artist = entry?.track.artist ?? ""
    let subtitle = store.macSelected
      ? [store.outputName, artist].filter { !$0.isEmpty }.joined(separator: " · ")
      : artist
    VStack(alignment: .leading, spacing: AppSpacing.hair) {
      MusicOverflowText(text: title, context: .reading).textSwap(title)
        .font(AppType.primary.weight(.semibold)).accessibilityIdentifier("mini-title")
      MusicOverflowText(text: subtitle, context: .reading).textSwap(subtitle)
        .font(AppType.secondary).foregroundStyle(.secondary).lineLimit(1)
        .accessibilityIdentifier("mini-artist")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct MiniCover: View, Equatable {
  let store: PlayerStore

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.store === rhs.store
  }

  var body: some View {
    if store.macSelected, let entry = store.outputEntry {
      CatalogCover(store: store, item: entry.track,
        origin: store.playbackOrigin(library: entry.libraryID), cornerRadius: 0)
    } else {
      CoverArt(data: store.playbackArtwork, demo: store.isFixture, cornerRadius: 0)
    }
  }
}

private struct MiniProgress: View {
  let store: PlayerStore

  var body: some View {
    Circle().stroke(AppColor.progressTrack, lineWidth: 1.5)
      .overlay {
        if let duration = store.outputDuration, duration > 0 {
          Circle().trim(from: 0, to: min(1, max(0, store.outputPosition / duration)))
            .stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
        }
      }
      .frame(width: AppBar.progress, height: AppBar.progress)
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

private struct PlayerSwipe: ViewModifier {
  let enabled: Bool
  let compact: Bool
  @Binding var drag: CGFloat
  @Binding var edgeOffset: CGFloat
  let settle: (Bool) -> Void
  let openPlayer: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @GestureState private var lastMovement: Date?

  func body(content: Content) -> some View {
    content.highPriorityGesture(
      DragGesture(minimumDistance: AppMenu.slop + 1, coordinateSpace: .global)
        .updating($lastMovement) { value, time, _ in time = value.time }
        .onChanged { value in
          guard !reduced, drag != 0 || edgeOffset != 0 ||
            abs(value.translation.height) > abs(value.translation.width) * AppBar.dragBias else { return }
          let lift = PlayerLift(compact: compact, drag: value.translation.height)
          let progress = lift.translation - (compact ? PlayerLift.travel : 0)
          if drag != progress { drag = progress }
          if edgeOffset != lift.resistance { edgeOffset = lift.resistance }
        }
        .onEnded { value in
          let distance = value.translation.height
          let paused = lastMovement.map { value.time.timeIntervalSince($0) > AppBar.pause } ?? true
          let velocity = value.velocity.height
          let projected = paused || abs(velocity) < AppBar.flickVelocity ? distance : distance + velocity * AppBar.lookahead
          guard abs(distance) >= AppBar.minimumDrag, abs(distance) > abs(value.translation.width) * AppBar.dragBias else {
            return settle(compact)
          }
          let progress = compact ? -projected : projected
          if progress >= PlayerLift.travel / 2 {
            settle(!compact)
          } else {
            settle(compact)
            if !compact && distance < -AppBar.minimumDrag && projected < -AppBar.openDistance { openPlayer() }
          }
        }, isEnabled: enabled)
      .onChange(of: lastMovement != nil) {
        if lastMovement == nil && (drag != 0 || edgeOffset != 0) { settle(compact) }
      }
  }
}

struct NowPlayingTransition: ViewModifier {
  let source: Namespace.ID?
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.horizontalSizeClass) private var size

  func body(content: Content) -> some View {
    if let source, !reduced, size == .compact {
      content.navigationTransition(.zoom(sourceID: "now-playing", in: source))
    } else {
      content
    }
  }
}
