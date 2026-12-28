import PDFKit
import UIKit

@MainActor final class ReadingCopy {
  private let file: ReadingFile
  let source: LibraryMedia
  var url: URL { file.url }
  var temporary: Bool { file.temporary }
  lazy var original = url.pathExtension.lowercased() == "pdf" ? PDFDocument(url: url) : nil

  private init(_ file: ReadingFile, source: LibraryMedia) {
    self.file = file
    self.source = source
  }

  static func open(_ item: LibraryMedia, in space: MediaSpace) async throws -> ReadingCopy {
    if let downloads = space.bookDownloads, let url = try await downloads.file(for: item),
      let saved = downloads.savedItem(for: item) {
      return ReadingCopy(ReadingFile(url, temporary: false), source: saved)
    }
    let file = try await space.readingFiles.open(item) { [service = space.service] in
      try await service.document(item)
    }
    return ReadingCopy(file, source: item)
  }
}

struct BookSearchResults: Sendable {
  enum Excerpt: Sendable {
    case footnote(String)
    case scan
  }

  var pages: [Int] = []
  var excerpts: [Int: Excerpt] = [:]
  var candidates: [Int] = []
}

enum BookPublication: Sendable {
  case pdf(PDFPageIndex)
  case epub(EPUBBook)
  case comic(ComicBook)

  var legacyPages: [Int] {
    if case .epub(let book) = self, book.legacyPages.count < book.pages.count { return book.legacyPages }
    return []
  }

  static func open(_ url: URL, access: ReaderAccess?) async throws -> BookPublication {
    if let access, !(await access.isAccessible) { throw CancellationError() }
    switch url.pathExtension.lowercased() {
    case "pdf": return .pdf(PDFPageIndex(url: url, access: access))
    case "epub": return .epub(try await EPUBBook.open(url))
    case "cbz", "zip": return .comic(try await ComicBook.open(url))
    default: throw ClientError.invalidResponse
    }
  }

  func guide(updating old: BookGuide) async throws -> BookGuide {
    var guide = old
    switch self {
    case .pdf(let index):
      let (count, chapters) = try await index.outline()
      guide.update(count: count, chapters: chapters)
    case .epub(let book):
      var chapters: [BookGuide.Chapter] = []
      var previous: Int?
      for (offset, page) in book.pages.enumerated() where page.chapter != previous {
        chapters.append(.init(page: offset, title: page.title))
        previous = page.chapter
        if chapters.count == BookGuide.chapterLimit { break }
      }
      guide.update(count: book.pages.count, chapters: chapters, legacyPages: legacyPages)
    case .comic(let book):
      guide.update(count: book.pageCount, chapters: [])
    }
    return guide
  }

  @concurrent func matches(_ query: String) async throws -> BookSearchResults {
    switch self {
    case .pdf(let index): return try await index.matches(query)
    case .epub(let book):
      var result = BookSearchResults()
      for (index, page) in book.pages.enumerated() {
        try Task.checkCancellation()
        if page.title.localizedStandardContains(query) || page.text.localizedStandardContains(query) {
          result.pages.append(index)
        } else if let note = page.links.compactMap(\.body).first(where: { $0.localizedStandardContains(query) }) {
          result.pages.append(index)
          result.excerpts[index] = .footnote(note)
        }
      }
      return result
    case .comic: return BookSearchResults()
    }
  }
}

