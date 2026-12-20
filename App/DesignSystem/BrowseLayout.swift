import SwiftUI

private struct PagePadding: ViewModifier {
  @Environment(\.horizontalSizeClass) private var sizeClass
  var onMarginTap: (() -> Void)?
  func body(content: Content) -> some View {
    let inset = AppSpacing.pageInset(for: sizeClass)
    content.padding(.horizontal, inset).overlay {
      if let onMarginTap {
        let margin = Color.clear.frame(width: inset).contentShape(.rect)
          .onTapGesture(perform: onMarginTap)
        HStack(spacing: 0) {
          margin
          Spacer(minLength: 0)
          margin
        }.accessibilityHidden(true)
      }
    }
  }
}
extension View {
  func browseScrollMargins(_ insets: EdgeInsets) -> some View {
    contentMargins(0, for: .scrollContent)
      .contentMargins(.top, insets.top, for: .scrollIndicators)
      .contentMargins(.bottom, insets.bottom, for: .scrollIndicators)
  }

  func pagePadding(onMarginTap: (() -> Void)? = nil) -> some View {
    modifier(PagePadding(onMarginTap: onMarginTap))
  }
}

struct CardShelf<Cards: View>: View {
  @ViewBuilder let cards: () -> Cards

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(alignment: .top, spacing: AppSpacing.group, content: cards)
        .scrollTargetLayout().pagePadding()
    }.scrollIndicators(.hidden)
  }
}

struct ShelfTitle: View {
  let title: String
  var showsChevron = true

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      Text(title).font(AppType.identity)
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      if showsChevron {
        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
          .foregroundStyle(.secondary).accessibilityHidden(true)
      }
    }
    .padding(.vertical, AppSpacing.detail)
    .frame(minHeight: AppSize.target)
    .contentShape(.rect)
    .accessibilityAddTraits(.isHeader)
  }
}
