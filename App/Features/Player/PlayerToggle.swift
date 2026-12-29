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

private struct PlaybackRibbon: Shape {
  func path(in rect: CGRect) -> Path {
    var fold = Path()
    fold.move(to: CGPoint(x: -0.84, y: -0.54))
    fold.addCurve(to: CGPoint(x: 0.86, y: -0.51),
      control1: CGPoint(x: -0.46, y: -1.17), control2: CGPoint(x: 0.49, y: -1.15))
    fold.addCurve(to: CGPoint(x: 0.38, y: 0.38),
      control1: CGPoint(x: 0.89, y: -0.13), control2: CGPoint(x: 0.67, y: 0.21))
    fold.addCurve(to: CGPoint(x: 0.18, y: -0.43),
      control1: CGPoint(x: 0.52, y: 0.01), control2: CGPoint(x: 0.43, y: -0.24))
    fold.addCurve(to: CGPoint(x: -0.84, y: -0.54),
      control1: CGPoint(x: -0.1, y: -0.66), control2: CGPoint(x: -0.52, y: -0.68))
    fold.closeSubpath()
    let radius = min(rect.width, rect.height) / 2
    let base = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: radius, y: radius)
    var ribbon = Path()
    for index in 0..<3 {
      ribbon.addPath(fold, transform: base.rotated(by: CGFloat(index) * 2 * .pi / 3))
    }
    return ribbon
  }
}

private struct PlaybackWait: View {
  let size: CGFloat
  let animated: Bool
  @State private var turning = false

  var body: some View {
    PlaybackRibbon()
      .fill()
      .frame(width: size, height: size)
      .rotationEffect(.degrees(turning ? 360 : 0))
      .animation(turning ? .linear(duration: 3.6).repeatForever(autoreverses: false) : nil, value: turning)
      .onChange(of: animated, initial: true) { turning = animated }
      .onDisappear { turning = false }
  }
}

#if DEBUG
  #Preview("Playback wait — folded ribbon, Next track and Reduce Motion") {
    VStack(spacing: 0) {
      ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
        VStack(spacing: AppSpacing.section) {
          ForEach([true, false], id: \.self) { animated in
            HStack(spacing: AppSpacing.section) {
              HStack(spacing: 0) {
                PlaybackWait(size: AppSymbol.transportSize, animated: animated)
                  .frame(width: AppSize.target, height: AppSize.target)
                MusicTransportSymbol(name: "forward.end.fill", size: AppSymbol.skipSize)
                  .frame(width: AppSize.target, height: AppSize.target)
              }
              PlaybackWait(size: AppSymbol.largeTransportSize, animated: animated)
                .foregroundStyle(AppColor.onTint)
                .frame(width: AppSize.primaryAction, height: AppSize.primaryAction)
                .background(AppColor.tint, in: .circle)
              MusicTransportSymbol(name: "forward.end.fill", size: AppSymbol.largeTransportSize)
            }
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themeCanvas()
        .environment(\.colorScheme, scheme)
      }
    }
  }
#endif
