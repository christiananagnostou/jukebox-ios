import SwiftUI

struct LibraryFilterBar<Content: View>: View {
  let reset: () -> Void
  @ViewBuilder let content: Content

  var body: some View {
    HStack(spacing: 4) {
      ScrollView(.horizontal) {
        HStack(spacing: 10) { content }
          .font(.footnote.weight(.medium))
      }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: false, vertical: true)
      LibraryResetButton(action: reset)
        .background { Circle().fill(MusicUI.quiet).padding(5) }
    }.buttonStyle(.plain)
  }
}

private struct LibraryResetButton: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      MusicUtilityLabel(title: "Reset filters and sort", symbol: "arrow.counterclockwise")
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
          HStack(spacing: 4) {
            Text(title).monospacedDigit()
            Image(systemName: "chevron.down").font(.caption2)
          }
          .padding(.leading, 12).padding(.trailing, 7)
          .frame(minHeight: MusicUI.target).contentShape(.rect)
        }.accessibilityLabel(label).accessibilityValue(title)
          .accessibilityIdentifier(identifier)
        Divider().frame(height: 16)
      }
      Button(action: remove) {
        HStack(spacing: 0) {
          if edit == nil { Text(title).padding(.leading, 12) }
          Image(systemName: "xmark").font(.caption.weight(.semibold))
            .frame(width: MusicUI.target, height: MusicUI.target)
        }.contentShape(.rect)
      }.accessibilityLabel("Remove \(label) filter")
        .accessibilityIdentifier(edit == nil ? identifier : identifier + "-clear")
    }.background { Capsule().fill(MusicUI.quiet).padding(.vertical, 5) }
  }
}

struct LibrarySortSummary: View {
  let title: String
  let identifier: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: "arrow.up.arrow.down")
        Text(title)
        Image(systemName: "chevron.down").font(.caption2)
      }.foregroundStyle(MusicUI.supporting)
        .frame(minHeight: MusicUI.target).contentShape(.rect)
    }.accessibilityLabel("Sort by").accessibilityValue(title)
      .accessibilityIdentifier(identifier)
  }
}

struct LibrarySortSheet<Content: View>: View {
  let title: String
  let identifier: String
  let closeID: String
  let reset: (() -> Void)?
  @ViewBuilder let content: Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List { content }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 10, for: .scrollContent)
        .accessibilityIdentifier(identifier)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          if let reset {
            ToolbarItem(placement: .topBarLeading) {
              LibraryResetButton {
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
  @Environment(\.dynamicTypeSize) private var type

  func body(content: Content) -> some View {
    content.presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(0.58), .large])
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
      }.frame(minHeight: 34).contentShape(.rect)
    }.accessibilityIdentifier(identifier)
      .accessibilityAddTraits(selected ? [.isSelected] : [])
  }
}
