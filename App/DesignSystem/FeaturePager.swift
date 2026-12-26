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

struct FeaturePager<Item: Identifiable, Content: View>: View where Item.ID: Sendable {
  let items: [Item]
  @Binding var selection: Item.ID?
  @ViewBuilder let content: (Item) -> Content
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction
  @State private var position = ScrollPosition(idType: Item.ID.self)

  var body: some View {
    let index = items.firstIndex { $0.id == selection } ?? 0
    ScrollView(.horizontal) {
      LazyHStack(alignment: .top, spacing: 0) {
        ForEach(items) { item in
          let visible = item.id == items[index].id
          VStack(spacing: 0) { content(item) }
            .containerRelativeFrame(.horizontal)
            .accessibilityElement(children: visible ? .contain : .ignore)
            .accessibilityHidden(!visible)
            .allowsHitTesting(visible)
            .id(item.id)
        }
      }
      .scrollTargetLayout()
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollTargetBehavior(.paging)
    .scrollIndicators(.hidden)
    .scrollPosition($position)
    .onScrollGeometryChange(for: CGFloat.self) { geometry in
      geometry.contentSize.width >= geometry.containerSize.width ? geometry.containerSize.width : 0
    } action: { _, width in
      guard width > 0, items.indices.contains(index) else { return }
      let offset = direction == .rightToLeft ? items.count - 1 - index : index
      withAnimation(nil) { position.scrollTo(x: CGFloat(offset) * width) }
    }
    .onChange(of: index) { _, target in
      guard items.indices.contains(target) else { return }
      withAnimation(reduced ? nil : AppMotion.selection) {
        position.scrollTo(id: items[target].id, anchor: .center)
      }
    }
    .onScrollPhaseChange { previous, phase, context in
      let bounds = context.geometry
      guard phase == .idle, previous == .interacting || previous == .decelerating,
        bounds.containerSize.width > 0 else { return }
      let x = bounds.contentOffset.x + bounds.contentInsets.leading
      let offset = Int((x / bounds.containerSize.width).rounded())
      let visible = direction == .rightToLeft ? items.count - 1 - offset : offset
      if items.indices.contains(visible), visible != index { selection = items[visible].id }
    }
  }
}
