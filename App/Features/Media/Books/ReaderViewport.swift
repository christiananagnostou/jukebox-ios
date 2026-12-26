import PDFKit
import SwiftUI

struct ReaderViewport<Content: View, Footer: View>: View {
  let hidden: Bool
  @ViewBuilder let content: (EdgeInsets) -> Content
  @ViewBuilder let footer: () -> Footer
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var visibleFrame: CGRect = .zero

  var body: some View {
    GeometryReader { viewport in
      let safe = viewport.frame(in: .global)
      GeometryReader { canvas in
        let bounds = canvas.frame(in: .global)
        VStack(spacing: 0) {
          GeometryReader { slot in
            let current = slot.frame(in: .global)
            let page = hidden && current.width == visibleFrame.width ? visibleFrame : current
            let top = max(0, page.minY - bounds.minY)
            let bottom = max(0, bounds.maxY - page.maxY)
            content(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
              .frame(width: slot.size.width, height: bounds.height)
              .overlay(alignment: .top) { shade(.top, height: top) }
              .overlay(alignment: .bottom) { shade(.bottom, height: bottom) }
              .offset(y: bounds.minY - current.minY)
              .onChange(of: current, initial: true) { _, frame in
                if !hidden { visibleFrame = frame }
              }
          }
          if !hidden { footer() }
        }
        .padding(.top, max(0, safe.minY - bounds.minY))
        .padding(.bottom, max(0, bounds.maxY - safe.maxY))
      }
      .ignoresSafeArea(.container, edges: .vertical)
    }
  }

  private func shade(_ edge: VerticalEdge, height: CGFloat) -> some View {
    ReaderShade(edge: edge)
      .frame(height: height + AppSpacing.section)
      .opacity(hidden ? 0 : 1)
      .animation(reduced ? nil : AppMotion.feedback, value: hidden)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

private struct ReaderShade: View {
  let edge: VerticalEdge
  @Environment(\.accessibilityReduceTransparency) private var solid
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    if solid {
      AppColor.canvas.padding(edge == .top ? .bottom : .top, AppSpacing.section)
    } else {
      Rectangle()
        .fill(.regularMaterial)
        .overlay(AppColor.canvas.opacity(scheme == .dark ? 0.32 : 0.5))
        .mask {
          LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: 0.55),
            .init(color: .black.opacity(0.84), location: 0.72),
            .init(color: .black.opacity(0.28), location: 0.9),
            .init(color: .clear, location: 1),
          ], startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
        }
    }
  }
}

@MainActor @Observable final class ReaderWindow {
  private var leaves: [Int: ReaderLeaf] = [:]
  private var center: Int?

  func displayed(at page: Int) -> ReaderLeaf? {
    leaves[page] ?? center.flatMap { leaves[$0] }
  }

  var pages: [ReaderLeaf] { leaves.values.sorted { $0.id < $1.id } }

  func leaveReader() { center = nil }

  func show(_ page: Int, in book: BookPublication) async {
    let active: ReaderLeaf
    if let cached = leaves[page] {
      active = cached
    } else {
      active = await ReaderLeaf.load(page, book: book)
    }
    guard !Task.isCancelled else { return }
    leaves = leaves.filter { abs($0.key - page) <= 1 }
    leaves[page] = active
    center = page
  }

  func prepareNeighbors(in book: BookPublication, count: Int) async {
    guard let page = center else { return }
    for index in [page + 1, page - 1] where (0..<count).contains(index) && leaves[index] == nil {
      guard !Task.isCancelled else { return }
      let next = await ReaderLeaf.load(index, book: book)
      guard !Task.isCancelled, center == page else { return }
      leaves[index] = next
    }
  }
}

@MainActor final class ReaderLeaf: Identifiable {
  let id: Int
  let content: ReaderPageContent?
  let interaction = ReaderInteraction()
  weak var printed: PDFView?

  var isFixed: Bool { content == nil }

  var canTurn: Bool {
    guard let printed else { return !interaction.selecting }
    return printed.currentSelection == nil && printed.scaleFactor <= printed.scaleFactorForSizeToFit * 1.01
  }

  static func load(_ index: Int, book: BookPublication) async -> ReaderLeaf {
    await ReaderLeaf(index, content: book.readingPage(index))
  }

  private init(_ index: Int, content: ReaderPageContent?) {
    id = index
    self.content = content
  }
}

struct PDFPages: UIViewRepresentable {
  let document: PDFDocument
  @Binding var page: Int
  var fixed: ReaderLeaf?

  func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

  func makeUIView(context: Context) -> PDFView {
    let view = ReadingPDFView()
    view.backgroundColor = .clear
    view.displayMode = .singlePage
    view.displayDirection = .horizontal
    if fixed == nil { view.usePageViewController(true) }
    view.document = document
    view.autoScales = true
    if let initial = document.page(at: page) { view.go(to: initial) }
    if let fixed {
      fixed.printed = view
    } else {
      NotificationCenter.default.addObserver(
        context.coordinator, selector: #selector(Coordinator.changed),
        name: .PDFViewPageChanged, object: view)
    }
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    guard fixed == nil, let target = document.page(at: page), view.currentPage !== target else { return }
    context.coordinator.updating = true
    defer { context.coordinator.updating = false }
    view.go(to: target)
  }

  @MainActor final class Coordinator: NSObject {
    let page: Binding<Int>
    var updating = false
    init(page: Binding<Int>) { self.page = page }

    @objc func changed(_ note: Notification) {
      guard !updating, let view = note.object as? PDFView, let doc = view.document,
        let current = view.currentPage else { return }
      let index = doc.index(for: current)
      if index < doc.pageCount, index != page.wrappedValue { page.wrappedValue = index }
    }
  }
}

private final class ReadingPDFView: PDFView {
  override func layoutSubviews() {
    super.layoutSubviews()
    hideIndicators(in: self)
  }

  private func hideIndicators(in parent: UIView) {
    for child in parent.subviews {
      if let scroller = child as? UIScrollView, scroller.showsHorizontalScrollIndicator {
        scroller.showsHorizontalScrollIndicator = false
      }
      hideIndicators(in: child)
    }
  }
}
