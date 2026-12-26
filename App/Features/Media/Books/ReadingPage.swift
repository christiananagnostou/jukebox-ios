import SwiftUI

#if DEBUG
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
      preferences: ReaderPreferences(), turn: { _ in }, toggleControls: {})
      .background(ReaderPreferences.Theme.paper.paper)
  }
#endif

struct ReadingPage: View {
  let title: String?
  let content: ReaderPageContent
  let preferences: ReaderPreferences
  let turn: (Int) -> Void
  let toggleControls: () -> Void
  @Environment(\.layoutDirection) private var direction
  @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17
  @State private var interaction = ReaderInteraction()

  var body: some View {
    GeometryReader { proxy in
      let width = max(1, min(650, proxy.size.width - 2 * AppSpacing.section))
      let typography = ReaderTypography(preferences: preferences, base: base)
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.section) {
          if let title {
            Text(title).font(.system(.title, design: preferences.face == .serif ? .serif : .default,
              weight: .semibold))
              .foregroundStyle(preferences.theme.ink)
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
      .simultaneousGesture(
        TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { gesture in
          if case .second = gesture, !interaction.selecting { toggleControls() }
        })
      .gesture(ReaderPageTurn(interaction: interaction) { distance in
        let advance = direction == .rightToLeft ? distance > 0 : distance < 0
        turn(advance ? 1 : -1)
      })
    }
  }
}

private struct ReaderPageTurn: UIGestureRecognizerRepresentable {
  let interaction: ReaderInteraction
  let turn: (CGFloat) -> Void

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Intent {
    Intent(interaction: interaction)
  }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.cancelsTouchesInView = false
    pan.delegate = context.coordinator
    return pan
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    guard pan.state == .ended, !interaction.selecting else { return }
    let delta = pan.translation(in: pan.view?.window)
    guard abs(delta.x) > max(44, abs(delta.y) * 1.5) else { return }
    turn(delta.x)
  }

  final class Intent: NSObject, UIGestureRecognizerDelegate {
    let interaction: ReaderInteraction
    init(interaction: ReaderInteraction) { self.interaction = interaction }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      !interaction.selecting
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard !interaction.selecting, let pan = gesture as? UIPanGestureRecognizer else { return false }
      let velocity = pan.velocity(in: pan.view?.window)
      return abs(velocity.x) > 1.5 * abs(velocity.y)
    }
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
