import SwiftUI

#if DEBUG
  #Preview("Books — adjustable text on Paper") {
    ReadingPage(
      title: "The sea wall",
      text: "The tide had taken all the footprints but one. It pointed out to sea from the last dry step of the landing.\n\nAt the bend in the harbour wall, the keeper turned a brass key around a length of faded string.",
      preferences: ReaderPreferences(), turn: { _ in }, toggleControls: {})
      .background(ReaderPreferences.Theme.paper.paper)
  }
#endif

struct ReadingPage: View {
  let title: String?
  let text: String
  let preferences: ReaderPreferences
  let turn: (Int) -> Void
  let toggleControls: () -> Void
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.section) {
        if let title {
          Text(title).font(.system(.title, design: preferences.face == .serif ? .serif : .default,
            weight: .semibold))
            .foregroundStyle(preferences.theme.ink)
            .accessibilityAddTraits(.isHeader)
        }
        ReaderText(text: text, preferences: preferences)
      }
      .textSelection(.enabled)
      .frame(maxWidth: 650, alignment: .leading)
      .padding(AppSpacing.section)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .contentShape(.rect)
    .accessibilityIdentifier("book-reader-text")
    .onTapGesture(perform: toggleControls)
    .simultaneousGesture(
      DragGesture(minimumDistance: 24).onEnded { event in
        let delta = event.translation
        guard abs(delta.width) > max(44, abs(delta.height) * 1.5) else { return }
        let advance = direction == .rightToLeft ? delta.width > 0 : delta.width < 0
        turn(advance ? 1 : -1)
      })
  }
}

struct ReaderFooter: View {
  let count: Int
  @Binding var page: Int
  @Binding var scrubPage: Int?
  let pages: () -> Void
  let appearance: (() -> Void)?
  private var shown: Int { scrubPage ?? page }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: AppSpacing.detail) {
        Button(action: pages) { MusicUtilityLabel(title: "Browse pages", symbol: "rectangle.grid.2x2") }
          .accessibilityIdentifier("book-pages")
        if count > 1 {
          Button { page = max(0, page - 1) } label: {
            MusicUtilityLabel(title: "Previous page", symbol: "chevron.backward")
          }.disabled(page == 0)
          Slider(
            value: Binding(get: { Double(shown) }, set: {
              if scrubPage != nil { scrubPage = Int($0.rounded()) } else { page = Int($0.rounded()) }
            }),
            in: 0...Double(count - 1), step: 1
          ) { editing in
            if editing { scrubPage = page }
            else if let value = scrubPage {
              page = value
              scrubPage = nil
            }
          }
          .accessibilityLabel("Page").accessibilityValue(String(shown + 1))
          Button { page = min(count - 1, page + 1) } label: {
            MusicUtilityLabel(title: "Next page", symbol: "chevron.forward")
          }.disabled(page == count - 1)
        }
        if let appearance {
          Button(action: appearance) {
            MusicUtilityLabel(title: "Reading appearance", symbol: "textformat")
          }.accessibilityIdentifier("book-appearance")
        }
      }
      .buttonStyle(MusicButtonStyle())
      .padding(.horizontal, AppSpacing.compact)
      Text("\(shown + 1) of \(count)").font(AppType.notice.monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("book-position")
        .padding(.bottom, AppSpacing.compact)
    }
  }
}
