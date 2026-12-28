import SwiftUI

struct LibraryFilterBar<Content: View>: View {
  let reset: () -> Void
  var resetTitle = "Reset filters and sort"
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: AppSpacing.detail) {
      ScrollView(.horizontal) {
        HStack(spacing: AppSpacing.compact) { content }
          .font(AppType.notice)
      }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
      LibraryResetButton(title: resetTitle, action: reset)
        .background { Circle().fill(AppColor.quiet).padding(AppSpacing.inset) }
    }.buttonStyle(.plain)
  }
}

private struct LibraryResetButton: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      PageActionLabel(title: title, symbol: "arrow.counterclockwise")
    }.accessibilityIdentifier("library-reset")
  }
}

struct LibraryFilterChip: View {
  let title: String
  let label: String
  let identifier: String
  var edit: (() -> Void)? = nil
  let remove: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      if let edit {
        Button(action: edit) {
          HStack(spacing: AppSpacing.detail) {
            Text(title).monospacedDigit()
            Image(systemName: "chevron.down").font(AppType.support)
          }
          .padding(.leading, AppSpacing.group).padding(.trailing, AppSpacing.compact)
          .frame(minHeight: AppSize.target).contentShape(.rect)
        }.accessibilityLabel(label).accessibilityValue(title)
          .accessibilityIdentifier(identifier)
        Divider().frame(height: AppSpacing.block)
      }
      Button(action: remove) {
        HStack(spacing: 0) {
          if edit == nil { Text(title).padding(.leading, AppSpacing.group) }
          Image(systemName: AppSymbol.close).font(.caption.weight(.semibold))
            .frame(width: AppSize.target, height: AppSize.target)
        }.contentShape(.rect)
      }.accessibilityLabel("Remove \(label) filter")
        .accessibilityIdentifier(edit == nil ? identifier : identifier + "-clear")
    }.background { Capsule().fill(AppColor.quiet).padding(.vertical, AppSpacing.inset) }
  }
}

struct LibrarySortSummary: View {
  let title: String
  let identifier: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: AppSpacing.detail) {
        Image(systemName: "arrow.up.arrow.down")
        Text(title)
        Image(systemName: "chevron.down").font(AppType.support)
      }.foregroundStyle(AppColor.supporting)
        .frame(minHeight: AppSize.target).contentShape(.rect)
    }.accessibilityLabel("Sort by").accessibilityValue(title)
      .accessibilityIdentifier(identifier)
  }
}

struct LibrarySortSheet<Content: View>: View {
  let title: String
  let identifier: String
  let closeID: String
  let reset: (() -> Void)?
  var resetTitle = "Reset filters and sort"
  @ViewBuilder let content: Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List { content.themeRow() }
        .themeListCanvas()
        .listSectionSpacing(.compact)
        .contentMargins(.top, 10, for: .scrollContent)
        .accessibilityIdentifier(identifier)
        .navigationTitle(title)
        .pageHeader()
        .toolbar {
          if let reset {
            ToolbarItem(placement: .topBarLeading) {
              LibraryResetButton(title: resetTitle) {
                reset()
                dismiss()
              }
            }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done", systemImage: "checkmark") { dismiss() }
              .labelStyle(.iconOnly).accessibilityIdentifier(closeID)
          }
        }
    }.modifier(LibrarySheetPresentation())
  }
}

struct LibrarySheetPresentation: ViewModifier {
  var fraction: CGFloat = 0.58
  @Environment(\.dynamicTypeSize) private var type

  func body(content: Content) -> some View {
    content.presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(fraction), .large])
      .presentationDragIndicator(.visible)
  }
}

struct LibrarySortChoice: View {
  let title: String
  let symbol: String?
  let selected: Bool
  let identifier: String
  let action: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Button {
      if !selected { action() }
      dismiss()
    } label: {
      HStack {
        if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        Spacer(minLength: 8)
        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
      }.frame(minHeight: AppSize.filter).contentShape(.rect)
    }.accessibilityIdentifier(identifier)
      .accessibilityAddTraits(selected ? [.isSelected] : [])
  }
}
