import SwiftUI

#if DEBUG
  struct LongBookPreview: View {
    @State private var page = 125
    @State private var history = PDFHistory()

    var body: some View {
      PagedViewport(hidden: false) { _ in
        Text("Page \(page + 1)").font(.title).accessibilityIdentifier("committed-page")
      } footer: {
        ReaderFooter(count: 1_000, page: $page, leaf: nil,
          chapters: [.init(page: 0, title: "The meadow"), .init(page: 400, title: "The sea wall")],
          pages: { page = 125 }, scrub: { target in
            if target != page { history.record(page); page = target }
          }, appearance: nil) {
            Button("Back", systemImage: "arrow.uturn.backward") {
              if let previous = history.back(from: page) { page = previous }
            }.labelStyle(.iconOnly).disabled(history.previous(from: page) == nil)
          }
      }
    }
  }

  #Preview("Books — precise page selection in a thousand-page book") {
    LongBookPreview()
  }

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
  let leaf: ReaderLeaf?
  let chapters: [BookGuide.Chapter]
  let pages: () -> Void
  let scrub: (Int) -> Void
  let appearance: (() -> Void)?
  @ViewBuilder let finish: () -> Finish
  @Environment(\.layoutDirection) private var direction
  @Environment(\.scenePhase) private var scene
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.dynamicTypeSize) private var type
  @GestureState private var tracking = false
  @State private var drag: PageScrub?
  private var shown: Int { drag?.page ?? page }

  private func scrubbing(width: CGFloat) -> some Gesture {
    let inset = min(16, width * 0.25)
    func x(_ point: CGPoint) -> Double {
      (direction == .rightToLeft ? width - point.x : point.x) - inset
    }
    return DragGesture(minimumDistance: 0)
      .updating($tracking) { _, active, _ in active = true }
      .onChanged { value in
        var next = drag ?? PageScrub(page: page, count: count, x: x(value.startLocation), width: width - 2 * inset)
        next.move(x: x(value.location), lift: -value.translation.height)
        if drag != next { drag = next }
      }
      .onEnded { value in
        guard var target = drag, scene == .active else { return }
        target.move(x: x(value.location), lift: -value.translation.height)
        drag = nil
        if target.page != page { scrub(target.page) }
      }
  }

  private var pageSlider: some View {
    Slider(value: Binding(get: { Double(shown) }, set: { scrub(Int($0.rounded())) }),
      in: 0...Double(count - 1), step: 1)
      .accessibilityLabel("Page").accessibilityValue(String(shown + 1))
      .frame(minHeight: AppSize.target)
      .overlay {
        GeometryReader { geometry in
          Color.clear.contentShape(.rect)
            .gesture(scrubbing(width: geometry.size.width))
            .accessibilityHidden(true)
        }
      }
      .onChange(of: tracking) { if !tracking { drag = nil } }
      .onChange(of: scene) { if scene != .active { drag = nil } }
      .selectionHaptic(trigger: drag?.fine == true)
  }

  private func preview(_ target: PageScrub) -> some View {
    VStack(spacing: AppSpacing.detail) {
      Text("Page \(target.page + 1) of \(count)").font(AppType.section).monospacedDigit()
      if !type.isAccessibilitySize, let chapter = chapters.last(where: { $0.page <= target.page }) {
        Text(chapter.title).font(AppType.primary).lineLimit(1)
      }
      Label(target.fine ? "Fine control" : "Slide up for fine control",
        systemImage: target.fine ? "arrow.left.and.right" : "arrow.up")
        .font(AppType.notice).foregroundStyle(.secondary)
    }
    .padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.group)
    .background(.regularMaterial, in: .rect(cornerRadius: AppRadius.panel))
    .padding(.horizontal, AppSpacing.block)
    .fixedSize(horizontal: false, vertical: true)
    .offset(y: target.fine ? (height == .compact ? -72 : -132) : -AppSpacing.group)
    .allowsHitTesting(false)
    .accessibilityIdentifier("book-scrub-preview")
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: AppSpacing.detail) {
        Button(action: pages) { MusicUtilityLabel(title: "Browse pages", symbol: "rectangle.grid.2x2") }
          .accessibilityIdentifier("book-pages")
        if count > 1 {
          Button { page = max(0, page - 1) } label: {
            MusicUtilityLabel(title: "Previous page", symbol: "chevron.backward")
          }.disabled(page == 0)
          pageSlider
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
    .overlay(alignment: .top) {
      if let drag {
        Color.clear.frame(height: 0)
          .overlay(alignment: .bottom) { preview(drag) }
          .allowsHitTesting(false)
      }
    }
  }
}