actor PDFPageIndex {
  private let url: URL
  private lazy var document = PDFDocument(url: url)
  private let thumbnails = NSCache<NSNumber, UIImage>()
  private var contentBounds: [Int: CGRect] = [:]
  private let access: ReaderAccess?
  private var cache: ScanCache? { access?.cache }
  private var scans = ScanWindow()
  private typealias Recognition = SharedMediaRead<ScannedPage, Error>
  private var recognizing: [Int: Recognition] = [:]

  #if DEBUG
    private var retryWaiting: (@Sendable () -> Void)?
    func observeRetry(_ waiting: @escaping @Sendable () -> Void) { retryWaiting = waiting }
  #endif

  init(url: URL, access: ReaderAccess? = nil) {
    self.url = url
    self.access = access
    thumbnails.totalCostLimit = 8 * 1024 * 1024
  }

  func outline() async throws -> (Int, [BookGuide.Chapter]) {
    try await checkAccess()
    guard let document, !document.isLocked, document.pageCount > 0 else {
      throw ClientError.invalidResponse
    }
    var chapters: [BookGuide.Chapter] = []
    var remaining = BookGuide.chapterLimit
    func append(_ parent: PDFOutline, depth: Int) {
      guard depth < 8 else { return }
      for index in 0..<parent.numberOfChildren {
        guard remaining > 0, !Task.isCancelled else { return }
        remaining -= 1
        guard let child = parent.child(at: index) else { continue }
        if let title = child.label,
          let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page,
          page.document === document, document.index(for: page) < document.pageCount {
          chapters.append(.init(page: document.index(for: page), title: title))
        }
        append(child, depth: depth + 1)
      }
    }
    if let root = document.outlineRoot { append(root, depth: 0) }
    if chapters.isEmpty { chapters = PDFContents.chapters(in: document) }
    return (document.pageCount, chapters)
  }

  private func checkAccess() async throws {
    if let access, !(await access.isAccessible) {
      for request in recognizing.values { request.cancel() }
      recognizing.removeAll()
      scans = ScanWindow()
      thumbnails.removeAllObjects()
      contentBounds.removeAll()
      throw CancellationError()
    }
    try Task.checkCancellation()
  }

  private func cached(_ index: Int, rotation: Int, searching: Bool = false) async throws -> ScannedPage? {
    if let existing = scans[index] {
      return existing.rotation == rotation ? existing : nil
    }
    guard let cache else { return nil }
    do {
      let saved = try await cache.read(at: index)
      try await checkAccess()
      if let existing = scans[index] { return existing.rotation == rotation ? existing : nil }
      guard let saved, saved.rotation == rotation else { return nil }
      scans.store(saved, at: index, searching: searching)
      return saved
    } catch is CancellationError { throw CancellationError() }
    catch {
      if searching { throw error }
      return nil
    }
  }

  func recognizedText(at index: Int) async throws -> String? {
    try await checkAccess()
    guard let page = document?.page(at: index), document?.allowsCopying == true else { return nil }
    let scan = try await cached(index, rotation: page.rotation)
    try await checkAccess()
    return scan?.text
  }

  func recognize(
    _ index: Int,
    using scan: @escaping @Sendable (CGImage, Int) async throws -> ScannedPage = ScannedPage.recognize
  ) async throws -> ScannedPage {
    try await checkAccess()
    guard let document, document.allowsCopying, (0..<document.pageCount).contains(index),
      let page = document.page(at: index) else { throw ClientError.invalidResponse }
    let cachedScan = try await cached(index, rotation: page.rotation)
    try await checkAccess()
    if let cachedScan { return cachedScan }
    while let pending = recognizing[index] {
      if pending.join() { return try await finish(pending, at: index) }
      #if DEBUG
        retryWaiting?()
        retryWaiting = nil
      #endif
      _ = await pending.result()
      if recognizing[index] === pending { recognizing[index] = nil }
      try await checkAccess()
      if let saved = scans[index], saved.rotation == page.rotation { return saved }
    }
    guard let image = ScannedPage.image(of: page) else { throw ClientError.invalidResponse }
    let read = Recognition(Task { [rotation = page.rotation] in
      try Task.checkCancellation()
      let text = try await scan(image, rotation)
      try await checkAccess()
      do { try await cache?.write(text, at: index) }
      catch is CancellationError { throw CancellationError() }
      catch {}
      try await checkAccess()
      scans.store(text, at: index)
      return text
    })
    recognizing[index] = read
    return try await finish(read, at: index)
  }

  private func finish(_ read: Recognition, at index: Int) async throws -> ScannedPage {
    let result = await read.result()
    if recognizing[index] === read { recognizing[index] = nil }
    try await checkAccess()
    return try result.get()
  }

  func setReaderPreference(_ preferred: Bool, for index: Int) async {
    guard (try? await checkAccess()) != nil, let page = document?.page(at: index),
      var scan = try? await cached(index, rotation: page.rotation), scan.readerPreferred != preferred,
      !scan.paragraphs.isEmpty else { return }
    scan.readerPreferred = preferred
    scans.store(scan, at: index)
    try? await cache?.write(scan, at: index)
  }

  func display(at index: Int) async -> ReaderLeaf.Display {
    guard (try? await checkAccess()) != nil, let page = document?.page(at: index) else { return .printed }
    if let content = ReaderPageContent(page) { return .text(content) }
    if document?.allowsCopying == true, let scan = try? await cached(index, rotation: page.rotation),
      scan.readerPreferred, !scan.paragraphs.isEmpty { return .recognized(scan.content) }
    return .printed
  }

  func croppedBounds(at index: Int) async -> CGRect? {
    guard (try? await checkAccess()) != nil else { return nil }
    if let result = contentBounds[index] { return result }
    guard !Task.isCancelled, let page = document?.page(at: index),
      let image = page.thumbnail(of: CGSize(width: 480, height: 640), for: .cropBox).cgImage
    else { return nil }
    let rect = PDFMargins.crop(PDFMargins.content(in: image), within: page.bounds(for: .cropBox),
      transform: page.transform(for: .cropBox))
    if contentBounds.count >= 128 { contentBounds.removeAll(keepingCapacity: true) }
    contentBounds[index] = rect
    return rect
  }

  func thumbnail(_ page: Int, large: Bool = false, trimmed: Bool = false) async -> CGImage? {
    guard (try? await checkAccess()) != nil else { return nil }
    let key = NSNumber(value: page * 4 + (large ? 2 : 0) + (trimmed ? 1 : 0))
    if let thumbnail = thumbnails.object(forKey: key) { return thumbnail.cgImage }
    guard let page = document?.page(at: page) else { return nil }
    let size = large ? CGSize(width: 480, height: 640) : CGSize(width: 126, height: 178)
    guard var image = page.thumbnail(of: size, for: .cropBox).cgImage else { return nil }
    if trimmed {
      let bounds = PDFMargins.content(in: image)
      let pixels = bounds.applying(.init(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
      image = image.cropping(to: pixels.integral) ?? image
    }
    thumbnails.setObject(UIImage(cgImage: image), forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }

  func matches(_ text: String) async throws -> BookSearchResults {
    try await checkAccess()
    guard let document, !document.isLocked, document.allowsCopying else { throw ClientError.invalidResponse }
    let stored = try await cache?.storedPages() ?? []
    var matches = BookSearchResults()
    for page in 0..<document.pageCount {
      try Task.checkCancellation()
      guard let (original, rotation) = autoreleasepool(invoking: {
        document.page(at: page).map { ($0.string ?? "", $0.rotation) }
      }) else { continue }
      if original.localizedStandardContains(text) {
        matches.pages.append(page)
      } else if (scans[page] != nil || stored.contains(page)),
        let scan = try await cached(page, rotation: rotation, searching: true) {
        if scan.text.localizedStandardContains(text) {
          matches.pages.append(page)
          matches.excerpts[page] = .scan
        }
      } else if matches.candidates.count < 12 && !PDFReadingText.canRead(original) {
        matches.candidates.append(page)
      }
      if page.isMultiple(of: 16) {
        await Task.yield()
        try await checkAccess()
      }
    }
    try await checkAccess()
    return matches
  }
}

private struct ScanWindow {
  private var pages: [Int: ScannedPage] = [:]
  private var bytes = 0

  subscript(index: Int) -> ScannedPage? { pages[index] }

  mutating func store(_ page: ScannedPage, at index: Int, searching: Bool = false) {
    let size = byteCount(page)
    let limit = 8 * 1024 * 1024
    guard size <= limit else { return }
    if let replaced = pages.removeValue(forKey: index) { bytes -= byteCount(replaced) }
    while bytes > limit - size || pages.count >= 2_048 {
      guard !searching, let victim = pages.keys.min(),
        let removed = pages.removeValue(forKey: victim) else { return }
      bytes -= byteCount(removed)
    }
    pages[index] = page
    bytes += size
  }

  private func byteCount(_ page: ScannedPage) -> Int {
    page.paragraphs.reduce(0) { $0 + $1.utf8.count }
  }
}
