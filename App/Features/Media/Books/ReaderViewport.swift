import PDFKit
import SwiftUI

@MainActor @Observable final class ReaderWindow {
  private(set) var pages: [ReaderLeaf] = []
  private var center: Int?

  func displayed(at page: Int) -> ReaderLeaf? {
    pages.first { $0.id == page } ?? pages.first { $0.id == center }
  }

  func leaveReader() { center = nil }

  func show(_ page: Int, in book: BookPublication, count: Int) async {
    guard (0..<count).contains(page) else { return }
    let range = max(0, page - 1)...min(count - 1, page + 1)
    if center != page {
      pages = range.map { id in pages.first { $0.id == id } ?? ReaderLeaf(id) }
      center = page
    }
    await pages.first { $0.id == page }?.prepare(in: book)
  }

  func prepareNeighbors(in book: BookPublication) async {
    guard let page = center else { return }
    for index in [page + 1, page - 1] {
      guard !Task.isCancelled, center == page else { return }
      await pages.first { $0.id == index }?.prepare(in: book)
    }
  }
}

@MainActor @Observable final class ReaderLeaf: Identifiable {
  enum Display: Sendable {
    case waiting, printed, text(ReaderPageContent), recognized(ReaderPageContent)
  }

  let id: Int
  let interaction = ReaderInteraction()
  @ObservationIgnored weak var printed: PDFView?
  private(set) var display = Display.waiting

  var content: ReaderPageContent? {
    switch display {
    case .waiting, .printed: nil
    case .text(let page), .recognized(let page): page
    }
  }

  var isFixed: Bool { if case .printed = display { true } else { false } }
  var isRecognized: Bool { if case .recognized = display { true } else { false } }

  var canTurn: Bool {
    guard content == nil, let printed else { return !interaction.selecting }
    return printed.currentSelection == nil && printed.scaleFactor <= printed.scaleFactorForSizeToFit * 1.01
  }

  init(_ index: Int) { id = index }

  func prepare(in book: BookPublication) async {
    guard case .waiting = display else { return }
    let prepared: Display = switch book {
    case .pdf(let index): await index.display(at: id)
    case .epub(let publication): .text(await publication.content(at: id))
    case .comic: .printed
    }
    guard !Task.isCancelled, case .waiting = display else { return }
    display = prepared
  }

  func showText(_ page: ScannedPage) {
    guard !page.paragraphs.isEmpty else { return }
    display = .recognized(page.content)
  }

  func showOriginal() { display = .printed }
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
