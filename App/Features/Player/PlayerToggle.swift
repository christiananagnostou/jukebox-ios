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
    fold.move(to: CGPoint(x: -0.07, y: -0.998))
    fold.addCurve(to: CGPoint(x: 1, y: 0),
      control1: CGPoint(x: 0.509, y: -1.038), control2: CGPoint(x: 1, y: -0.58))
    fold.addCurve(to: CGPoint(x: -0.043, y: 0.347),
      control1: CGPoint(x: 0.87, y: 0.47), control2: CGPoint(x: 0.30, y: 0.484))
    fold.addCurve(to: CGPoint(x: 0.35, y: 0.018),
      control1: CGPoint(x: 0.159, y: 0.372), control2: CGPoint(x: 0.339, y: 0.221))
    fold.addCurve(to: CGPoint(x: -0.07, y: -0.998),
      control1: CGPoint(x: 0.462, y: -0.333), control2: CGPoint(x: 0.408, y: -0.901))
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
