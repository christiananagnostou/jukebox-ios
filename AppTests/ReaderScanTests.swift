import Synchronization
import UIKit
import XCTest
@testable import Jukebox

final class ReaderScanTests: XCTestCase {
  private func reader(_ owner: CatalogSnapshotAccess, revision: String? = "first") throws -> ReaderAccess {
    var item = LibraryMedia(id: "book", title: "Clouds", kind: .book, format: "pdf", libraryID: "shelf")
    item.revision = revision
    return try XCTUnwrap(ReaderAccess(item, access: owner))
  }

  private func publication(pages: Int = 1) async throws -> (URL, ScanCache) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
    let store = try LibraryStorage(directory: folder)
    let account = String(repeating: "a", count: 64)
    let access = CatalogSnapshotAccess(storage: store, account: account, lease: await store.lease(account: account))
    let cache = try XCTUnwrap(reader(access).cache)
    let file = folder.appendingPathComponent("blank.pdf")
    let document = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 90, height: 120))
    try document.writePDF(to: file) { context in
      for _ in 0..<pages { context.beginPage() }
    }
    return (file, cache)
  }

  func testReaderWithoutADiskRevisionStillRequiresAnActiveLibrary() async throws {
    let (file, cache) = try await publication()
    let access = try reader(cache.access, revision: nil)
    XCTAssertNil(access.cache)
    let pdf = PDFPageIndex(url: file, access: access)
    let visible = try await pdf.recognize(0) { _, rotation in
      ScannedPage(rotation: rotation, paragraphs: ["Local only"])
    }
    XCTAssertEqual(visible.text, "Local only")
    try await cache.access.storage.retainCatalogLibraries([], access: cache.access, section: .books)
    do {
      _ = try await pdf.recognizedText(at: 0)
      XCTFail("Displayed a memory-only result after revocation")
    } catch is CancellationError {}
    do {
      _ = try await BookPublication.open(file, access: access)
      XCTFail("Opened a new copy after revocation")
    } catch is CancellationError {}
  }

  func testRevocationBlocksWarmAndColdScansAndPreviouslySearchedText() async throws {
    let (file, cache) = try await publication(pages: 2)
    let pdf = try PDFPageIndex(url: file, access: reader(cache.access))
    try await cache.write(ScannedPage(rotation: 0, paragraphs: ["Clouds"], readerPreferred: true), at: 0)
    let hits = try await pdf.matches("Clouds")
    XCTAssertEqual(hits.pages, [0])
    try await cache.access.storage.retainCatalogLibraries(["other"], access: cache.access, section: .books)
    if case .recognized = await pdf.display(at: 0) { XCTFail("Displayed a removed book's scan") }
    for index in 0...1 {
      do {
        _ = try await pdf.recognize(index) { _, rotation in
          XCTFail("Started recognition after access ended")
          return ScannedPage(rotation: rotation, paragraphs: ["Clouds"])
        }
        XCTFail("Returned a scan after library removal")
      } catch is CancellationError {}
    }
    do {
      _ = try await pdf.matches("Clouds")
      XCTFail("Returned a previously restored result")
    } catch is CancellationError {}
  }

  func testRevocationDuringRecognitionDiscardsTheLateResult() async throws {
    let (file, cache) = try await publication()
    let pdf = try PDFPageIndex(url: file, access: reader(cache.access))
    let started = expectation(description: "Recognition began")
    let gate = AsyncStream<Void>.makeStream()
    let scan = Task {
      try await pdf.recognize(0) { _, rotation in
        started.fulfill()
        for await _ in gate.stream {}
        return ScannedPage(rotation: rotation, paragraphs: ["Too late"])
      }
    }
    await fulfillment(of: [started], timeout: 5)
    let store = cache.access.storage
    try await store.retainCatalogLibraries(["other"], access: cache.access, section: .books)
    gate.continuation.finish()
    do {
      _ = try await scan.value
      XCTFail("Delivered revoked text")
    } catch is CancellationError {}
    try await store.retainCatalogLibraries(["shelf"], access: cache.access, section: .books)
    let hits = try await pdf.matches("late")
    XCTAssertTrue(hits.pages.isEmpty)
    let saved = try await cache.read(at: 0)
    XCTAssertNil(saved)
  }

  func testSearchIncludesSavedPagesBeyondTheWarmTextLimit() async throws {
    let count = 150
    let (file, cache) = try await publication(pages: count)
    let access = try reader(cache.access)
    let pdf = PDFPageIndex(url: file, access: access)
    let text = String(repeating: "thunder ", count: 7500)
    for page in 0..<count {
      let scan = ScannedPage(rotation: 0, paragraphs: ["Clouds \(page)", text], readerPreferred: page == 0)
      try await cache.write(scan, at: page)
    }
    let hits = try await pdf.matches("Clouds")
    XCTAssertEqual(hits.pages.count, count)
    XCTAssertTrue(hits.candidates.isEmpty)
    XCTAssertEqual(hits.excerpts.count, count)
    let excerpt = try await pdf.recognizedText(at: 149)
    XCTAssertEqual(excerpt, "Clouds 149\n\n" + text)
    let last = try await pdf.matches("Clouds 149")
    XCTAssertEqual(last.pages, [149])
    await pdf.setReaderPreference(false, for: 0)
    let saved = try await cache.read(at: 0)
    XCTAssertEqual(saved?.readerPreferred, false)
    let reopened = PDFPageIndex(url: file, access: access)
    guard case .printed = await reopened.display(at: 0) else {
      return XCTFail("Showing recognized text after the reader switched to the printed page")
    }
  }

  func testRetryWaitsForAnUninterruptibleDecoderToExit() async throws {
    let (file, cache) = try await publication()
    let pdf = try PDFPageIndex(url: file, access: reader(cache.access))
    let started = expectation(description: "First pass started")
    let cancelling = expectation(description: "First pass cancelling")
    let requested = expectation(description: "Retry waiting on first pass")
    await pdf.observeRetry { requested.fulfill() }
    let gate = AsyncStream<Void>.makeStream()
    let decoder = Task { for await _ in gate.stream {} }
    let exited = Mutex(false)
    let obsolete = Task {
      try await pdf.recognize(0) { _, rotation in
        await withTaskCancellationHandler {
          started.fulfill()
          await decoder.value
        } onCancel: {
          cancelling.fulfill()
        }
        exited.withLock { $0 = true }
        return ScannedPage(rotation: rotation, paragraphs: ["Discard"])
      }
    }
    await fulfillment(of: [started], timeout: 5)
    obsolete.cancel()
    await fulfillment(of: [cancelling], timeout: 5)
    let retry = Task {
      try await pdf.recognize(0) { _, rotation in
        XCTAssertTrue(exited.withLock { $0 }, "Two decoders worked on one page")
        return ScannedPage(rotation: rotation, paragraphs: ["Latest"])
      }
    }
    await fulfillment(of: [requested], timeout: 5)
    gate.continuation.finish()
    let result = try await retry.value
    XCTAssertEqual(result.text, "Latest")
    do {
      _ = try await obsolete.value
      XCTFail("Delivered an obsolete result")
    } catch is CancellationError {}
  }

  func testLeavingTheLastScanCancelsItsWorkerAndRetryUsesOnlyTheNewText() async throws {
    let (file, _) = try await publication()
    let pdf = PDFPageIndex(url: file)
    let gate = AsyncStream<Void>.makeStream()
    let started = expectation(description: "Recognition began")
    let cancelled = expectation(description: "Recognition observed cancellation")
    let reading = Task {
      try await pdf.recognize(0) { _, rotation in
        await withTaskCancellationHandler {
          started.fulfill()
          for await _ in gate.stream {}
        } onCancel: {
          cancelled.fulfill()
        }
        return ScannedPage(rotation: rotation, paragraphs: ["Abandoned result"])
      }
    }
    await fulfillment(of: [started], timeout: 5)
    reading.cancel()
    await fulfillment(of: [cancelled], timeout: 5)
    gate.continuation.finish()
    do {
      _ = try await reading.value
      XCTFail("A cancelled scan was returned")
    } catch is CancellationError {}
    let result = try await pdf.recognize(0) { _, rotation in
      ScannedPage(rotation: rotation, paragraphs: ["A second pass"])
    }
    XCTAssertEqual(result.text, "A second pass")
    let cached = try await pdf.recognize(0) { _, _ in
      throw ClientError.invalidResponse
    }
    XCTAssertEqual(cached, result)
  }
}
