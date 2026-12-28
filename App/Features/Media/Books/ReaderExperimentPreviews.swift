#if DEBUG
  import PDFKit
  import SwiftUI

  #Preview("Books study — full-width scrubber, continuous precision") {
    ReaderScrubStudy(profile: .continuous)
  }

  #Preview("Books study — full-width scrubber, stepped precision") {
    ReaderScrubStudy(profile: .stepped)
  }

  #Preview("Books study — PDFKit reading layout, portrait") {
    StandaloneLayoutStudy(sample: .pdf)
  }

  #Preview("Books study — PDFKit reading layout, landscape", traits: .landscapeLeft) {
    StandaloneLayoutStudy(sample: .pdf)
  }

  #Preview("Books study — text page direction, flow and spreads") {
    StandaloneLayoutStudy(sample: .text)
  }

  #Preview("Books study — A/B orientation comparison") {
    ReaderLayoutComparison()
  }

  private enum ScrubProfile: String {
    case continuous = "Continuous precision", stepped = "Stepped precision"
  }

  private struct ReaderScrubStudy: View {
    let profile: ScrubProfile
    @State private var page = 125
    @State private var drag: StudyScrub?
    @State private var haptics = true
    @State private var history = ReaderHistory()
    @GestureState private var tracking = false
    @Environment(\.scenePhase) private var scene
    @Environment(\.layoutDirection) private var direction
    private let count = 1_000
    private var shown: Int { drag?.page ?? page }
    private var chapter: Int { shown / 40 + 1 }
    private var precision: String {
      guard let drag else { return "Swipe up while dragging" }
      return drag.speedLabel
    }

    var body: some View {
      VStack(spacing: AppSpacing.block) {
        VStack(spacing: AppSpacing.detail) {
          Text(profile.rawValue).font(AppType.identity)
          Text("Design study · 1,000 pages").font(AppType.notice)
            .foregroundStyle(.secondary)
          Toggle("Precision haptics", isOn: $haptics)
            .font(AppType.primary)
          Button("Reset to page 126") { page = 125; drag = nil; history = ReaderHistory() }
            .font(AppType.primary)
        }
        Divider()
        Spacer(minLength: 0)
        VStack(spacing: AppSpacing.block) {
          Text("CHAPTER \(chapter)").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
          Text("\(shown + 1)").font(.largeTitle.monospacedDigit())
          Text("Preview pages without leaving your reading position until you release.")
            .font(.body).multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
        }
        .padding(AppSpacing.block)
        .frame(maxWidth: .infinity)
        .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
        Spacer(minLength: 0)
        VStack(spacing: AppSpacing.detail) {
          HStack {
            Text("Chapter \(chapter)").font(AppType.control)
            Spacer()
            Text("\(shown + 1) of \(count)").font(AppType.control.monospacedDigit())
          }
          Text(precision).font(AppType.notice).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
          Slider(value: Binding(get: { Double(shown) }, set: { commit(Int($0.rounded())) }),
            in: 0...Double(count - 1), step: 1)
            .accessibilityLabel("Page")
            .accessibilityValue("\(shown + 1) of \(count)")
            .accessibilityHint("Swipe up while dragging for finer control.")
            .frame(minHeight: AppSize.target)
            .overlay {
              GeometryReader { geometry in
                Color.clear.contentShape(.rect)
                  .gesture(scrubbing(width: geometry.size.width))
                  .accessibilityHidden(true)
              }
            }
          HStack {
            Button("Previous page", systemImage: "chevron.backward") { page = max(0, page - 1) }
              .labelStyle(.iconOnly).disabled(page == 0)
            Spacer()
            Text("Committed: \(page + 1)").font(AppType.notice.monospacedDigit())
            Spacer()
            Button("Next page", systemImage: "chevron.forward") { page = min(count - 1, page + 1) }
              .labelStyle(.iconOnly).disabled(page == count - 1)
            Spacer()
            Button("Back", systemImage: "arrow.uturn.backward") {
              if let previous = history.back(from: page) { page = previous }
            }
            .labelStyle(.iconOnly).disabled(history.previous(from: page) == nil)
          }
          .buttonStyle(MusicButtonStyle())
        }
      }
      .padding(AppSpacing.block)
      .background(AppColor.canvas)
      .onChange(of: tracking) { if !tracking { drag = nil } }
      .onChange(of: scene) { if scene != .active { drag = nil } }
      .onDisappear { drag = nil }
      .sensoryFeedback(.selection, trigger: drag?.band ?? 0) { previous, next in
        haptics && next > 0 && previous != next
      }
    }

    private func commit(_ target: Int) {
      let bounded = min(count - 1, max(0, target))
      guard bounded != page else { return }
      history.record(page)
      page = bounded
    }

    private func scrubbing(width: CGFloat) -> some Gesture {
      let inset = min(16, width / 4)
      let travel = max(1, width - 2 * inset)
      func x(_ point: CGPoint) -> Double {
        Double((direction == .rightToLeft ? width - point.x : point.x) - inset)
      }
      return DragGesture(minimumDistance: 0)
        .updating($tracking) { _, active, _ in active = true }
        .onChanged { value in
          guard scene == .active else { return }
          var next = drag ?? StudyScrub(page: page, count: count, x: x(value.startLocation),
            width: Double(travel), profile: profile)
          next.move(x: x(value.location), lift: Double(-value.translation.height))
          drag = next
        }
        .onEnded { value in
          guard var target = drag, scene == .active else { drag = nil; return }
          target.move(x: x(value.location), lift: Double(-value.translation.height))
          drag = nil
          commit(target.page)
        }
    }
  }

  private struct StudyScrub {
    let profile: ScrubProfile
    private let last: Double
    private let width: Double
    private var native: PageScrub
    private var position: Double
    private var anchor: Double
    private var start: Double
    private var previousX: Double
    private(set) var band = 0
    var page: Int { profile == .continuous ? native.page : Int(position.rounded()) }

    var speedLabel: String {
      switch band {
      case 0: "Full range"
      case 1: "Fine control"
      default: "Single-page precision"
      }
    }

    init(page: Int, count: Int, x: Double, width: Double, profile: ScrubProfile) {
      self.profile = profile
      last = Double(max(0, count - 1))
      self.width = max(1, width)
      native = PageScrub(page: page, count: count, x: x, width: width)
      position = Double(native.page)
      anchor = x
      start = position
      previousX = x
    }

    mutating func move(x: Double, lift: Double) {
      if profile == .continuous {
        native.move(x: x, lift: lift)
        band = native.precision == 0 ? 0 : (native.precision >= 0.85 ? 2 : 1)
        return
      }
      let nextBand = lift >= 100 ? 2 : (lift >= 36 ? 1 : 0)
      let delta = x - previousX
      defer { previousX = x; band = nextBand }
      if nextBand != band {
        anchor = previousX
        start = position
      }
      let broad = last / width
      if nextBand > 0 {
        let rate = nextBand == 1 ? min(broad, 0.5) : min(broad, 1.0 / 12)
        position = min(last, max(0, position + delta * rate))
        anchor = x
        start = position
      } else {
        let distance = x - anchor
        let rate = distance > 0 ? (last - start) / max(1, width - anchor) : start / max(1, anchor)
        position = min(last, max(0, start + distance * rate))
      }
    }
  }

  private enum StudyFlow: String, CaseIterable {
    case horizontal = "Horizontal", vertical = "Vertical"
  }

  private enum StudyDirection: String, CaseIterable {
    case ltr = "Left to right", rtl = "Right to left"
    var layoutDirection: LayoutDirection { self == .rtl ? .rightToLeft : .leftToRight }
  }

  private enum StudySpread: String, CaseIterable {
    case automatic = "Automatic", single = "Single", double = "Two pages"

    func usesTwoPages(width: CGFloat) -> Bool {
      switch self {
      case .automatic: width >= 680
      case .single: false
      case .double: true
      }
    }
  }

  private struct StudyLayout {
    var flow = StudyFlow.horizontal
    var direction = StudyDirection.ltr
    var spread = StudySpread.automatic
    var cover = true

    var summary: String {
      "\(flow.rawValue) · \(direction.rawValue) · \(spread.rawValue)"
    }
  }

  private enum StudySample: String, CaseIterable {
    case pdf = "PDF", text = "Text"
  }

  private struct StandaloneLayoutStudy: View {
    let sample: StudySample
    @State private var layout = StudyLayout()

    var body: some View {
      switch sample {
      case .pdf: ReaderPDFLayoutStudy(layout: $layout)
      case .text: ReaderTextLayoutStudy(layout: $layout)
      }
    }
  }

  private enum StudySide: String, CaseIterable {
    case a = "A", b = "B"
  }

  private struct ReaderLayoutComparison: View {
    @State private var a = StudyLayout(spread: .single)
    @State private var b = StudyLayout(spread: .double, cover: false)
    @State private var sampleA = StudySample.pdf
    @State private var sampleB = StudySample.pdf
    @State private var visible = StudySide.a
    @State private var preferred: StudySide?

    var body: some View {
      GeometryReader { geometry in
        let wide = geometry.size.width >= 900
        let compact = geometry.size.height < 430
        let gap = wide ? AppSpacing.group : 0
        let width = max(1, (geometry.size.width - gap) / (wide ? 2 : 1))
        VStack(spacing: AppSpacing.compact) {
          HStack {
            if !compact {
              Text("Orientation comparison").font(AppType.identity)
            }
            Spacer(minLength: 0)
            if !wide {
              Picker("Compare variants", selection: $visible) {
                ForEach(StudySide.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }
              .pickerStyle(.segmented)
              .frame(maxWidth: 240)
            }
            Button("Reset controls", action: reset).font(AppType.notice)
          }
          if !compact {
            Text("PDF uses PDFKit; Text is a simulated reflowable layout. Rotate the device or canvas separately.")
              .font(AppType.notice).foregroundStyle(.secondary)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          if let preferred {
            Text("Preferred \(preferred.rawValue): \(summary(for: preferred))")
              .font(AppType.notice).foregroundStyle(.secondary)
              .lineLimit(compact ? 1 : 2)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          HStack(spacing: gap) {
            pane(side: .a, width: width, shown: wide || visible == .a,
              sample: $sampleA, layout: $a)
            pane(side: .b, width: width, shown: wide || visible == .b,
              sample: $sampleB, layout: $b)
          }
          .frame(maxHeight: .infinity)
        }
      }
      .padding(AppSpacing.compact)
      .background(AppColor.canvas)
    }

    private func pane(side: StudySide, width: CGFloat, shown: Bool,
      sample: Binding<StudySample>, layout: Binding<StudyLayout>) -> some View {
      VStack(spacing: AppSpacing.detail) {
        HStack(spacing: AppSpacing.compact) {
          Text("Variant \(side.rawValue)").font(AppType.control)
          Picker("Sample for variant \(side.rawValue)", selection: sample) {
            ForEach(StudySample.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .pickerStyle(.segmented)
          Button {
            preferred = side
          } label: {
            Label("Prefer \(side.rawValue)", systemImage: preferred == side ? "checkmark.circle.fill" : "checkmark.circle")
              .labelStyle(.iconOnly)
          }
          .accessibilityValue(preferred == side ? "Preferred" : "Not selected")
          .frame(minWidth: AppSize.target, minHeight: AppSize.target)
        }
        .padding(.horizontal, AppSpacing.compact)
        if sample.wrappedValue == .pdf {
          ReaderPDFLayoutStudy(layout: layout, showsTitle: false)
        } else {
          ReaderTextLayoutStudy(layout: layout, showsTitle: false)
        }
      }
      .frame(width: width)
      .frame(width: shown ? width : 0)
      .clipped()
      .opacity(shown ? 1 : 0)
      .allowsHitTesting(shown)
      .accessibilityHidden(!shown)
    }

    private func summary(for side: StudySide) -> String {
      side == .a ? "\(sampleA.rawValue) · \(a.summary)" : "\(sampleB.rawValue) · \(b.summary)"
    }

    private func reset() {
      a = StudyLayout(spread: .single)
      b = StudyLayout(spread: .double, cover: false)
      sampleA = .pdf
      sampleB = .pdf
      preferred = nil
      visible = .a
    }
  }

  private struct LayoutStudyOptions: View {
    @Binding var flow: StudyFlow
    @Binding var direction: StudyDirection
    @Binding var spread: StudySpread

    var body: some View {
      VStack(spacing: AppSpacing.compact) {
        Picker("Reading flow", selection: $flow) {
          ForEach(StudyFlow.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        HStack {
          Picker("Page direction", selection: $direction) {
            ForEach(StudyDirection.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          Spacer()
          Picker("Page layout", selection: $spread) {
            ForEach(StudySpread.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
        }
      }
    }
  }

  private struct ReaderPDFLayoutStudy: View {
    @Binding var layout: StudyLayout
    var showsTitle = true
    @State private var document = ReaderPDFLayoutStudy.makeStudyPDF()
    @State private var turn = PageTurn()

    var body: some View {
      GeometryReader { geometry in
        let pair = layout.spread.usesTwoPages(width: geometry.size.width)
        VStack(spacing: AppSpacing.compact) {
          if showsTitle {
            ViewThatFits(in: .horizontal) {
              Text("PDFKit design study").font(AppType.identity)
              Text("PDFKit").font(AppType.identity)
            }
          }
          LayoutStudyOptions(flow: $layout.flow, direction: $layout.direction, spread: $layout.spread)
          HStack {
            Toggle("Cover on its own", isOn: $layout.cover)
              .disabled(!pair)
            Text(pair ? "Two pages" : "Single page")
              .font(AppType.notice).foregroundStyle(.secondary)
          }
          .font(AppType.primary)
          PDFLayoutCanvas(document: document, flow: layout.flow, direction: layout.direction, pair: pair,
            cover: layout.cover, turn: turn)
            .accessibilityLabel("Sample PDF")
          HStack {
            Button("Previous page", systemImage: "chevron.backward") { turn = .init(forward: false) }
            Spacer()
            Button("Next page", systemImage: "chevron.forward") { turn = .init(forward: true) }
          }
          .labelStyle(.iconOnly)
          .environment(\.layoutDirection, layout.direction.layoutDirection)
        }
        .padding(AppSpacing.block)
      }
      .background(AppColor.canvas)
    }

    private static func makeStudyPDF() -> PDFDocument {
      let bounds = CGRect(x: 0, y: 0, width: 360, height: 510)
      let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
        for page in 1...12 {
          context.beginPage()
          let text = page == 1 ? "A FIELD GUIDE\n\nReader design study" : "Chapter \((page + 1) / 2)\n\nPage \(page)"
          (text as NSString).draw(in: CGRect(x: 32, y: 40, width: 296, height: 130),
            withAttributes: [.font: UIFont.systemFont(ofSize: 26, weight: .semibold),
              .foregroundColor: UIColor.black])
          if page > 1 {
            let body = String(repeating: "The quiet tides leave small traces along the shore. ", count: 12)
            (body as NSString).draw(in: CGRect(x: 32, y: 182, width: 296, height: 260),
              withAttributes: [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.black])
          }
          ("\(page)" as NSString).draw(at: CGPoint(x: 172, y: 466),
            withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)])
        }
      }
      return PDFDocument(data: data) ?? PDFDocument()
    }
  }

  private struct PageTurn: Equatable {
    let id = UUID()
    var forward = true
  }

  private struct PDFLayoutCanvas: UIViewRepresentable {
    let document: PDFDocument
    let flow: StudyFlow
    let direction: StudyDirection
    let pair: Bool
    let cover: Bool
    let turn: PageTurn

    final class Coordinator {
      var previousTurn: PageTurn?
      var horizontal: Bool?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PDFView {
      let view = PDFView()
      view.backgroundColor = .clear
      view.document = document
      configure(view, coordinator: context.coordinator)
      context.coordinator.previousTurn = turn
      if let first = document.page(at: 0) { view.go(to: first) }
      return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
      let mode = displayMode
      let axis: PDFDisplayDirection = flow == .horizontal ? .horizontal : .vertical
      let rightToLeft = direction == .rtl
      let asBook = pair && cover
      if view.displayMode != mode || view.displayDirection != axis ||
        view.displaysRTL != rightToLeft || view.displaysAsBook != asBook {
        let current = view.currentPage
        configure(view, coordinator: context.coordinator)
        if let current { view.go(to: current) }
      }
      if context.coordinator.previousTurn != turn {
        context.coordinator.previousTurn = turn
        if turn.forward {
          view.goToNextPage(nil)
        } else {
          view.goToPreviousPage(nil)
        }
      }
    }

    private var displayMode: PDFDisplayMode {
      if flow == .horizontal { return pair ? .twoUp : .singlePage }
      return pair ? .twoUpContinuous : .singlePageContinuous
    }

    private func configure(_ view: PDFView, coordinator: Coordinator) {
      let horizontal = flow == .horizontal
      if coordinator.horizontal != horizontal {
        view.usePageViewController(horizontal, withViewOptions: nil)
        coordinator.horizontal = horizontal
      }
      view.displayMode = displayMode
      view.displayDirection = flow == .horizontal ? .horizontal : .vertical
      view.displaysRTL = direction == .rtl
      view.displaysAsBook = pair && cover
      view.autoScales = true
    }
  }

  private struct ReaderTextLayoutStudy: View {
    @Binding var layout: StudyLayout
    var showsTitle = true
    @State private var selection: Int? = 2

    private struct Leaf: Identifiable { let id: Int }

    var body: some View {
      GeometryReader { geometry in
        let pair = layout.spread.usesTwoPages(width: geometry.size.width)
        let stride = pair ? 2 : 1
        let leaves = Swift.stride(from: 0, to: 12, by: stride).map { Leaf(id: $0) }
        VStack(spacing: AppSpacing.compact) {
          if showsTitle { Text("Text layout design study").font(AppType.identity) }
          LayoutStudyOptions(flow: $layout.flow, direction: $layout.direction, spread: $layout.spread)
          if layout.flow == .horizontal {
            FeaturePager(items: leaves, selection: $selection) { leaf in
              spreadView(leaf.id, paired: pair)
            }
            .environment(\.layoutDirection, layout.direction.layoutDirection)
          } else {
            ScrollView {
              LazyVStack(spacing: AppSpacing.compact) {
                ForEach(leaves) { leaf in
                  spreadView(leaf.id, paired: pair).id(leaf.id)
                }
              }
              .scrollTargetLayout()
            }
            .scrollPosition(id: $selection, anchor: .top)
            .environment(\.layoutDirection, layout.direction.layoutDirection)
          }
          HStack {
            Button("Previous page", systemImage: "chevron.backward") {
              selection = max(0, (selection ?? 0) - stride)
            }.disabled((selection ?? 0) == 0)
            Spacer()
            Text("Page \((selection ?? 0) + 1) of 12")
              .font(AppType.notice.monospacedDigit())
            Spacer()
            Button("Next page", systemImage: "chevron.forward") {
              selection = min(12 - stride, (selection ?? 0) + stride)
            }.disabled((selection ?? 0) >= 12 - stride)
          }
          .labelStyle(.iconOnly)
          .environment(\.layoutDirection, layout.direction.layoutDirection)
        }
        .padding(AppSpacing.block)
        .onChange(of: pair) {
          let current = selection ?? 0
          selection = pair ? current - current % 2 : current
        }
      }
      .background(AppColor.canvas)
    }

    private func spreadView(_ first: Int, paired: Bool) -> some View {
      HStack(spacing: AppSpacing.detail) {
        textPage(first)
        if paired && first + 1 < 12 { textPage(first + 1) }
      }
    }

    private func textPage(_ index: Int) -> some View {
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        Text("Chapter \(index / 3 + 1)").font(.headline)
        Text("The quiet tides leave small traces along the shore. The harbor bell marks the hours, and a small light appears on a boat.")
          .font(.body)
        Spacer(minLength: AppSpacing.block)
        Text("\(index + 1)").font(AppType.notice.monospacedDigit())
          .frame(maxWidth: .infinity, alignment: .center)
      }
      .environment(\.layoutDirection, .leftToRight)
      .padding(AppSpacing.block)
      .frame(maxWidth: .infinity)
      .frame(minHeight: 210)
      .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
    }
  }
#endif
