import SwiftUI

struct PlayerToggle<Control: View>: View {
  let store: PlayerStore
  var size = AppSymbol.transportSize
  var ink = AppColor.foreground
  @ViewBuilder let control: (PlayerToggleIcon) -> Control
  @State private var sampledAt = ContinuousClock.now

  var body: some View {
    let deadline = store.macSelected ? nil : store.playbackWaitStarted?.advanced(by: .milliseconds(500))
    let buffering = deadline.map { $0 <= sampledAt } ?? false
    control(PlayerToggleIcon(requested: store.outputRequested, buffering: buffering, size: size, ink: ink))
      .accessibilityValue(buffering ? "Buffering" : "")
      .task(id: deadline) {
        guard let deadline, !buffering else { return }
        do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
        guard !Task.isCancelled else { return }
        sampledAt = .now
      }
  }
}

struct PlayerToggleIcon: View {
  let requested: Bool
  let buffering: Bool
  let size: CGFloat
  let ink: Color
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.scenePhase) private var scene

  var body: some View {
    Group {
      if buffering {
        PlaybackWait(size: size, animated: !reduced && scene == .active)
      } else {
        MusicTransportSymbol(name: requested ? "pause.fill" : "play.fill", size: size)
          .offset(x: requested ? 0 : 1)
      }
    }
    .frame(width: size, height: size)
    .foregroundStyle(ink)
    .accessibilityHidden(true)
  }
}

private struct PlaybackWait: View {
  let size: CGFloat
  let animated: Bool
  @State private var pulsing = false

  var body: some View {
    if animated {
      HStack(spacing: size / 10) {
        ForEach(0..<3) { index in
          Circle()
            .frame(width: size / 4, height: size / 4)
            .scaleEffect(pulsing ? 1 : 0.68)
            .opacity(pulsing ? 1 : 0.54)
            .animation(.easeInOut(duration: 0.55).repeatForever().delay(Double(index) * 0.15), value: pulsing)
        }
      }
      .onAppear { pulsing = true }
      .onDisappear { pulsing = false }
    } else {
      MusicTransportSymbol(name: "hourglass", size: size)
    }
  }
}

#if DEBUG
  #Preview("Playback wait — both button sizes and Reduce Motion") {
    VStack(spacing: AppSpacing.section) {
      ForEach([true, false], id: \.self) { animated in
        HStack(spacing: AppSpacing.section) {
          PlaybackWait(size: AppSymbol.transportSize, animated: animated)
            .foregroundStyle(AppColor.foreground)
          PlaybackWait(size: AppSymbol.largeTransportSize, animated: animated)
            .foregroundStyle(AppColor.onTint)
            .frame(width: AppSize.primaryAction, height: AppSize.primaryAction)
            .background(AppColor.tint, in: .circle)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .themeCanvas()
  }
#endif
