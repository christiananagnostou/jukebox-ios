import SwiftUI

enum ToastStyle: Equatable {
  case confirmation, error, recovery
}

enum ToastSwipe {
  case leading(LayoutDirection)
  case up

  func follows(_ delta: CGSize) -> Bool {
    switch self {
    case .up:
      return -delta.height > abs(delta.width) * AppPull.verticalBias
    case .leading(let direction):
      let leading = direction == .leftToRight ? -delta.width : delta.width
      return leading > abs(delta.height) * AppPull.horizontalBias
    }
  }

  func dismisses(_ delta: CGSize, velocity: CGSize) -> Bool {
    guard follows(delta) else { return false }
    let speed: CGFloat
    let distance: CGFloat
    let threshold: CGFloat
    switch self {
    case .up:
      speed = -velocity.height
      distance = -delta.height
      threshold = AppSize.target
    case .leading(let direction):
      speed = direction == .leftToRight ? -velocity.width : velocity.width
      distance = abs(delta.width)
      threshold = AppPull.dragDistance
    }
    return speed > AppPull.reversalVelocity
      && distance >= (speed > AppPull.flickVelocity ? AppBar.openDistance : threshold)
  }
}

struct ToastActionLabel: View {
  let title: LocalizedStringKey
  let inHeader: Bool

  var body: some View {
    Text(title).font(AppType.primary.weight(.semibold))
      .foregroundStyle(AppColor.tint)
      .padding(.horizontal, inHeader ? AppSpacing.compact : AppSpacing.group)
      .frame(minWidth: AppSize.target, minHeight: inHeader ? AppSize.accessory : AppSize.target)
      .background(AppColor.selected, in: .capsule)
      .frame(minHeight: AppSize.target)
      .contentShape(.rect)
  }
}

struct AppToast<Actions: View>: View {
  let title: String
  let style: ToastStyle
  let inHeader: Bool
  let dismiss: () -> Void
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.layoutDirection) private var direction
  @GestureState private var drag: CGFloat = 0

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: inHeader ? AppRadius.pill : AppRadius.menu, style: .continuous)
    let layout = typeSize.isAccessibilitySize || (style == .error && typeSize >= .xLarge)
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: 0))
    layout {
      if inHeader {
        ViewThatFits(in: .horizontal) {
          summary.fixedSize()
          symbol.padding(.horizontal, AppSpacing.compact)
            .frame(minHeight: AppSize.target)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityAction(named: "Dismiss", dismiss)
        }
      } else {
        ViewThatFits(in: .vertical) {
          summary.fixedSize(horizontal: false, vertical: true)
          ScrollView { summary }.scrollBounceBehavior(.basedOnSize)
        }
      }
      HStack(spacing: 0) {
        actions()
        if style == .error {
          Button(action: dismiss) {
            Image(systemName: AppSymbol.close)
              .font(AppType.notice.weight(.semibold)).foregroundStyle(AppColor.supporting)
              .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
          }
          .accessibilityLabel("Dismiss")
          .accessibilityIdentifier("toast-dismiss")
        }
      }
      .layoutPriority(1)
    }
    .padding(.vertical, inHeader ? 0 : AppSpacing.detail)
    .padding(.horizontal, AppSpacing.detail)
    .foregroundStyle(AppColor.foreground)
    .buttonStyle(.plain)
    .controlGlass(in: shape)
    .overlay { if solid { shape.strokeBorder(AppColor.border).allowsHitTesting(false) } }
    .contentShape(shape)
    .simultaneousGesture(swipe(.up), isEnabled: style == .recovery && !voiceOver)
    .offset(x: style == .recovery ? 0 : drag, y: style == .recovery ? drag : 0)
    .animation(reduced || drag != 0 ? nil : AppMotion.settle, value: drag)
    .frame(maxWidth: AppSize.formWidth)
    .accessibilityElement(children: .contain)
    .accessibilityAction(.escape) { dismiss() }
  }

  private var symbol: some View {
    Image(systemName: style == .confirmation ? "checkmark.circle.fill" : "exclamationmark.circle")
      .font(inHeader ? AppType.body : (style == .recovery ? AppSymbol.primaryAction : AppSymbol.navigationBold))
      .foregroundStyle(AppColor.tint)
  }

  private var summary: some View {
    HStack(spacing: inHeader ? AppSpacing.inset : AppSpacing.compact) {
      symbol.accessibilityHidden(true)
      Text(verbatim: inHeader && style == .recovery ? "Can’t play" : title)
        .font(inHeader ? AppType.notice.weight(.medium) : AppType.control)
        .accessibilityLabel(Text(verbatim: title))
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true).textSwap(title)
        .frame(minHeight: AppSize.target).contentShape(.rect)
        .simultaneousGesture(swipe(.leading(direction)), isEnabled: style != .recovery && !voiceOver)
        .accessibilityActions {
          if style == .recovery { Button("Dismiss", action: dismiss) }
        }
    }
    .padding(.horizontal, inHeader ? AppSpacing.compact : AppSpacing.group)
    .padding(.vertical, style == .error ? AppSpacing.detail : 0)
  }

  private func swipe(_ motion: ToastSwipe) -> some Gesture {
    DragGesture(minimumDistance: AppBar.minimumDrag, coordinateSpace: .global)
      .updating($drag) { value, offset, _ in
        guard !reduced, motion.follows(value.translation) else {
          offset = 0
          return
        }
        offset = style == .recovery ? value.translation.height : value.translation.width
      }
      .onEnded { value in
        if motion.dismisses(value.translation, velocity: value.velocity) { dismiss() }
      }
  }
}
