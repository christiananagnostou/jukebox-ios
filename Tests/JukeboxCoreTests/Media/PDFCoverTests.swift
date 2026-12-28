import CoreGraphics
import XCTest

@testable import JukeboxCore

@MainActor final class PDFCoverTests: XCTestCase {
  private let sample = LibraryMedia(id: "coast", title: "A shore", kind: .book, format: "pdf")

  private func catalog(_ transport: ScriptedHTTP) throws -> any MediaCatalogServing {
    try JellyfinClient(
      connection: Connection(
        server: ServerAddress("https://fixture.test/base"),
        userID: "listener", username: "Demo"),
      token: "test-token", deviceID: "sample", transport: transport)
  }

  private func rangeServer(_ bytes: Data) -> ScriptedHTTP {
    ScriptedHTTP { request in
      let raw = request.value(forHTTPHeaderField: "Range") ?? ""
      let ends = raw.dropFirst(6).split(separator: "-").compactMap { Int($0) }
      guard raw.hasPrefix("bytes="), ends.count == 2, 0 <= ends[0], ends[0] <= ends[1],
        ends[0] < bytes.count, ends[1] - ends[0] < PDFCover.blockSize
      else { return HTTPReply(data: Data(), status: 416) }
      let last = min(bytes.count, ends[1] + 1) - 1
      return HTTPReply(
        data: bytes.subdata(in: ends[0]..<(last + 1)), status: 206,
        contentRange: "bytes \(ends[0])-\(last)/\(bytes.count)")
    }
  }

  private func document(padding: Int, beforePage: Bool = false) -> Data {
    var bytes = Data("%PDF-1.4\n".utf8)
    var offsets = [Int]()
    func add(_ object: String) {
      offsets.append(bytes.count)
      bytes.append(Data("\(offsets.count) 0 obj\n\(object)\nendobj\n".utf8))
    }
    add("<< /Type /Catalog /Pages 2 0 R >>")
    add("<< /Type /Pages /Kids [3 0 R] /Count 1 >>")
    add("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] /Resources << >> /Contents 4 0 R >>")
    let filler = String(repeating: " ", count: padding)
    let ink = (beforePage ? filler : "") + "1 0 0 rg 0 0 300 400 re f"
    add("<< /Length \(ink.utf8.count) >>\nstream\n\(ink)\nendstream")
    if !beforePage { bytes.append(Data(filler.utf8)) }
    let xref = bytes.count
    bytes.append(Data("xref\n0 5\n0000000000 65535 f \n".utf8))
    for offset in offsets {
      bytes.append(Data(String(format: "%010d 00000 n \n", offset).utf8))
    }
    bytes.append(Data("trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
    return bytes
  }

  func testCoverReadsOverlapButRemainBounded() async throws {
    actor Meter: HTTPTransport {
      let data: Data
      var active = 0
      var peak = 0
      init(_ data: Data) { self.data = data }
      func send(_ request: URLRequest) async throws -> HTTPReply {
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(40))
        return HTTPReply(data: data, status: 200)
      }
    }
    let meter = Meter(document(padding: 0))
    let request = URLRequest(url: URL(string: "https://fixture.invalid/cover")!)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<8 {
        group.addTask { _ = try await PDFCover.remote(request, meter).image() }
      }
      try await group.waitForAll()
    }
    let peak = await meter.peak
    XCTAssertEqual(peak, 2)
  }

  func testReadsOnlyTheRequiredRangesOfALargePDF() async throws {
    let transport = rangeServer(document(padding: PDFCover.blockSize * 90))
    let cover = try await catalog(transport).pdfCover(sample)
    XCTAssertEqual(cover.width, 360)
    XCTAssertEqual(cover.height, 480)
    let pixels = try XCTUnwrap(cover.dataProvider?.data)
    let first = try XCTUnwrap(CFDataGetBytePtr(pixels))
    let center = first.advanced(by: (cover.height / 2) * cover.bytesPerRow + (cover.width / 2) * 4)
    XCTAssertEqual(Array(UnsafeBufferPointer(start: center, count: 3)), [255, 0, 0])
    let requests = await transport.requests
    XCTAssertGreaterThanOrEqual(requests.count, 2)
    XCTAssertLessThanOrEqual(requests.count, 4)
    XCTAssertEqual(Set(requests.compactMap { $0.value(forHTTPHeaderField: "Range") }).count,
      requests.count)
    for request in requests {
      XCTAssertEqual(request.url?.path, "/base/Items/coast/Download")
      XCTAssertNil(request.url?.query)
      XCTAssertNotNil(request.value(forHTTPHeaderField: "Authorization"))
      XCTAssertFalse(request.allowsConstrainedNetworkAccess)
    }
  }

