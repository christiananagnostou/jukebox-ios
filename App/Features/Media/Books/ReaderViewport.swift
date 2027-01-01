import PDFKit
import SwiftUI

@MainActor @Observable final class ReaderWindow {
  private(set) var pages: [ReaderLeaf] = []
  private var center: Int?
  private var simple = false

  func displayed(at page: Int) -> ReaderLeaf? {
    pages.first { $0.id == page } ?? pages.first { $0.id == center }
  }

  func leaveReader() { center = nil }

  func show(_ page: Int, in book: BookPublication, count: Int, simple: Bool = false) async {
    guard (0..<count).contains(page) else { return }
    if self.simple != simple {
      self.simple = simple
      center = nil
      pages.removeAll()
    }
    let range = max(0, page - 1)...min(count - 1, page + 1)
    if center != page {
      pages = range.map { id in pages.first { $0.id == id } ?? ReaderLeaf(id) }
      center = page
    }
    await pages.first { $0.id == page }?.prepare(in: book, simple: simple)
  }

  func prepareNeighbors(in book: BookPublication) async {
    guard let page = center else { return }
    for index in [page + 1, page - 1] {
      guard !Task.isCancelled, center == page else { return }
      await pages.first { $0.id == index }?.prepare(in: book, simple: simple)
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

  func prepare(in book: BookPublication, simple: Bool) async {
    guard case .waiting = display else { return }
    let prepared: Display = switch book {
    case .pdf(let index): await index.display(at: id)
    case .epub(let publication): .text(await publication.content(at: id, simple: simple))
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

struct OriginalPDF: View {
  let document: PDFDocument
  let index: PDFPageIndex
  @Binding var page: Int
  @Binding var zoom: PDFZoom
  let jump: (Int) -> Void
  @State private var cropped: PDFDocument?
  @State private var pages: [ReaderLeaf] = []

  var body: some View {
    let selection = Binding<Int?>(get: { page }, set: { if let value = $0 { page = value } })
    FeaturePager(items: pages, selection: selection, canSwipe: {
      guard let view = pages.first(where: { $0.id == page })?.printed as? ReadingPDFView else { return false }
      return view.canTurn(at: zoom)
    }, prioritizeHorizontalSwipe: true, commit: .afterSlide) { leaf in
      if !zoom.trimmed {
        PDFPages(document: document, leaf: leaf, zoom: $zoom, jump: jump)
      } else if let cropped {
        CroppedPage(document: cropped, index: index, leaf: leaf, zoom: $zoom, jump: jump)
      }
    }
    .task(id: page) {
      guard !Task.isCancelled, (0..<document.pageCount).contains(page) else { return }
      if zoom.trimmed, cropped == nil {
        guard let url = document.documentURL, let copy = PDFDocument(url: url), !copy.isLocked
        else { zoom = .width; return }
        cropped = copy
      }
      pages = (max(0, page - 1)...min(document.pageCount - 1, page + 1)).map { number in
        pages.first { $0.id == number } ?? ReaderLeaf(number)
      }
    }
  }
}

private struct CroppedPage: View {
  let document: PDFDocument
  let index: PDFPageIndex
  let leaf: ReaderLeaf
  @Binding var zoom: PDFZoom
  let jump: (Int) -> Void
  @State private var ready = false

  var body: some View {
    Group {
      if ready {
        PDFPages(document: document, leaf: leaf, zoom: $zoom, jump: jump)
      } else {
        Color.clear
      }
    }
    .task(id: leaf.id) {
      let crop = await index.croppedBounds(at: leaf.id)
      guard !Task.isCancelled, let page = document.page(at: leaf.id) else { return }
      if let crop, !crop.isEmpty { page.setBounds(crop, for: .cropBox) }
      ready = true
    }
  }
}

struct PDFPages: UIViewRepresentable {
  let document: PDFDocument
  let leaf: ReaderLeaf
  var zoom: Binding<PDFZoom>?
  var jump: ((Int) -> Void)?

  func makeUIView(context: Context) -> PDFView {
    let view = ReadingPDFView()
    view.backgroundColor = .clear
    view.displayMode = .singlePage
    view.displayDirection = .horizontal
    if zoom != nil {
      view.displaysPageBreaks = false
      view.pageShadowsEnabled = false
    }
    view.document = document
    view.autoScales = true
    if let initial = document.page(at: leaf.id) { view.go(to: initial) }
    view.jump = jump
    if zoom != nil {
      view.zoom = zoom
      NotificationCenter.default.addObserver(
        view, selector: #selector(ReadingPDFView.scaleChanged),
        name: .PDFViewScaleChanged, object: view)
    }
    leaf.printed = view
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) {
    guard let view = view as? ReadingPDFView else { return }
    view.zoom = zoom
    view.jump = jump
  }
}

private final class ReadingPDFView: PDFView {
  var jump: ((Int) -> Void)?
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

  override func perform(_ action: PDFAction) {
    if let jump, let link = action as? PDFActionGoTo, let document, let from = currentPage,
      let to = link.destination.page, to.document === document, from !== to {
      return jump(document.index(for: to))
    }
    super.perform(action)
  }

  func canTurn(at choice: PDFZoom) -> Bool {
    guard currentSelection == nil, let page = currentPage, let scales = scales(for: page) else { return false }
    switch choice {
    case .page, .width, .trim:
      let fitted = choice == .page ? scales.fit : scales.width
      return scaleFactor <= fitted * 1.01
    case .magnification, .trimmedMagnification:
      return false
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    hideIndicators(in: self)
    guard let choice = zoom?.wrappedValue, let page = currentPage,
      displayedPage !== page || size != bounds.size || applied != choice,
      bounds.width > 0, bounds.height > 0 else { return }
    pendingScale?.cancel()
    pendingFit?.cancel()
    size = bounds.size
    displayedPage = page
    applied = choice
    pendingFit = Task { [weak self] in
      guard !Task.isCancelled, let self else { return }
      defer { if !Task.isCancelled { pendingFit = nil } }
      guard currentPage === page else { return }
      layoutIfNeeded()
      guard !Task.isCancelled, let scales = scales(for: page) else { return }
      apply(choice, fit: scales.fit, width: scales.width)
    }
  }

  private func scales(for page: PDFPage) -> (fit: CGFloat, width: CGFloat)? {
    let box = page.bounds(for: displayBox)
    let width = page.rotation.isMultiple(of: 180) ? box.width : box.height
    let fit = scaleFactorForSizeToFit
    guard width.isFinite, width > 0, fit.isFinite, fit > 0 else { return nil }
    return (fit, bounds.width / width)
  }

  private func apply(_ choice: PDFZoom, fit: CGFloat, width: CGFloat) {
    let center = CGPoint(x: bounds.midX, y: bounds.midY)
    autoScales = false
    maxScaleFactor = max(fit * 8, width)
    minScaleFactor = choice.trimmed ? width : fit
    scaleFactor = choice.scale(fit: fit, width: width, maximum: maxScaleFactor)
    guard scaleFactor > fit * 1.01 else { return }
    layoutIfNeeded()
    guard let scroll = zoomScroll(in: self, center: center) else { return }
    let inset = scroll.adjustedContentInset
    scroll.setContentOffset(CGPoint(x: -inset.left, y: -inset.top), animated: false)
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
      let choice: PDFZoom
      if zoom.wrappedValue.trimmed {
        choice = scaleFactor <= width * 1.01 ? .trim : .trimmedMagnification(scaleFactor / width)
      } else {
        choice = scaleFactor <= fit * 1.01 ? .page : .magnification(scaleFactor / fit)
      }
      applied = choice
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
