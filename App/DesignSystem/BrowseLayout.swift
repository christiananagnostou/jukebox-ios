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

#if DEBUG
  #Preview("Home shelves — watching, reading and listening pages") {
    ResumeHeadingsPreview()
  }

  #Preview("Home shelves — narrow pages, large type and RTL") {
    ResumeHeadingsPreview().frame(width: 320)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }

  private struct ResumeHeadingsPreview: View {
    @State private var watching: MediaSection?
    @State private var reading: MediaSection? = .photos
    @State private var listening: MediaSection? = .books

    var body: some View {
      HomeShelfStack {
        HomeShelfHeading(title: "Continue watching", action: {}) {
          HomePageDots(items: MediaSection.allCases, selection: $watching, label: "Watching")
        }
        HomeShelfHeading(title: "Continue reading", action: {}) {
          HomePageDots(items: MediaSection.allCases, selection: $reading, label: "Reading")
        }
        HomeShelfHeading(title: "Continue listening", action: {}) {
          HomePageDots(items: [MediaSection.movies, .books], selection: $listening, label: "Listening")
        }
        HomeShelfHeading(title: "In this series", subtitle: "Three books · Tidewater")
      }.themeCanvas()
    }
  }
#endif

struct HomeHeadingRow<Title: View, Trailing: View>: View {
  @ViewBuilder let title: () -> Title
  @ViewBuilder let trailing: () -> Trailing

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      title()
      Spacer(minLength: 0)
      trailing()
    }.pagePadding()
  }
}

struct HomeShelfHeading<Trailing: View>: View {
  let title: String
  let subtitle: String?
  let identifier: String?
  let action: (() -> Void)?
  let trailing: Trailing

  init(
    title: String, subtitle: String? = nil, identifier: String? = nil, action: (() -> Void)? = nil,
    @ViewBuilder trailing: () -> Trailing = { EmptyView() }
  ) {
    self.title = title
    self.subtitle = subtitle
    self.identifier = identifier
    self.action = action
    self.trailing = trailing()
  }

  var body: some View {
    HomeHeadingRow {
      VStack(alignment: .leading, spacing: 0) {
        let heading = HomeSectionTitle(title: title, hasSubtitle: subtitle != nil)
        if let action {
          let button = Button(action: action) { heading }.buttonStyle(.plain)
            .accessibilityLabel("See all \(title.lowercased())")
          if let identifier { button.accessibilityIdentifier(identifier) } else { button }
        } else {
          heading
        }
        if let subtitle { HomeSectionSubtitle(text: subtitle) }
      }
    } trailing: {
      trailing
    }
  }
}

struct HomePageDots<Item: Identifiable>: View {
  let items: [Item]
  @Binding var selection: Item.ID?
  let label: String

  var body: some View {
    if items.count > 1 {
      let index = items.firstIndex { $0.id == selection } ?? 0
      let first = max(0, min(index - 1, items.count - 3))
      let last = min(items.count - 1, first + 2)
      let halfGap = AppSpacing.inset / 2
      let endPadding = AppSpacing.block
      HStack(spacing: 0) {
        ForEach(first...last, id: \.self) { offset in
          Button {
            selection = items[offset].id
          } label: {
            Capsule()
              .fill(AppColor.foreground.opacity(index == offset ? 0.93 : 0.28))
              .frame(width: index == offset ? 17 : 6, height: 6)
              .padding(.leading, offset == first ? endPadding : halfGap)
              .padding(.trailing, offset == last ? endPadding : halfGap)
              .frame(height: AppSize.target)
              .contentShape(.rect)
          }.buttonStyle(.plain)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(label))
      .accessibilityValue("Page \(index + 1) of \(items.count)")
      .accessibilityAdjustableAction { direction in
        let next = index + (direction == .increment ? 1 : -1)
        if items.indices.contains(next) { selection = items[next].id }
      }
      .padding(.trailing, -endPadding)
    }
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
