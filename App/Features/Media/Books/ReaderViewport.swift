import PDFKit
import SwiftUI

struct ReaderViewport<Content: View, Footer: View>: View {
  let hidden: Bool
  @ViewBuilder let content: () -> Content
  @ViewBuilder let footer: () -> Footer
  @State private var pageFrame: CGRect = .zero

  var body: some View {
    GeometryReader { proxy in
      let hold = hidden && proxy.size.width == pageFrame.width && pageFrame.height > 0
      VStack(spacing: 0) {
        content()
          .frame(height: hold ? pageFrame.height : nil)
          .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if !hidden { pageFrame = frame }
          }
        if !hidden { footer() }
      }
      .offset(y: hold ? pageFrame.minY - proxy.frame(in: .global).minY : 0)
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
