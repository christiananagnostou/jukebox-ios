import SwiftUI
import UIKit

@MainActor @Observable final class PressMenu<Anchor: Equatable, Choice: Hashable> {
  private(set) var active: Anchor?
  private(set) var highlight: Choice?
  @ObservationIgnored private var pendingSelection: Task<Void, Never>?
  @ObservationIgnored private var viewport = CGRect.null
  @ObservationIgnored private var rows: [Choice: CGRect] = [:]

  func show(_ anchor: Anchor?) {
    cancelSelection()
    if active != anchor {
      rows.removeAll(keepingCapacity: true)
      viewport = .null
    }
    highlight = nil
    active = anchor
  }

  func dismiss() { show(nil) }

  func cancelSelection() {
    pendingSelection?.cancel()
    pendingSelection = nil
  }

  func dismiss(reduced: Bool, then select: @escaping @MainActor () -> Void) {
    let duration = reduced ? AppMotion.reducedDuration : AppMotion.menuCloseDuration
    withAnimation(reduced ? AppMotion.reduced : AppMotion.menuClose) { dismiss() }
    pendingSelection = Task {
      do { try await Task.sleep(for: .seconds(duration)) } catch { return }
      guard !Task.isCancelled else { return }
      pendingSelection = nil
      select()
    }
  }

  func limit(to frame: CGRect, for anchor: Anchor) {
    if active == anchor { viewport = frame }
  }

  func register(_ choice: Choice, frame: CGRect, for anchor: Anchor) {
    if active == anchor { rows[choice] = frame }
  }

  func track(_ point: CGPoint, distance: CGFloat, from anchor: Anchor) {
    guard active == anchor else { return }
    let sliding = distance > AppMenu.slop && viewport.contains(point)
    let hovered = sliding ? rows.first { $0.value.contains(point) }?.key : nil
    if highlight != hovered { highlight = hovered }
  }
}

struct MenuPress<Anchor: Equatable, Choice: Hashable, Label: View>: View {
  let menu: PressMenu<Anchor, Choice>
  let anchor: Anchor
  let perform: (Choice) -> Void
  let action: () -> Void
  @ViewBuilder let label: () -> Label
  @Environment(\.selectionHapticsEnabled) private var haptics

  var body: some View {
    label()
      .accessibilityHidden(true)
      .allowsHitTesting(false)
      .overlay {
        PressTarget(haptics: haptics, tap: action) { state, point, distance in
          switch state {
          case .began:
            menu.show(anchor)
          case .changed, .ended:
            guard menu.active == anchor else { return }
            menu.track(point, distance: distance, from: anchor)
            if state == .ended {
              if let choice = menu.highlight { perform(choice) }
              else if distance > AppSize.target / 2 { menu.dismiss() }
            }
          case .cancelled:
            if menu.active == anchor { menu.dismiss() }
          default: break
          }
        }
      }
  }
}

private struct PressTarget: UIViewRepresentable {
  let haptics: Bool
  let tap: () -> Void
  let hold: (UIGestureRecognizer.State, CGPoint, CGFloat) -> Void

  @MainActor final class Coordinator: NSObject {
    var owner: PressTarget
    var feedback: UIImpactFeedbackGenerator?
    private var origin: CGPoint?

    init(_ owner: PressTarget) { self.owner = owner }

    @objc func prepare(_ button: UIButton) {
      guard owner.haptics else { return }
      if feedback == nil { feedback = UIImpactFeedbackGenerator(style: .medium, view: button) }
      feedback?.prepare()
    }

    @objc func tapped() { owner.tap() }

