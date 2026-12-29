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

private struct PlaybackOrbit: Shape {
  func path(in rect: CGRect) -> Path {
    let radius = min(rect.width, rect.height) / 2
    let ring = CGRect(x: -radius, y: -radius * 0.38, width: radius * 2, height: radius * 0.76)
    let center = CGAffineTransform(translationX: rect.midX, y: rect.midY)
    var path = Path()
    for index in 0..<3 {
      path.addEllipse(in: ring, transform: center.rotated(by: CGFloat(index) * .pi / 3))
    }
    return path
  }
}

private struct PlaybackWait: View {
  let size: CGFloat
  let animated: Bool
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var turning = false

  var body: some View {
    let diameter = min(AppSymbol.skipSize, size * 0.75)
    if animated {
      let stroke = diameter * (contrast == .increased ? 0.095 : 0.075)
      PlaybackOrbit()
        .stroke(lineWidth: stroke)
        .padding(stroke / 2)
        .frame(width: diameter, height: diameter)
        .rotationEffect(.degrees(turning ? 360 : 0))
        .animation(turning ? .linear(duration: 9).repeatForever(autoreverses: false) : nil, value: turning)
        .onAppear { turning = true }
        .onDisappear { turning = false }
    } else {
      MusicTransportSymbol(name: "hourglass", size: diameter)
    }
  }
}

#if DEBUG
  #Preview("Playback wait — orbit, Next track and Reduce Motion") {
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
