import SwiftUI

#if DEBUG
  #Preview("Books — index entries and wrapped references") {
    let entries = [
      ReadingBlock(kind: .heading, text: "B", bounds: .zero),
      ReadingBlock(kind: .listItem, text: "Beaches, 32, 52–53", bounds: .zero),
      ReadingBlock(kind: .subentry, text: "at low tide, 63, 65–66, 68, 71, 103–104", bounds: .zero),
      ReadingBlock(kind: .subentry, text: "dune grass, 121–123", bounds: .zero),
      ReadingBlock(kind: .listItem, text: "Birds, 11–15, 57, 82", bounds: .zero),
    ]
    ReadingPage(
      title: nil, content: ReaderPageContent(blocks: entries, illustrations: [:]),
      preferences: ReaderPreferences(size: 23), interaction: ReaderInteraction(), toggleControls: {})
      .background(ReaderPreferences.Theme.paper.paper)
  }

  #Preview("Books — adjustable text on Paper") {
    let paragraph = ReadingBlock(
      kind: .paragraph,
      text: "The tide had taken all the footprints but one. It pointed out to sea from the last dry step of the landing.",
      bounds: .zero)
    let second = ReadingBlock(
      kind: .paragraph,
      text: "At the bend in the harbour wall, the keeper turned a brass key around a length of faded string.",
      bounds: .zero)
    ReadingPage(
      title: "The sea wall",
      content: ReaderPageContent(blocks: [paragraph, second], illustrations: [:]),
      preferences: ReaderPreferences(), interaction: ReaderInteraction(), toggleControls: {})
      .background(ReaderPreferences.Theme.paper.paper)
  }
#endif

struct ReadingPage: View {
  let title: String?
  let content: ReaderPageContent
  let preferences: ReaderPreferences
  let interaction: ReaderInteraction
  let toggleControls: () -> Void
  var epub: EPUBSettings?
  @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17

  var body: some View {
    @Bindable var navigation = interaction
    GeometryReader { proxy in
      let width = max(1, min(650, proxy.size.width - 2 * (epub?.inset ?? AppSpacing.section)))
      let typography = ReaderTypography(preferences: preferences, base: base, epub: epub)
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.section) {
          if let title {
            Text(title).font(.system(.title, design: preferences.face == .serif ? .serif : .default,
              weight: .semibold))
              .foregroundStyle(epub?.ink ?? preferences.theme.ink)
              .accessibilityAddTraits(.isHeader)
          }
          ReaderDocument(content: content, typography: typography, width: width, interaction: interaction)
        }
        .frame(width: width, alignment: .leading)
        .padding(.vertical, AppSpacing.section)
        .frame(maxWidth: .infinity)
      }
      .scrollBounceBehavior(.basedOnSize)
      .contentShape(.rect)
      .accessibilityIdentifier("book-reader-text")
      .gesture(ReaderControlTap(interaction: interaction, action: toggleControls))
    }
    .sheet(item: $navigation.note) { note in
      NavigationStack {
        ScrollView {
          Text(note.body ?? "").textSelection(.enabled)
            .font(.system(.body, design: preferences.face == .serif ? .serif : .default))
            .lineSpacing(AppSpacing.detail).padding(AppSpacing.section)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Footnote").navigationBarTitleDisplayMode(.inline)
        .foregroundStyle(epub?.ink ?? .primary)
        .background { if let epub { epub.paper.ignoresSafeArea() } }
        .toolbar {
          ToolbarItem(placement: .confirmationAction) {
            MusicSheetClose(title: "Return to book", symbol: "xmark", identifier: "book-note-close")
          }
        }
      }
      .presentationDetents([.medium, .large])
    }
  }
}

private struct ReaderControlTap: UIGestureRecognizerRepresentable {
  let interaction: ReaderInteraction
  let action: () -> Void

  func makeUIGestureRecognizer(context: Context) -> UITapGestureRecognizer {
    let tap = UITapGestureRecognizer()
    tap.cancelsTouchesInView = false
    tap.delegate = interaction
    return tap
  }

  func handleUIGestureRecognizerAction(_ tap: UITapGestureRecognizer, context: Context) {
    if tap.state == .ended, !interaction.selecting { action() }
  }
}

struct ReadingSettingsLabel: View {
  var body: some View {
    MusicUtilityLabel(title: "Reading settings", symbol: "slider.horizontal.3")
  }
}

struct ReaderFooter<Finish: View>: View {
  let count: Int
  @Binding var page: Int
  @Binding var scrubPage: Int?
  let leaf: ReaderLeaf?
  let pages: () -> Void
  let scrub: (Int) -> Void
  let appearance: (() -> Void)?
  @ViewBuilder let finish: () -> Finish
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
              if scrubPage != nil { scrubPage = Int($0.rounded()) } else { scrub(Int($0.rounded())) }
            }),
            in: 0...Double(count - 1), step: 1
          ) { editing in
            if editing { scrubPage = page }
            else if let value = scrubPage {
              scrub(value)
              scrubPage = nil
            }
          }
          .accessibilityLabel("Page").accessibilityValue(String(shown + 1))
          Button { page = min(count - 1, page + 1) } label: {
            MusicUtilityLabel(title: "Next page", symbol: "chevron.forward")
          }.disabled(page == count - 1)
        }
        finish()
        if let appearance {
          Button(action: appearance) { ReadingSettingsLabel() }
            .accessibilityLabel("Reading settings").accessibilityIdentifier("book-appearance")
        }
      }
      .buttonStyle(MusicButtonStyle())
      .padding(.horizontal, AppSpacing.compact)
      HStack(spacing: AppSpacing.detail) {
        Text("\(shown + 1) of \(count)").monospacedDigit()
          .accessibilityIdentifier("book-position").layoutPriority(1)
        if leaf?.isFixed == true && shown == page {
          Text("· Printed layout").accessibilityIdentifier("book-printed-label")
        } else if leaf?.isRecognized == true && shown == page {
          Text("· Recognized text").accessibilityIdentifier("book-recognized-label")
        }
      }
      .font(AppType.notice).foregroundStyle(.secondary).lineLimit(1)
      .padding(.bottom, AppSpacing.compact)
    }
  }
}
