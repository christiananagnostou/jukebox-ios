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
  var snapsToCards = false
  @ViewBuilder let cards: () -> Cards

  var body: some View {
    let row = LazyHStack(alignment: .top, spacing: AppSpacing.group, content: cards)
    Group {
      if snapsToCards {
        ScrollView(.horizontal) { row.scrollTargetLayout().pagePadding() }
          .scrollTargetBehavior(.viewAligned)
      } else {
        ScrollView(.horizontal) { row.pagePadding() }
      }
    }
    .scrollIndicators(.hidden)
  }
}

struct HomeShelfStack<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact, content: content)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, AppSpacing.detail)
      .padding(.bottom, AppSpacing.block)
  }
}

struct HomeSectionTitle: View {
  let title: String
  var hasSubtitle = false

  var body: some View {
    Text(title).font(AppType.identity)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.top, hasSubtitle ? AppSpacing.group : AppSpacing.compact)
      .padding(.bottom, hasSubtitle ? 0 : AppSpacing.compact)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .bottomLeading)
      .contentShape(.rect)
      .accessibilityAddTraits(.isHeader)
  }
}

struct HomeSectionSubtitle: View {
  let text: String

  var body: some View {
    Text(text).font(AppType.notice).foregroundStyle(AppColor.supporting)
      .contentShape(.rect)
      .gesture(TapGesture())
      .padding(.top, AppSpacing.detail)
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
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting).accessibilityHidden(true)
      }
    }
    .padding(.vertical, AppSpacing.detail)
    .frame(minHeight: AppSize.target)
    .contentShape(.rect)
    .accessibilityAddTraits(.isHeader)
  }
}
