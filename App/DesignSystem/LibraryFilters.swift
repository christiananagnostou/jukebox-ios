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

struct LibraryChoiceList<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    Form {
      content.listRowInsets(MusicFormLabel.insets).themeRow()
    }
    .modifier(MusicFormSurface())
    .drawerContent()
  }
}

struct LibraryFilterLink<Destination: View>: View {
  let title: String
  let symbol: String
  let value: String
  let identifier: String
  @ViewBuilder let destination: () -> Destination

  var body: some View {
    NavigationLink {
      destination().navigationTitle(title).pageHeader()
    } label: {
      MusicFormLabel(title: title, symbol: symbol, detail: value)
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
    }
    .accessibilityLabel(Text(title))
    .accessibilityValue(Text(value))
    .accessibilityIdentifier(identifier)
  }
}

struct LibraryDoneItem: ToolbarContent {
  let identifier: String
  let sheetDismiss: DismissAction

  var body: some ToolbarContent {
    PageIconItem(placement: .confirmationAction) {
      MusicSheetClose(title: "Done", symbol: AppSymbol.close, identifier: identifier, sheetDismiss: sheetDismiss)
    }
  }
}

private struct LibraryDrawerReset: View {
  let title: String
  let canReset: () -> Bool
  let action: () -> Void

  var body: some View {
    let enabled = canReset()
    Button(action: action) {
      Text("Reset").font(AppType.primary).foregroundStyle(AppColor.foreground)
        .padding(.horizontal, AppSpacing.group)
        .frame(minHeight: AppSize.sheetTarget).contentShape(.capsule)
    }
    .buttonStyle(.plain).fixedSize()
    .controlGlass(in: .capsule, interactive: enabled)
    .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    .accessibilityLabel(title).accessibilityIdentifier("library-reset")
  }
}

struct LibrarySortSheet<Content: View>: View {
  let title: String
  let identifier: String
  let closeID: String
  let canReset: () -> Bool
  let reset: () -> Void
  var resetTitle = "Reset filters and sort"
  @ViewBuilder let content: Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    PageDrawer {
      LibraryChoiceList { content }
        .accessibilityIdentifier(identifier)
        .navigationTitle(title)
        .pageHeader()
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            LibraryDrawerReset(title: resetTitle, canReset: canReset) {
              guard canReset() else { return }
              reset()
              dismiss()
            }
          }.sharedBackgroundVisibility(.hidden)
          LibraryDoneItem(identifier: closeID, sheetDismiss: dismiss)
        }
    }
    .fittedDrawer()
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

struct LibraryChoice: View {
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
      HStack(spacing: AppSpacing.compact) {
        if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        Spacer(minLength: 0)
        if selected {
          Image(systemName: "checkmark").font(AppType.control)
            .foregroundStyle(AppColor.tint).accessibilityHidden(true)
        }
      }
      .foregroundStyle(AppColor.foreground)
      .multilineTextAlignment(.leading)
      .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
      .frame(minHeight: AppSize.target).contentShape(.rect)
    }.accessibilityIdentifier(identifier)
      .accessibilityAddTraits(selected ? [.isSelected] : [])
  }
}
