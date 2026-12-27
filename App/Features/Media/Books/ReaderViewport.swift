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
  var zoom: Binding<PDFZoom>?
  var index: PDFPageIndex?
  var factor: Binding<Double>?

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
      view.index = index
      view.factor = factor
      view.zoom = zoom
      if zoom != nil {
        NotificationCenter.default.addObserver(
          view, selector: #selector(ReadingPDFView.scaleChanged),
          name: .PDFViewScaleChanged, object: view)
      }
      NotificationCenter.default.addObserver(
        context.coordinator, selector: #selector(Coordinator.changed),
        name: .PDFViewPageChanged, object: view)
    }
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    (view as? ReadingPDFView)?.zoom = zoom
    guard fixed == nil, let target = document.page(at: page), view.currentPage !== target else { return }
    context.coordinator.updating = true
    defer { context.coordinator.updating = false }
    view.go(to: target)
    view.setNeedsLayout()
  }

  @MainActor final class Coordinator: NSObject {
    let page: Binding<Int>
    var updating = false
    init(page: Binding<Int>) { self.page = page }

    @objc func changed(_ note: Notification) {
      guard !updating, let view = note.object as? PDFView, let doc = view.document,
        let current = view.currentPage else { return }
      let index = doc.index(for: current)
      view.setNeedsLayout()
      if index < doc.pageCount, index != page.wrappedValue { page.wrappedValue = index }
    }
  }
}

private final class ReadingPDFView: PDFView {
  var index: PDFPageIndex?
  var factor: Binding<Double>?
  var zoom: Binding<PDFZoom>? {
    didSet {
      if zoom?.wrappedValue != applied { setNeedsLayout() }
    }
  }
  private var applied: PDFZoom?
  private weak var displayedPage: PDFPage?
  private var size: CGSize = .zero
  private var pendingScale: Task<Void, Never>?
  private var pendingFit: Task<Void, Never>?
  private var content = CGRect.unitPage

  override func layoutSubviews() {
    super.layoutSubviews()
    hideIndicators(in: self)
    guard let choice = zoom?.wrappedValue, let page = currentPage,
      displayedPage !== page || size != bounds.size || applied != choice,
      bounds.width > 0, bounds.height > 0 else { return }
    pendingScale?.cancel()
    pendingFit?.cancel()
    let preserveCenter: Bool = if case .magnification = choice {
      displayedPage === page && size == bounds.size
    } else { false }
    size = bounds.size
    displayedPage = page
    applied = choice
    let number = document?.index(for: page)
    let source = index
    pendingFit = Task { [weak self] in
      let rect: CGRect = if choice == .trim, let number, let source {
        await source.margins(at: number)
      } else { .unitPage }
      guard !Task.isCancelled, let self else { return }
      defer { if !Task.isCancelled { pendingFit = nil } }
      guard currentPage === page else { return }
      content = rect
      layoutIfNeeded()
      guard !Task.isCancelled, let scales = scales(for: page) else { return }
      apply(choice, page: page, fit: scales.fit, width: scales.width, preserveCenter: preserveCenter)
    }
  }

  private func scales(for page: PDFPage) -> (fit: CGFloat, width: CGFloat)? {
    let box = page.bounds(for: displayBox)
    let width = page.rotation.isMultiple(of: 180) ? box.width : box.height
    let fit = scaleFactorForSizeToFit
    guard width.isFinite, width > 0, fit.isFinite, fit > 0 else { return nil }
    return (fit, bounds.width / width / content.width)
  }

  private func apply(_ choice: PDFZoom, page: PDFPage, fit: CGFloat, width: CGFloat, preserveCenter: Bool) {
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    let anchor = convert(center, to: page)
    autoScales = false
    minScaleFactor = fit
    maxScaleFactor = max(fit * 8, width)
    scaleFactor = choice.scale(fit: fit, width: width, maximum: maxScaleFactor)
    factor?.wrappedValue = scaleFactor / fit
    guard scaleFactor > fit * 1.01 else { return }
    layoutIfNeeded()
    guard let scroll = zoomScroll(in: self, center: center) else { return }
    let inset = scroll.adjustedContentInset
    let size = scroll.contentSize
    var offset = CGPoint(x: size.width * content.minX - inset.left, y: size.height * content.minY - inset.top)
    if preserveCenter {
      let location = convert(anchor, from: page)
      offset.x = scroll.contentOffset.x + location.x - center.x
      offset.y = scroll.contentOffset.y + location.y - center.y
    }
    offset.x = max(-inset.left, min(offset.x, size.width - scroll.bounds.width + inset.right))
    offset.y = max(-inset.top, min(offset.y, size.height - scroll.bounds.height + inset.bottom))
    scroll.setContentOffset(offset, animated: false)
  }

  private func zoomScroll(in parent: UIView, center: CGPoint) -> UIScrollView? {
    for child in parent.subviews {
      if let scroll = child as? UIScrollView, scroll.maximumZoomScale > scroll.minimumZoomScale,
        scroll.convert(scroll.bounds, to: self).contains(center) { return scroll }
      if let nested = zoomScroll(in: child, center: center) { return nested }
    }
    return nil
  }

  @objc func scaleChanged() {
    pendingScale?.cancel()
    guard pendingFit == nil, let zoom, size == bounds.size, let page = currentPage,
      displayedPage === page else { return }
    pendingScale = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(180))
      guard !Task.isCancelled, let self, window != nil, displayedPage === page,
        currentPage === page, size == bounds.size, applied == zoom.wrappedValue else { return }
      guard let (fit, width) = scales(for: page), scaleFactor.isFinite else { return }
      let expected = zoom.wrappedValue.scale(fit: fit, width: width, maximum: maxScaleFactor)
      guard abs(scaleFactor - expected) > fit * 0.01 else { return }
      let choice: PDFZoom = scaleFactor <= fit * 1.01 ? .page : .magnification(scaleFactor / fit)
      applied = choice
      factor?.wrappedValue = scaleFactor / fit
      zoom.wrappedValue = choice
    }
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