  func testCoverBudgetStopsBeforeReturningAPartiallyPaintedPage() async throws {
    let transport = rangeServer(document(padding: PDFCover.blockSize * 22, beforePage: true))
    do {
      _ = try await catalog(transport).pdfCover(sample)
      XCTFail("An incomplete page must not be cached")
    } catch URLError.dataLengthExceedsMaximum {
    } catch ClientError.invalidResponse {
    }
    let requests = await transport.requests
    XCTAssertEqual(requests.count, PDFCover.maximumBlocks)
    let ranges = try requests.map { try XCTUnwrap($0.value(forHTTPHeaderField: "Range")) }
    XCTAssertEqual(Set(ranges).count, PDFCover.maximumBlocks)
  }

  func testSkipsServerArtworkOtherFormatsAndBadIDs() async throws {
    let transport = ScriptedHTTP(replies: [])
    let service = try catalog(transport)
    for other in [
      LibraryMedia(id: "supplied", title: "", kind: .book, imageTag: "poster", format: "pdf"),
      LibraryMedia(id: "other", title: "", kind: .book, format: "epub"),
      LibraryMedia(id: "story", title: "", kind: .audioBook),
      LibraryMedia(id: "../wrong", title: "", kind: .book, format: "pdf"),
    ] {
      do {
        _ = try await service.pdfCover(other)
        XCTFail("Expected a rejected thumbnail request")
      } catch {}
    }
    let requests = await transport.requests
    XCTAssertTrue(requests.isEmpty)
  }

  func testLocalAndSmallRemoteCoversMatch() async throws {
    let url = try XCTUnwrap(Bundle.module.url(
      forResource: "shores", withExtension: "pdf", subdirectory: "Fixtures"))
    let pdf = try Data(contentsOf: url)
    let service: any MediaCatalogServing = FixtureCatalog(source: url)
    let local = try await service.pdfCover(sample)
    let results = [
      HTTPReply(data: pdf, status: 200),
      HTTPReply(data: pdf, status: 206, contentRange: "bytes 0-\(pdf.count - 1)/\(pdf.count)"),
    ]
    for reply in results {
      let remote = try await catalog(ScriptedHTTP(replies: [reply])).pdfCover(sample)
      XCTAssertEqual(local.width, remote.width)
      XCTAssertEqual(local.height, remote.height)
      XCTAssertEqual(max(local.width, local.height), 480)
    }
  }

  func testCancelledPreviewStopsBeforeRequestingAnotherBlock() async throws {
    let transport = rangeServer(document(padding: PDFCover.blockSize * 4))
    let client = try catalog(transport)
    await transport.holdNext("Download")
    let render = Task { try await client.pdfCover(sample) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !(await transport.waiting), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    let waiting = await transport.waiting
    XCTAssertTrue(waiting)
    render.cancel()
    await transport.release()
    do {
      _ = try await render.value
      XCTFail("A cancelled cell cannot install a cover")
    } catch is CancellationError {}
    let calls = await transport.requests
    XCTAssertEqual(calls.count, 1)
  }

  func testBookContainerWhenThereAreNoMediaSources() async throws {
    let transport = ScriptedHTTP([(200, ["Items": [
      ["Id": "paper", "Type": "Book", "Container": "PDF", "Etag": "rev-1"],
      ["Id": "unknown", "Type": "Book"],
      ["Id": "novel", "Type": "Book", "Container": "EPUB"],
      ["Id": "provided", "Type": "Book", "Container": "PDF", "ImageTags": ["Primary": "photo"]],
    ]])])
    let library = MediaLibrary(id: "shelf", title: "Shelf", section: .books)
    let page = try await catalog(transport).mediaPage(MediaQuery(library: library), offset: 0)
    XCTAssertEqual(page.items.map(\.needsPDFCover), [true, true, false, false])
    let requests = await transport.requests
    let url = try XCTUnwrap(requests.first?.url)
    let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    let fields = try XCTUnwrap(params?.first { $0.name == "Fields" }?.value).split(separator: ",")
    XCTAssertTrue(fields.contains("Etag"))
    XCTAssertEqual(page.items.first?.revision, "rev-1")
    XCTAssertNil(page.items[1].revision)
  }

  func testMalformedOrUnauthorizedResponseCannotRender() async throws {
    let pdf = document(padding: 100)
    for reply in [
      HTTPReply(data: pdf, status: 403),
      HTTPReply(data: pdf, status: 206, contentRange: "bytes 1-\(pdf.count)/\(pdf.count + 1)"),
      HTTPReply(data: pdf, status: 206, contentRange: "bytes 0-9/10"),
      HTTPReply(data: Data("not a PDF".utf8), status: 200),
      HTTPReply(data: document(padding: PDFCover.blockSize + 4), status: 200),
    ] {
      let transport = ScriptedHTTP(replies: [reply])
      do {
        _ = try await catalog(transport).pdfCover(sample)
        XCTFail("Expected rejected response \(reply.status)")
      } catch {}
      let calls = await transport.requests
      XCTAssertEqual(calls.count, 1)
    }
  }
}
