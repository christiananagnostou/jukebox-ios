import SwiftUI

struct ToastSwipe {
  let direction: LayoutDirection

  func follows(_ delta: CGSize) -> Bool {
    let leading = direction == .leftToRight ? -delta.width : delta.width
    return leading > abs(delta.height) * AppPull.horizontalBias
  }

  func dismisses(_ delta: CGSize, velocity: CGFloat) -> Bool {
    let speed = direction == .leftToRight ? -velocity : velocity
    guard follows(delta), speed > AppPull.reversalVelocity else { return false }
    return abs(delta.width) >= (speed > AppPull.flickVelocity ? AppBar.openDistance : AppPull.dragDistance)
  }
}

struct ToastActionLabel: View {
  let title: LocalizedStringKey

  var body: some View {
    Text(title).font(AppType.primary.weight(.semibold))
      .foregroundStyle(AppColor.tint)
      .padding(.horizontal, AppSpacing.group)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target)
      .background(AppColor.selected, in: .capsule)
      .contentShape(.rect)
  }
}

struct AppToast<Actions: View>: View {
  let title: String
  let isError: Bool
  let dismiss: () -> Void
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.layoutDirection) private var direction
  @GestureState private var drag: CGFloat = 0

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: AppRadius.menu, style: .continuous)
    let layout = typeSize.isAccessibilitySize || (isError && typeSize >= .xLarge)
      ? AnyLayout(VStackLayout(alignment: .trailing, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: 0))
    layout {
      ViewThatFits(in: .vertical) {
        summary.fixedSize(horizontal: false, vertical: true)
        ScrollView { summary }.scrollBounceBehavior(.basedOnSize)
      }
      HStack(spacing: 0) {
        actions()
        if isError {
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
    .padding(AppSpacing.detail)
    .foregroundStyle(AppColor.foreground)
    .buttonStyle(.plain)
    .controlGlass(in: shape)
    .overlay { if solid { shape.strokeBorder(AppColor.border).allowsHitTesting(false) } }
    .offset(x: drag)
    .animation(reduced || drag != 0 ? nil : AppMotion.settle, value: drag)
    .frame(maxWidth: AppSize.formWidth)
    .accessibilityElement(children: .contain)
    .accessibilityAction(.escape) { dismiss() }
  }

  private var summary: some View {
    HStack(spacing: AppSpacing.compact) {
      Image(systemName: isError ? "exclamationmark.circle" : "checkmark.circle.fill")
        .font(AppSymbol.navigationBold).foregroundStyle(AppColor.tint).accessibilityHidden(true)
      Text(verbatim: title).font(AppType.control)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true).textSwap(title)
        .frame(minHeight: AppSize.target).contentShape(.rect)
        .simultaneousGesture(swipe, isEnabled: !voiceOver)
    }
    .padding(.horizontal, AppSpacing.group)
    .padding(.vertical, isError ? AppSpacing.detail : 0)
  }

  private var swipe: some Gesture {
    let motion = ToastSwipe(direction: direction)
    return DragGesture(minimumDistance: AppBar.minimumDrag, coordinateSpace: .global)
      .updating($drag) { value, offset, _ in
        offset = !reduced && motion.follows(value.translation) ? value.translation.width : 0
      }
      .onEnded { value in
        if motion.dismisses(value.translation, velocity: value.velocity.width) { dismiss() }
      }
  }
}
