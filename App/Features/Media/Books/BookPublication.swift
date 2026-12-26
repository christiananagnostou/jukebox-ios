import PDFKit
import UIKit

@MainActor final class ReadingCopy {
  let url: URL
  let temporary: Bool
  lazy var original = url.pathExtension.lowercased() == "pdf" ? PDFDocument(url: url) : nil

  private init(_ url: URL, temporary: Bool) {
    self.url = url
    self.temporary = temporary
  }

  static func open(_ item: LibraryMedia, in space: MediaSpace) async throws -> ReadingCopy {
    if let url = try await space.bookDownloads?.file(for: item) {
      return ReadingCopy(url, temporary: false)
    }
    try Task.checkCancellation()
    return try await ReadingCopy(space.service.document(item), temporary: true)
  }

  deinit { if temporary { try? FileManager.default.removeItem(at: url) } }
}

enum BookPublication: Sendable {
  case pdf(PDFPageIndex)
  case epub(EPUBBook)
  case comic(ComicBook)

  static func open(_ url: URL) async throws -> BookPublication {
    switch url.pathExtension.lowercased() {
    case "pdf": return .pdf(PDFPageIndex(url: url))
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
      guide.update(count: book.pages.count, chapters: chapters)
    case .comic(let book):
      guide.update(count: book.pageCount, chapters: [])
    }
    return guide
  }

  @concurrent func matches(_ query: String) async throws -> [Int] {
    switch self {
    case .pdf(let index): return try await index.matches(query)
    case .epub(let book):
      var result: [Int] = []
      for (index, page) in book.pages.enumerated() {
        try Task.checkCancellation()
        if page.title.localizedStandardContains(query) || page.text.localizedStandardContains(query) {
          result.append(index)
        }
      }
      return result
    case .comic: return []
    }
  }

  enum Presentation: Sendable {
    case originalOnly, selectable, reader(ReaderPageContent)
  }

  func presentation(_ index: Int, mode: ReaderPreferences.Mode) async -> Presentation {
    switch self {
    case .pdf(let pdf): return await pdf.presentation(index, mode: mode)
    case .epub(let book): return .reader(await book.content(at: index))
    case .comic: return .originalOnly
    }
  }

  func thumbnail(_ page: Int) async -> CGImage? {
    switch self {
    case .pdf(let index): await index.thumbnail(page)
    case .comic(let book): await book.thumbnail(at: page)
    case .epub: nil
    }
  }
}

actor PDFPageIndex {
  private let url: URL
  private lazy var document = PDFDocument(url: url)
  private let thumbnails = NSCache<NSNumber, UIImage>()

  init(url: URL) {
    self.url = url
    thumbnails.totalCostLimit = 8 * 1024 * 1024
  }

  func outline() throws -> (Int, [BookGuide.Chapter]) {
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
        if let title = child.label, let page = child.destination?.page {
          chapters.append(.init(page: document.index(for: page), title: title))
        }
        append(child, depth: depth + 1)
      }
    }
    if let root = document.outlineRoot { append(root, depth: 0) }
    return (document.pageCount, chapters)
  }

  func presentation(_ index: Int, mode: ReaderPreferences.Mode) -> BookPublication.Presentation {
    guard !Task.isCancelled, let page = document?.page(at: index) else { return .originalOnly }
    if mode == .original {
      return PDFReadingText.canRead(page) ? .selectable : .originalOnly
    }
    guard let content = ReaderPageContent(page) else { return .originalOnly }
    return .reader(content)
  }

  func thumbnail(_ page: Int) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let key = NSNumber(value: page)
    if let thumbnail = thumbnails.object(forKey: key) { return thumbnail.cgImage }
    guard let page = document?.page(at: page) else { return nil }
    let preview = page.thumbnail(of: CGSize(width: 126, height: 178), for: .cropBox)
    if let image = preview.cgImage {
      thumbnails.setObject(preview, forKey: key, cost: image.bytesPerRow * image.height)
    }
    return preview.cgImage
  }

  func matches(_ text: String) async throws -> [Int] {
    guard let document, !document.isLocked else { throw ClientError.invalidResponse }
    var matches: [Int] = []
    for page in 0..<document.pageCount {
      try Task.checkCancellation()
      let contains = autoreleasepool {
        document.page(at: page)?.string?.localizedStandardContains(text) ?? false
      }
      if contains { matches.append(page) }
      if page.isMultiple(of: 16) { await Task.yield() }
    }
    return matches
  }
}
