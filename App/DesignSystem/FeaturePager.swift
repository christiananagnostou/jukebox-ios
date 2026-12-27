import SwiftUI

#if DEBUG
  private struct PagerExample: Identifiable {
    let id: Int
  }
  #Preview("Featured cards — opening on the third page") {
    @Previewable @State var page: Int? = 3
    VStack {
      FeaturePager(items: (1...4).map { PagerExample(id: $0) }, selection: $page) { card in
        Text("Card \(card.id)").font(AppType.identity)
          .frame(maxWidth: .infinity).padding(AppSpacing.section)
          .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
      }
      Text("Selected \(page ?? 1)")
    }.pagePadding()
  }
#endif

struct FeaturePager<Item: Identifiable, Content: View>: View {
  let items: [Item]
  @Binding var selection: Item.ID?
  var canSwipe: (() -> Bool)? = nil
  var prioritizeHorizontalSwipe = false
  @ViewBuilder let content: (Item) -> Content
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction
  @State private var width: CGFloat = 0
  @State private var translation: CGFloat = 0

  var body: some View {
    let index = items.firstIndex { $0.id == selection } ?? 0
    let sign: CGFloat = direction == .rightToLeft ? -1 : 1
    let pages = items[max(0, index - 1)..<min(items.count, index + 2)]
    ZStack(alignment: .top) {
      ForEach(pages) { item in
        let page = pages.firstIndex { $0.id == item.id } ?? index
        let current = page == index
        content(item)
          .frame(maxWidth: .infinity)
          .offset(x: CGFloat(page - index) * width * sign + translation)
          .opacity(current || (!reduced && width > 0) ? 1 : 0)
          .accessibilityElement(children: .contain)
          .accessibilityHidden(!current)
          .allowsHitTesting(current)
          .transition(.opacity)
      }
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    .clipped()
    .contentShape(.rect)
    .accessibilityElement(children: .contain)
    .accessibilityScrollAction { edge in
      guard edge == .trailing || edge == .leading else { return }
      settle(at: index + (edge == .trailing ? 1 : -1))
    }
    .gesture(FeatureSwipe(canSwipe: canSwipe, prioritize: prioritizeHorizontalSwipe) { pan in
      let delta = pan.translation(in: pan.view).x
      let target = index + (delta * sign < 0 ? 1 : -1)
      switch pan.state {
      case .changed:
        if !reduced {
          translation = min(width, max(-width, delta)) * (items.indices.contains(target) ? 1 : 0.2)
        }
      case .ended:
        let projected = delta + 0.14 * pan.velocity(in: pan.view).x
        let advance = abs(projected) >= width * 0.25 && projected * delta > 0
        settle(at: advance ? target : index)
      case .cancelled, .failed: settle(at: index)
      default: break
      }
    })
  }

  private func settle(at index: Int) {
    withAnimation(reduced ? nil : AppMotion.selection) {
      translation = 0
      if items.indices.contains(index) { selection = items[index].id }
    }
  }
}

private struct FeatureSwipe: UIGestureRecognizerRepresentable {
  let canSwipe: (() -> Bool)?
  let prioritize: Bool
  let action: (UIPanGestureRecognizer) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Axis { Axis() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    context.coordinator.canSwipe = canSwipe
    context.coordinator.prioritize = prioritize
    pan.delegate = context.coordinator
    return pan
  }

  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
    context.coordinator.canSwipe = canSwipe
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    action(pan)
  }

  final class Axis: NSObject, UIGestureRecognizerDelegate {
    var canSwipe: (() -> Bool)?
    var prioritize = false

    func gestureRecognizer(_ gesture: UIGestureRecognizer,
      shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
      guard prioritize, let parent = gesture.view, let scroll = other.view as? UIScrollView else { return false }
      return other === scroll.panGestureRecognizer && scroll.isDescendant(of: parent)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      canSwipe?() != false
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard canSwipe?() != false, let pan = gesture as? UIPanGestureRecognizer else { return false }
      let velocity = pan.velocity(in: pan.view)
      return abs(velocity.x) > abs(velocity.y)
    }
  }
}
