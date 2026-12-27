import ImageIO
import XCTest
import zlib

@testable import JukeboxCore

@MainActor final class BookArchiveTests: XCTestCase {
  func testDeflateChecksDecodedLengthChecksumAndCallerLimit() throws {
    let body = Data(String(repeating: "On distant shores. ", count: 10).utf8)
    let compressed = Data([243, 207, 83, 72, 201, 44, 46, 73, 204, 43, 81, 40,
      206, 200, 47, 74, 45, 214, 83, 240, 31, 58, 66, 0])
    let url = try file([("chapter", body)], deflated: compressed)
    let archive = try BookArchive(url)
    XCTAssertEqual(try archive.data("chapter", limit: body.count), body)
    XCTAssertThrowsError(try archive.data("chapter", limit: body.count - 1))
    for invalid in [body.dropLast(), Data(repeating: 0, count: body.count)] {
      let bad = try BookArchive(file([("chapter", invalid)], deflated: compressed))
      XCTAssertThrowsError(try bad.data("chapter", limit: 1024))
    }
  }

  func testRejectsTruncationTraversalDuplicateAndMismatchedNames() throws {
    for path in ["../escape", "/comic", "root/../other", "a:b", "a\\b"] {
      let url = try file([(path, Data([1]))])
      XCTAssertThrowsError(try BookArchive(url))
    }
    let url = try file([("cover.jpg", Data([1])), ("cover.jpg", Data([2]))])
    XCTAssertThrowsError(try BookArchive(url))
    let original = try file([("safe", Data([1]))])
    var bytes = try Data(contentsOf: original)
    bytes[30] = 65
    try bytes.write(to: original)
    XCTAssertThrowsError(try BookArchive(original).data("safe", limit: 100))
    try bytes.dropLast().write(to: original)
    XCTAssertThrowsError(try BookArchive(original))
  }

