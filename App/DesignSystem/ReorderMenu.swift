import SwiftUI

struct ReorderMenu<Actions: View, Label: View>: View {
  @Environment(\.editMode) private var editMode
  @ViewBuilder let actions: () -> Actions
  @ViewBuilder let label: () -> Label

  var body: some View {
    Menu(content: actions) {
      HStack(spacing: AppSpacing.group) {
        label().frame(maxWidth: .infinity, alignment: .leading)
        if editMode?.wrappedValue.isEditing != true {
          Image(systemName: "line.3.horizontal").font(AppType.control).foregroundStyle(AppColor.supporting)
        }
      }
      .frame(minHeight: AppSize.target)
      .multilineTextAlignment(.leading)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
  }
}
