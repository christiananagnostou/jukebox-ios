import SwiftUI

enum AppMotion {
  static let selection = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.12)
  static let feedback = Animation.easeOut(duration: 0.16)
  static let reveal = Animation.easeOut(duration: 0.22)
}

struct SelectionButtonStyle: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduced

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0), in: .capsule)
      .scaleEffect(configuration.isPressed && !reduced ? 0.97 : 1)
      .animation(reduced || configuration.isPressed ? nil : AppMotion.selection, value: configuration.isPressed)
      .contentShape(.rect)
      .hoverEffect(.highlight)
  }
}

extension EnvironmentValues {
  @Entry var selectionHapticsEnabled = false
}

private struct SelectionHaptic<Trigger: Equatable>: ViewModifier {
  @Environment(\.selectionHapticsEnabled) private var enabled
  let trigger: Trigger

  func body(content: Content) -> some View {
    content.sensoryFeedback(.selection, trigger: trigger) { _, _ in enabled }
  }
}

struct FeedbackTransition<Value: Equatable>: ViewModifier {
  let transition: ContentTransition
  let value: Value
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View {
    content
      .contentTransition(reduced ? .identity : transition)
      .animation(reduced ? nil : AppMotion.feedback, value: value)
  }
}

private struct ContentArrival: ViewModifier {
  enum Stage { case empty, placeholder, content }
  let stage: Stage
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var initialStage = Stage.empty

  func body(content: Content) -> some View {
    let reveal = initialStage == .placeholder && stage == .content && !reduced
    content
      .opacity(reveal ? 0.35 : 1)
      .onChange(of: stage, initial: true) { _, next in
        guard initialStage != .content else { return }
        withAnimation(reveal ? AppMotion.reveal : nil) { initialStage = next }
      }
  }
}

extension View {
  func removalSwipeStyle() -> some View {
    buttonStyle(.automatic).tint(AppColor.destructiveAction)
  }

  func selectionHaptic(trigger: some Equatable) -> some View {
    modifier(SelectionHaptic(trigger: trigger))
  }

  func revealAfterLoading(waiting: Bool, populated: Bool) -> some View {
    modifier(ContentArrival(stage: waiting ? .placeholder : populated ? .content : .empty))
  }

  func textSwap(_ value: some Equatable) -> some View {
    modifier(FeedbackTransition(transition: .opacity, value: value))
  }

  func symbolSwap(_ value: some Equatable) -> some View {
    modifier(
      FeedbackTransition(transition: .symbolEffect(.replace, options: .speed(2)), value: value))
  }

  func changingCount(_ count: Int) -> some View {
    monospacedDigit().modifier(
      FeedbackTransition(transition: .numericText(value: Double(count)), value: count))
  }
}