  func testEPUBFollowsSpineAndReadsOnlyVisibleLocalText() async throws {
    let content = """
      <!DOCTYPE html><html xmlns="http://www.w3.org/1999/xhtml"><head><title>Discard</title></head>
      <body><h1>The <em>sun</em></h1><p>Ice&nbsp;and
        <strong>rain</strong>.</p>
      <script>ignored</script><div hidden="hidden">ignored</div><p>Wind &amp; sea.</p>
      </body></html>
      """
    let url = try publication(content)
    try BookArchive.validate(url, format: "epub")
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.chapter), [0, 1])
    XCTAssertEqual(book.pages.map(\.title), ["The sun", "Second"])
    XCTAssertEqual(book.pages.map(\.text), ["Ice and rain.\n\nWind & sea.", "A quiet morning."])
  }

  func testEPUBStableLocationsSplitLongUnbrokenTextWithoutDroppingCharacters() async throws {
    let content = String(repeating: "水", count: 4_000)
    let url = try publication("<html><body><h1>The lake</h1><p>\(content)</p></body></html>")
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.chapter), [0, 0, 0, 1])
    XCTAssertEqual(book.pages.dropLast().map(\.text).joined(), content)
    let reopened = try await EPUBBook.open(url)
    XCTAssertEqual(reopened.pages.map(\.text), book.pages.map(\.text))
  }

  func testEPUBKeepsIllustratedSectionsResolvesNavigationAndReturnsNoteText() async throws {
    let chapter = """
      <html><body><p>Before the voyage.</p><h2 id="shore">The coast</h2>
      <p>At the inlet<a href="notes.xhtml#light">[1]</a> the sky cleared.</p>
      <p><a href="https://invalid.example/book#unsafe">external</a></p></body></html>
      """
    let nav = """
      <html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc">
      <a href="main.xhtml">Departure</a><a href="main.xhtml#shore">Arrival</a>
      <a href="map.xhtml">Map</a><a href="missing.xhtml#no">Unreachable</a></nav></body></html>
      """
    let map = """
      <html xmlns:xlink="http://www.w3.org/1999/xlink"><body><svg><image xlink:href="cover.png"/></svg></body></html>
      """
    let notes = "<html><body><aside id='light'><p>Low tide at four.</p><p>Keep left.</p></aside></body></html>"
    let container = "<container><rootfile full-path='index.opf'/></container>"
    let package = """
      <package><manifest>
      <item media-type="application/xhtml+xml" href="toc.xhtml" id="nav" properties="nav"/>
      <item media-type="application/xhtml+xml" href="main.xhtml" id="story"/>
      <item media-type="application/xhtml+xml" href="map.xhtml" id="map"/>
      <item media-type="application/xhtml+xml" href="notes.xhtml" id="notes"/>
      </manifest><spine><itemref idref="map"/><itemref idref="story"/>
      <itemref idref="notes" linear="no"/></spine></package>
      """
    let url = try file([
      ("META-INF/container.xml", Data(container.utf8)), ("index.opf", Data(package.utf8)),
      ("main.xhtml", Data(chapter.utf8)), ("toc.xhtml", Data(nav.utf8)),
      ("map.xhtml", Data(map.utf8)), ("notes.xhtml", Data(notes.utf8)), ("cover.png", try png()),
    ])
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.title), ["Map", "Departure", "Arrival"])
    XCTAssertEqual(book.legacyPages, [1])
    let picture = await book.content(at: 0)
    XCTAssertEqual(picture.illustrations.count, 1)
    let thumbnail = await book.thumbnail(at: 0)
    XCTAssertNotNil(thumbnail)
    let section = await book.content(at: 2)
    let note = try XCTUnwrap(section.references.first)
    XCTAssertEqual(section.references.count, 1)
    XCTAssertEqual(note.label, "[1]")
    XCTAssertEqual(note.body, "Low tide at four.\n\nKeep left.")
    XCTAssertEqual((section.blocks[note.block].text as NSString).substring(with: note.range), "[1]")
  }

  func testNCXFragmentLinksNavigateAndAnInlineFootnoteStaysLocal() async throws {
    let toc = """
      <ncx><navMap>
      <navPoint><navLabel><text>Opening</text></navLabel><content src="../main.xhtml"/></navPoint>
      <navPoint><navLabel><text>Beacon</text></navLabel><content src="../main.xhtml#by%20sea"/></navPoint>
      <navPoint><navLabel><text>Outside</text></navLabel><content src="https://example.test/link"/></navPoint>
      </navMap></ncx>
      """
    let package = """
      <package><manifest>
      <item id="story" media-type="application/xhtml+xml" href="main.xhtml"/>
      <item id="old" media-type="application/x-dtbncx+xml" href="Contents/table.ncx"/>
      </manifest><spine toc="old"><itemref idref="story"/></spine></package>
      """
    let story = """
      <html><body><p>Go to the <a href="#by%20sea">beacon</a>.</p>
      <p id="by sea">Rock and water <a href="#n" role="doc-noteref">[8]</a>.</p>
      <aside id="n"><p>At the estuary.</p></aside>
      <p><a href="main.xhtml">Return</a></p></body></html>
      """
    let url = try file([
      ("META-INF/container.xml", Data("<container><rootfile full-path='book.opf'/></container>".utf8)),
      ("book.opf", Data(package.utf8)), ("Contents/table.ncx", Data(toc.utf8)), ("main.xhtml", Data(story.utf8)),
    ])
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.title), ["Opening", "Beacon"])
    guard case .page(1) = book.pages.first?.links.first?.target,
      case .page(0) = book.pages.last?.links.last?.target else { return XCTFail("Missing internal page link") }
    XCTAssertEqual(book.pages.last?.links.first?.body, "At the estuary.")
  }

  func testEPUBImageOnlyPageDoesNotReplaceFirstTextLocation() async throws {
    let url = try publication("<html><body><img src='coast.png' alt='A cove'/></body></html>",
      images: [("Texts/coast.png", try png())])
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.text), ["", "A quiet morning."])
    XCTAssertEqual(book.legacyPages, [1])
    let cover = await book.content(at: 0)
    XCTAssertEqual(cover.blocks.first?.text, "A cove")
    XCTAssertNotNil(cover.illustrations[0])
    let simple = await book.content(at: 0, simple: true)
    XCTAssertNotNil(simple.illustrations[0])
  }

  func testEPUBEmphasisPreservesUnicodeNestedRunsAndPlainTextFallback() async throws {
    let chapter = """
      <html><body><p>🌊 <b>High <em>tide</em></b> or <i>low</i>. Use <code>sample</code>.</p>
      <img src="sea.png" alt="Tide chart"/><p><a href="../OPS/second.xhtml">Continue</a></p></body></html>
      """
    let url = try publication(chapter, images: [("Texts/sea.png", try png())])
    let book = try await EPUBBook.open(url)
    let rich = await book.content(at: 0)
    let first = try XCTUnwrap(rich.blocks.first)
    XCTAssertEqual(first.text, "🌊 High tide or low. Use sample.")
    XCTAssertEqual(first.emphasis.map { (first.text as NSString).substring(with: $0.range) },
      ["High", "tide", "low", "sample"])
    XCTAssertEqual(first.emphasis.map(\.style), [.bold, [.bold, .italic], .italic, .code])
    XCTAssertEqual(rich.illustrations.count, 1)
    let simple = await book.content(at: 0, simple: true)
    XCTAssertTrue(simple.illustrations.isEmpty)
    XCTAssertTrue(simple.blocks.allSatisfy { $0.emphasis.isEmpty })
    XCTAssertEqual(simple.blocks.map(\.text), rich.blocks.map(\.text))
    XCTAssertEqual(simple.references.map(\.label), ["Continue"])
    XCTAssertEqual(simple.references.map(\.id), rich.references.map(\.id))
  }

  func testEPUBEmphasisSpanningPageBreakAndMissingIllustration() async throws {
    let word = String(repeating: "日", count: 2_000)
    let url = try publication("<html><body><p><strong>\(word)</strong></p><img src='missing.png'/></body></html>")
    let book = try await EPUBBook.open(url)
    for index in 0...1 {
      let page = await book.content(at: index)
      let first = try XCTUnwrap(page.blocks.first)
      XCTAssertEqual(first.emphasis.first?.range, NSRange(location: 0, length: first.text.utf16.count))
      XCTAssertEqual(first.emphasis.first?.style, .bold)
    }
    let last = await book.content(at: 1)
    XCTAssertEqual(last.blocks.last?.text, "Illustration unavailable")
    XCTAssertEqual(book.pages.prefix(2).map(\.text).joined(), word)
  }

  func testEPUBExcessEmphasisFallsBackToTextWithoutLosingLinks() async throws {
    let tags = String(repeating: "<b>x</b>", count: 32_769)
    let url = try publication("<html><body><a href='../OPS/second.xhtml'>Next</a><p>\(tags)</p></body></html>")
    let book = try await EPUBBook.open(url)
    let first = await book.content(at: 0)
    XCTAssertEqual(first.references.map(\.label), ["Next"])
    XCTAssertTrue(first.blocks.allSatisfy { $0.emphasis.isEmpty })
    XCTAssertEqual(book.pages.dropLast().map(\.text).joined(), "Next\n\n" + String(repeating: "x", count: 32_769))
  }

  func testEPUBKeepsStructureAndLoadsLocalImagesOnlyWhenReadingThePage() async throws {
    let chapter = """
      <html><body><h1>Morning</h1><p>First light<br/>on the water.</p>
      <h2>The harbour</h2><figure><img src="../Images/Fog%20line.png" alt="Mist over water"/>
      <figcaption>Taken at dawn.</figcaption></figure>
      <ol start="2"><li>Boats</li><li>Ships</li></ol><ul><li>Birds</li></ul></body></html>
      """
    let url = try publication(chapter, images: [("Images/Fog line.png", try png())])
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.title), ["Morning", "Second"])
    XCTAssertEqual(book.pages[0].text,
      "First light\n\non the water.\n\nThe harbour\n\nTaken at dawn.\n\nBoats\n\nShips\n\nBirds")
    let page = await book.content(at: 0)
    XCTAssertEqual(page.blocks.map(\.kind), [.paragraph, .heading, .image, .caption,
      .listItem, .listItem, .listItem])
    XCTAssertEqual(page.blocks.map(\.text), ["First light\non the water.", "The harbour",
      "Mist over water", "Taken at dawn.", "2. Boats", "3. Ships", "• Birds"])
    XCTAssertEqual(page.illustrations[2]?.width, 1_152)
    try Data().write(to: url)
    let missing = await book.content(at: 0)
    XCTAssertTrue(missing.illustrations.isEmpty)
    XCTAssertEqual(missing.blocks, page.blocks)
  }

  func testEPUBRejectsUnsafeIllustrationsAndBoundsPageDecodesWithoutMovingBookmarks() async throws {
    let images = String(repeating: "<img src='art.png' alt='Sea'/>", count: 20)
    let prefix = String(repeating: "水", count: 1_500)
    let body = """
      <html><body><p>\(prefix)</p><p>Evening</p>
      <img src='https://invalid.example/art.png' alt='Remote'/>
      <img src='../../Texts/art.png' alt='Traversal'/>
      <img src='bad.png' alt='Corrupt'/>
      <div hidden='hidden'><img src='art.png' alt='Hidden'/></div>\(images)</body></html>
      """
    let url = try publication(body, images: [("Texts/art.png", try png()), ("Texts/bad.png", Data([1]))])
    let book = try await EPUBBook.open(url)
    XCTAssertEqual(book.pages.map(\.text), [prefix, "Evening", "A quiet morning."])
    let page = await book.content(at: 1)
    XCTAssertEqual(page.blocks.prefix(4).map(\.text), ["Evening", "Remote", "Traversal", "Corrupt"])
    XCTAssertFalse(page.blocks.contains { $0.text == "Hidden" })
    XCTAssertEqual(page.blocks.filter { $0.kind == .image }.count, 16)
    XCTAssertEqual(Set(page.illustrations.keys), Set(4...16))
    XCTAssertLessThanOrEqual(page.illustrations.values.reduce(0) { $0 + $1.width * $1.height }, 2_500_000)
  }

  func testEPUBRejectsExternalPathsAndEntityDeclarations() async throws {
    let valid = "<html><body>Sample.</body></html>"
    let entity = "<!DOCTYPE html [<!ENTITY name 'Example'>]><html><body>&name;</body></html>"
    for url in [
      try publication(valid, href: "https://invalid.example/other"),
      try publication(valid, href: "../../Texts/sample.xhtml"),
      try publication(entity),
    ] {
      do {
        _ = try await EPUBBook.open(url)
        XCTFail("Invalid content was accepted.")
      } catch ClientError.invalidResponse {}
    }
  }

  func testComicNaturalOrderBoundedPageAndThumbnailAndIsolatedCorruption() async throws {
    let invalid = Data([1, 2, 3])
    let url = try file([
      ("10.png", invalid), ("2.png", try png()), ("__MACOSX/1.png", invalid),
      ("._cover.jpg", invalid), ("ComicInfo.xml", invalid),
    ])
    try BookArchive.validate(url, format: "cbz")
    XCTAssertThrowsError(try BookArchive.validate(url, format: "epub"))
    let book = try await ComicBook.open(url)
    XCTAssertEqual(book.pageCount, 2)
    let first = try await book.image(at: 0)
    XCTAssertEqual(first.width, 2048)
    let thumbnail = await book.thumbnail(at: 0)
    XCTAssertEqual(thumbnail?.width, 280)
    let cached = await book.thumbnail(at: 0)
    XCTAssertTrue(cached === thumbnail)
    for index in [-1, 1, 2] {
      let invalid = await book.thumbnail(at: index)
      XCTAssertNil(invalid)
    }
  }

  func testOfflineValidationRejectsUnsupportedAndMisleadingEntries() throws {
    let url = try file([("__MACOSX/1.jpg", Data([1])), ("notes.txt", Data([2]))])
    XCTAssertThrowsError(try BookArchive.validate(url, format: "cbz"))
    let bogus = try file([("1.PNG", Data([1])), ("META-INF/container.xml", Data([2]))])
    XCTAssertThrowsError(try BookArchive.validate(bogus, format: "cbz"))
    XCTAssertThrowsError(try BookArchive.validate(bogus, format: "epub"))
  }

  func testCancellingBeforeOpenSkipsArchiveRead() async throws {
    let missing = temporaryFixtureURL()
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await EPUBBook.open(missing)
    }
    do {
      _ = try await cancelled.value
      XCTFail("The cancelled lookup completed.")
    } catch is CancellationError {}
  }

  private func png() throws -> Data {
    let canvas = try XCTUnwrap(CGContext(
      data: nil, width: 2304, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let image = try XCTUnwrap(canvas.makeImage())
    let output = NSMutableData()
    let writer = try XCTUnwrap(
      CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(writer))
    return output as Data
  }

  private func publication(_ first: String, href: String = "../Texts/Part%201.xhtml#intro",
    images: [(String, Data)] = []) throws -> URL {
    let container = """
      <container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>
      """
    let package = """
      <package xmlns="http://www.idpf.org/2007/opf"><manifest>
      <item id="two" media-type="application/xhtml+xml" href="second.xhtml"/>
      <item id="one" media-type="application/xhtml+xml" href="\(href)"/>
      </manifest><spine><itemref idref="one"/><itemref linear="no" idref="bonus"/>
      <itemref idref="two"/></spine></package>
      """
    let second = "<html><head><title>Second</title></head><body>A quiet morning.</body></html>"
    return try file([
      ("META-INF/container.xml", Data(container.utf8)), ("OPS/book.opf", Data(package.utf8)),
      ("OPS/second.xhtml", Data(second.utf8)), ("Texts/Part 1.xhtml", Data(first.utf8)),
    ] + images)
  }

  private func file(_ entries: [(String, Data)], deflated: Data? = nil) throws -> URL {
    func word(_ value: Int) -> Data {
      var bytes = UInt16(value).littleEndian
      return withUnsafeBytes(of: &bytes) { Data($0) }
    }
    func long(_ value: Int) -> Data {
      var bytes = UInt32(value).littleEndian
      return withUnsafeBytes(of: &bytes) { Data($0) }
    }
    var files = Data()
    var index = Data()
    for (name, data) in entries {
      let offset = files.count
      let payload = deflated ?? data
      let checksum = data.withUnsafeBytes {
        crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))
      }
      var fields = word(20) + word(0) + word(deflated == nil ? 0 : 8) + long(0)
      fields += long(Int(checksum)) + long(payload.count) + long(data.count)
      fields += word(name.utf8.count) + word(0)
      files += long(0x04034b50) + fields + Data(name.utf8) + payload
      index += long(0x02014b50) + word(20) + fields
      index += word(0) + long(0) + long(0) + long(offset) + Data(name.utf8)
    }
    var end = long(0x06054b50) + long(0) + word(entries.count) + word(entries.count)
    end += long(index.count) + long(files.count) + word(0)
    let url = temporaryFixtureURL()
    try (files + index + end).write(to: url)
    return url
  }
}
