import SwiftUI

#if DEBUG
  #Preview("Books — expanding page scale with a bookmark") {
    @Previewable @State var precision = 1.0
    VStack(spacing: AppSpacing.section) {
      ZStack(alignment: .bottom) {
        ReadingPage(title: "The sea wall", content: ReaderPageContent(blocks: [
          ReadingBlock(kind: .paragraph, text: String(repeating: "The tide had turned. ", count: 100),
            bounds: .zero)
        ], illustrations: [:]), preferences: ReaderPreferences(), interaction: ReaderInteraction(), toggleControls: {})
        ScrubBubble(page: 125, count: 1_000, title: "The meadow", marked: true, precision: precision)
      }.background(ReaderPreferences.Theme.paper.paper)
      Slider(value: $precision)
    }.padding()
  }

  struct LongBookPreview: View {
    @State private var browsing: Bool
    @State private var page: Int
    @State private var preview: Int?
    @State private var history: ReaderHistory

    init(browsing: Bool = false, page: Int = 125, recent: [Int] = []) {
      _browsing = State(initialValue: browsing)
      _page = State(initialValue: page)
      var history = ReaderHistory()
      for previous in recent { history.record(previous) }
      _history = State(initialValue: history)
    }

    private static let sample: PDFPageIndex = {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("long-book-preview.pdf")
      let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 180, height: 254))
      try? renderer.writePDF(to: url) { context in
        for number in 1...1_000 {
          context.beginPage()
          ("Page \(number)" as NSString).draw(at: CGPoint(x: 22, y: 32),
            withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
        }
      }
      return PDFPageIndex(url: url)
    }()

    private var guide: BookGuide {
      var guide = BookGuide()
      guide.update(count: 1_000, chapters: [
        .init(page: 0, title: "The meadow"), .init(page: 400, title: "The sea wall")
      ])
      guide.toggle(125)
      guide.toggle(200)
      return guide
    }

    private func jump(_ target: Int) {
      if target != page { history.record(page); page = target }
    }

    var body: some View {
      PagedViewport(hidden: false) { _ in
        Text("Page \((preview ?? page) + 1)").font(.title).accessibilityIdentifier("committed-page")
      } footer: {
        ReaderFooter(count: guide.pageCount, page: $page, preview: $preview, leaf: nil,
          chapters: guide.chapters, marks: guide.marks, pages: { browsing = true }, scrub: jump, appearance: nil) {
          Button("Back", systemImage: "arrow.uturn.backward") {
            if let previous = history.back(from: page) { page = previous }
          }.labelStyle(.iconOnly).disabled(history.previous(from: page) == nil)
        }
      }.sheet(isPresented: $browsing) {
        BookPages(publication: .pdf(Self.sample), guide: guide, current: page,
          history: history.entries(from: page), goBack: { entry in
            if let previous = history.back(from: page, to: entry) { page = previous }
          }, choose: jump)
      }
    }
  }

  #Preview("Books — last page with recognition and Finish at narrow width") {
    ReaderFooter(count: 10, page: .constant(9), preview: .constant(nil), leaf: nil,
      chapters: [], marks: [], pages: {}, scrub: { _ in }, appearance: {}) {
      PageActionLabel(title: "Recognize text", symbol: "text.viewfinder")
      PageActionLabel(title: "Mark finished", symbol: "checkmark.circle")
    }
    .frame(width: 320)
  }

  #Preview("Books — last grid row above recent locations") {
    LongBookPreview(browsing: true, page: 999, recent: [125, 200])
      .environment(\.dynamicTypeSize, .accessibility1)
  }

  #Preview("Books — pages behind the pinned tabs, dark appearance") {
    LongBookPreview(browsing: true, page: 999, recent: [125])
      .preferredColorScheme(.dark)
  }

  #Preview("Books — Pages drawer centered on page 126") {
    LongBookPreview(browsing: true)
  }

  #Preview("Books — lift for progressive scrubbing across 1,000 pages") {
    LongBookPreview()
  }

  #Preview("Books — scrub a trimmed PDF in Amber") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .original, colors: .amber, zoom: .trim)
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
      let width = max(1, min(650, proxy.size.width - 2 * preferences.flow.inset))
      let typography = ReaderTypography(preferences: preferences, base: base, epub: epub)
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.section) {
          if let title {
            Text(title).font(.system(.title, design: preferences.face == .serif ? .serif : .default,
              weight: .semibold))
              .foregroundStyle(epub?.ink ?? preferences.ink)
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
        .navigationTitle("Footnote").pageHeader()
        .foregroundStyle(epub?.ink ?? preferences.ink)
        .background { if let epub { epub.paper.ignoresSafeArea() } }
        .toolbar {
          PageIconItem(placement: .confirmationAction) {
            MusicSheetClose(title: "Return to book", symbol: AppSymbol.close, identifier: "book-note-close")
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
    PageActionLabel(title: "Reading settings", symbol: "slider.horizontal.3")
  }
}

private struct ScrubGlass: Shape {
  var reach: CGFloat

  var animatableData: CGFloat {
    get { reach }
    set { reach = newValue }
  }

  func path(in rect: CGRect) -> Path {
    guard reach > 0 else { return Capsule().path(in: rect) }
    let top = rect.minY
    let shoulder = rect.maxY - reach
    let radius = max(0, min(rect.width, shoulder - top) / 2)
    let x = rect.midX
    let spread = max(0, min(31, rect.width / 2 - radius))
    let waist = 9 - 4 * min(1, max(0, (reach - 50) / 35))
    let foot = rect.maxY - 12
    let mid = (shoulder + foot) / 2
    var path = Path()
    path.move(to: CGPoint(x: rect.minX + radius, y: top))
    path.addArc(center: CGPoint(x: rect.maxX - radius, y: top + radius), radius: radius,
      startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
    path.addLine(to: CGPoint(x: x + spread, y: shoulder))
    path.addCurve(to: CGPoint(x: x + waist, y: mid),
      control1: CGPoint(x: x + waist, y: shoulder), control2: CGPoint(x: x + waist, y: mid - 10))
    path.addCurve(to: CGPoint(x: x + 21, y: foot),
      control1: CGPoint(x: x + waist, y: foot - 9), control2: CGPoint(x: x + 21, y: foot - 13))
    path.addCurve(to: CGPoint(x: x - 21, y: foot),
      control1: CGPoint(x: x + 21, y: foot + 16), control2: CGPoint(x: x - 21, y: foot + 16))
    path.addCurve(to: CGPoint(x: x - waist, y: mid),
      control1: CGPoint(x: x - 21, y: foot - 13), control2: CGPoint(x: x - waist, y: foot - 9))
    path.addCurve(to: CGPoint(x: x - spread, y: shoulder),
      control1: CGPoint(x: x - waist, y: mid - 10), control2: CGPoint(x: x - waist, y: shoulder))
    path.addArc(center: CGPoint(x: rect.minX + radius, y: top + radius), radius: radius,
      startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
    path.closeSubpath()
    return path
  }
}

nonisolated private struct PageScale: View, Animatable {
  let page: Int
  let count: Int
  var precision: Double
  @Environment(\.layoutDirection) private var direction
  @Environment(\.accessibilityReduceMotion) private var reduced

  var animatableData: Double {
    get { precision }
    set { precision = newValue }
  }

  var body: some View {
    let spacing: CGFloat = reduced ? 12 : 4 + 8 * precision
    let sign: CGFloat = direction == .rightToLeft ? -1 : 1
    Canvas { context, size in
      let center = size.width / 2
      let radius = Int(center / spacing)
      for offset in -radius...radius where (0..<count).contains(page + offset) {
        let distance = CGFloat(offset) * spacing
        let selected = offset == 0
        let major = (page + offset + 1).isMultiple(of: 5)
        let height: CGFloat = selected ? 12 : major ? 9 : 5
        let width: CGFloat = selected ? 2.5 : 1.5
        let tick = CGRect(x: center + sign * distance - width / 2, y: (size.height - height) / 2,
          width: width, height: height)
        context.opacity = selected ? 1 : (major ? 0.8 : 0.55) * min(1, (center - abs(distance)) / 12)
        context.fill(Path(roundedRect: tick, cornerRadius: width / 2), with: .foreground)
      }
    }
    .frame(maxWidth: 148).frame(height: 12)
    .accessibilityHidden(true)
  }
}

private struct ScrubBubble: View {
  let page: Int
  let count: Int
  let title: String?
  let marked: Bool
  let precision: Double
  var backing: Color = .clear
  @Environment(\.verticalSizeClass) private var height
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let reach: CGFloat = reduced ? 0 : 50 + precision * (height == .compact ? 25 : 35)
    let shape = ScrubGlass(reach: reach)
    VStack(spacing: AppSpacing.detail) {
      HStack(spacing: AppSpacing.detail) {
        if marked {
          Image(systemName: "bookmark.fill").accessibilityLabel("Bookmarked").layoutPriority(1)
        }
        if !type.isAccessibilitySize, let title {
          Text(title).truncationMode(.tail)
          Text("·")
        }
        Text("\(page + 1) of \(count)").monospacedDigit().layoutPriority(1)
          .accessibilityIdentifier("book-position")
      }
      .font(AppType.control).lineLimit(1)
      .transaction { $0.animation = nil }
      PageScale(page: page, count: count, precision: precision)
        .opacity(0.55 + 0.45 * precision)
    }
    .foregroundStyle(.primary)
    .padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.compact)
    .padding(.bottom, reach)
    .readerGlass(in: shape, backing: backing)
    .animation(reduced ? nil : .smooth(duration: 0.12), value: precision)
    .allowsHitTesting(false)
  }
}

private struct ScrubTrack: PreferenceKey {
  static var defaultValue: Anchor<CGRect>? { nil }
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
    value = nextValue() ?? value
  }
}

private extension View {
  func readerGlass(in shape: some Shape, backing: Color) -> some View {
    background(backing, in: shape).controlGlass(in: shape)
  }
}

struct ReaderCaption: ViewModifier {
  let backing: Color

  func body(content: Content) -> some View {
    content.lineLimit(1).foregroundStyle(.primary)
      .padding(.horizontal, AppSpacing.group).padding(.vertical, AppSpacing.inset)
      .readerGlass(in: .capsule, backing: backing)
  }
}

struct ReaderFooter<Finish: View>: View {
  let count: Int
  @Binding var page: Int
  @Binding var preview: Int?
  let leaf: ReaderLeaf?
  let chapters: [BookGuide.Chapter]
  let marks: Set<Int>
  let pages: () -> Void
  let scrub: (Int) -> Void
  let appearance: (() -> Void)?
  var appearanceValue: String? = nil
  var backing: Color = .clear
  @ViewBuilder let finish: () -> Finish
  @Environment(\.layoutDirection) private var direction
  @Environment(\.scenePhase) private var scene
  @Environment(\.accessibilityReduceMotion) private var reduced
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
      .accessibilityHint("Slide up while dragging for finer control.")
      .frame(minHeight: AppSize.target)
      .anchorPreference(key: ScrubTrack.self, value: .bounds) { $0 }
      .overlay {
        GeometryReader { geometry in
          Color.clear.contentShape(.rect)
            .gesture(scrubbing(width: geometry.size.width))
            .accessibilityHidden(true)
        }
      }
      .onChange(of: tracking) { if !tracking { drag = nil } }
      .onChange(of: scene) { if scene != .active { drag = nil } }
      .onChange(of: drag?.page) { preview = drag?.page }
      .onDisappear { drag = nil; preview = nil }
      .selectionHaptic(trigger: drag?.precision == 1)
  }

  private var position: some View {
    HStack(spacing: AppSpacing.detail) {
      Text("\(shown + 1) of \(count)").monospacedDigit()
        .accessibilityIdentifier("book-position").layoutPriority(1)
      if leaf?.isFixed == true {
        Text("· Printed layout").accessibilityIdentifier("book-printed-label")
      } else if leaf?.isRecognized == true {
        Text("· Recognized text").accessibilityIdentifier("book-recognized-label")
      }
    }
    .font(AppType.notice.weight(.medium))
    .modifier(ReaderCaption(backing: backing))
    .allowsHitTesting(false)
  }

  private func bubble(_ drag: PageScrub, track: CGRect, width: CGFloat) -> some View {
    let fraction = CGFloat(drag.page) / CGFloat(max(1, count - 1))
    let inset = min(16, track.width * 0.25)
    let x = track.minX + inset + (track.width - 2 * inset) * (direction == .rightToLeft ? 1 - fraction : fraction)
    let center = reduced ? width / 2 : x
    let available = max(1, min(360, 2 * (min(center, width - center) - AppSpacing.compact)))
    return ScrubBubble(page: drag.page, count: count, title: chapters.last(where: { $0.page <= drag.page })?.title,
      marked: marks.contains(drag.page), precision: drag.precision, backing: backing)
      .fixedSize(horizontal: false, vertical: true)
      .frame(width: available, height: 0, alignment: .bottom)
      .position(x: center, y: reduced ? track.minY - AppSpacing.block : track.midY + 12)
  }

  private func controls(spacing: CGFloat) -> some View {
    HStack(spacing: spacing) {
      Button(action: pages) { PageActionLabel(title: "Book navigation", symbol: "list.bullet") }
        .accessibilityIdentifier("book-pages")
      if count > 1 {
        Button { page = max(0, page - 1) } label: {
          PageActionLabel(title: "Previous page", symbol: AppSymbol.back)
        }.disabled(page == 0)
        pageSlider.frame(idealWidth: AppSize.target + AppSpacing.section)
        Button { page = min(count - 1, page + 1) } label: {
          PageActionLabel(title: "Next page", symbol: AppSymbol.forward)
        }.disabled(page == count - 1)
      }
      finish()
      if let appearance {
        Button(action: appearance) { ReadingSettingsLabel() }
          .accessibilityLabel("Reading settings").accessibilityValue(appearanceValue ?? "")
          .accessibilityIdentifier("book-appearance")
      }
    }
    .buttonStyle(MusicButtonStyle())
    .padding(.horizontal, spacing)
    .readerGlass(in: .capsule, backing: backing)
  }

  var body: some View {
    GlassEffectContainer(spacing: AppSpacing.detail) {
      VStack(spacing: AppSpacing.compact) {
        position.pagePadding().opacity(drag == nil ? 1 : 0).accessibilityHidden(drag != nil)
        ViewThatFits(in: .horizontal) {
          controls(spacing: AppSpacing.detail).pagePadding()
          controls(spacing: 0).padding(.horizontal, AppSpacing.inset)
        }
      }
    }
    .backgroundPreferenceValue(ScrubTrack.self) { anchor in
      if let anchor, let drag {
        GeometryReader { geometry in
          bubble(drag, track: geometry[anchor], width: geometry.size.width)
        }.allowsHitTesting(false)
      }
    }
  }
}