    @objc func held(_ gesture: UILongPressGestureRecognizer) {
      let point = gesture.location(in: gesture.view?.window)
      if gesture.state == .began {
        origin = point
        if owner.haptics { feedback?.impactOccurred(intensity: AppMenu.impact) }
      }
      guard let origin else { return }
      owner.hold(gesture.state, point, hypot(point.x - origin.x, point.y - origin.y))
      if gesture.state != .began && gesture.state != .changed { self.origin = nil }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIButton {
    let button = UIButton(type: .custom)
    button.isAccessibilityElement = true
    let coordinator = context.coordinator
    button.addTarget(coordinator, action: #selector(Coordinator.prepare(_:)), for: .touchDown)
    button.addTarget(coordinator, action: #selector(Coordinator.tapped), for: .primaryActionTriggered)
    let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.held))
    hold.minimumPressDuration = AppMenu.hold
    hold.allowableMovement = AppMenu.slop
    hold.cancelsTouchesInView = true
    button.addGestureRecognizer(hold)
    return button
  }

  func updateUIView(_ button: UIButton, context: Context) {
    context.coordinator.owner = self
    if button.isEnabled != context.environment.isEnabled { button.isEnabled = context.environment.isEnabled }
    if !haptics { context.coordinator.feedback = nil }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }
}

struct PressMenuPanel<Anchor: Equatable, Choice: Hashable, Content: View>: View {
  let menu: PressMenu<Anchor, Choice>
  let anchor: Anchor
  let title: String
  let size: CGSize
  let clearance: CGFloat
  let edge: HorizontalEdge
  @ViewBuilder let content: () -> Content
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.selectionHapticsEnabled) private var haptics
  @Environment(\.layoutDirection) private var direction
  @ScaledMetric(relativeTo: .body) private var menuWidth = AppMenu.width

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: AppRadius.menu, style: .continuous)
    let width = min(max(0, size.width - 2 * AppSpacing.block), max(AppMenu.width, min(AppMenu.maxWidth, menuWidth)))
    let height = max(2 * AppMenu.row, size.height - clearance - AppSpacing.section)
    let presented = menu.active == anchor
    ZStack(alignment: .bottom) {
      Color.clear.frame(width: width, height: clearance).allowsHitTesting(false).accessibilityHidden(true)
      if presented {
        ViewThatFits(in: .vertical) {
          rows.fixedSize(horizontal: false, vertical: true)
          ScrollView { rows }.frame(height: height)
        }
        .frame(width: width)
        .frame(maxHeight: height, alignment: .bottom)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
          menu.limit(to: $0, for: anchor)
        }
        .clipShape(shape)
        .controlGlass(in: shape)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAction(.escape, menu.dismiss)
        .padding(.bottom, clearance)
        .transition(transition)
      }
    }
    .animation(reduced ? AppMotion.reduced : presented ? AppMotion.menuOpen : AppMotion.menuClose,
      value: presented)
    .sensoryFeedback(.selection, trigger: menu.highlight) { _, next in
      haptics && next != nil && menu.active == anchor
    }
  }

  private var transition: AnyTransition {
    guard !reduced else { return .opacity }
    let left = (edge == .leading) == (direction == .leftToRight)
    return .scale(scale: AppMenu.closedScale, anchor: UnitPoint(x: left ? 0 : 1, y: 1))
      .combined(with: .offset(x: left ? -AppSpacing.compact : AppSpacing.compact, y: AppSpacing.section))
      .combined(with: .opacity)
  }

  private var rows: some View {
    VStack(spacing: 0, content: content)
      .padding(AppSpacing.compact)
      .buttonStyle(.plain)
      .foregroundStyle(.primary)
  }
}

struct PressMenuLabel<Anchor: Equatable, Choice: Hashable>: View {
  let menu: PressMenu<Anchor, Choice>
  let anchor: Anchor
  let choice: Choice
  let title: String
  let symbol: String
  var selected = false
  @Environment(\.isEnabled) private var enabled
  @ScaledMetric(relativeTo: .body) private var height = AppMenu.row

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      Image(systemName: symbol).font(AppSymbol.toolbar).frame(width: max(AppMenu.icon, height * AppMenu.widthRatio))
      Text(title).font(AppType.body.weight(selected ? .semibold : .regular))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if selected { Image(systemName: "checkmark").font(AppType.control).accessibilityHidden(true) }
    }
    .padding(.horizontal, AppSpacing.group)
    .frame(minHeight: max(AppSize.target, height))
    .background(menu.highlight == choice ? AppColor.selected : .clear, in: .rect(cornerRadius: AppRadius.menuRow))
    .contentShape(.rect)
    .onGeometryChange(for: CGRect.self) { [enabled] proxy in enabled ? proxy.frame(in: .global) : .null } action: {
      menu.register(choice, frame: $0, for: anchor)
    }
  }
}
