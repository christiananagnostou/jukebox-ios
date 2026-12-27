import CoreText
import PDFKit
import XCTest

@testable import JukeboxCore

final class PDFReadingTextTests: XCTestCase {
  private let crop = CGRect(x: 0, y: 0, width: 500, height: 700)
  private let picture = CGRect(x: 60, y: 380, width: 295, height: 120)

  private func document(_ pages: [[PDFReadingText.Line]], image: CGImage? = nil, framed: Bool = false,
    borders: Bool = false)
    throws -> PDFDocument
  {
    let data = NSMutableData()
    var bounds = crop
    let consumer = try XCTUnwrap(CGDataConsumer(data: data))
    let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
    for lines in pages {
      pdf.beginPDFPage(nil)
      if borders {
        pdf.fill(CGRect(x: 0, y: 0, width: 12, height: crop.height))
        pdf.fill(CGRect(x: crop.maxX - 12, y: 0, width: 12, height: crop.height))
      }
      if let image { pdf.draw(image, in: picture) }
      if framed {
        pdf.setStrokeColor(gray: 0, alpha: 1)
        pdf.stroke(picture, width: 1.6)
      }
      for line in lines {
        pdf.textPosition = line.bounds.origin
        let name = line.code ? "Courier" : "TimesNewRomanPSMT"
        let font = CTFontCreateWithName(name as CFString, line.bounds.height, nil)
        let text = NSMutableAttributedString(string: line.text,
          attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        if let inline = line.text.range(of: "sampleValue") {
          let code = CTFontCreateWithName("Courier" as CFString, line.bounds.height, nil)
          text.addAttribute(NSAttributedString.Key(kCTFontAttributeName as String), value: code,
            range: NSRange(inline, in: line.text))
        }
        CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
      }
      pdf.endPDFPage()
    }
    pdf.closePDF()
    return try XCTUnwrap(PDFDocument(data: data as Data))
  }

  private func row(_ text: String, _ y: CGFloat, x: CGFloat = 48, size: CGFloat = 14,
    width: CGFloat = 385) -> PDFReadingText.Line {
    .init(text: text, bounds: CGRect(x: x, y: y, width: width, height: size))
  }

  func testReaderPreservesColumnOrderAndRefusesTabularData() {
    let pairs = (0..<8).flatMap { index in
      let y = CGFloat(600 - index * 18)
      return [
        row("The first column faces the sea.", y, width: 180),
        row("The other side faces the fields.", y, x: 265, width: 180),
      ]
    }
    let blocks = PDFReadingText.proseColumns(pairs, crop: crop) ?? []
    let text = blocks.map(\.text).joined(separator: " ")
    XCTAssertEqual(text, (Array(repeating: pairs[0].text, count: 8)
      + Array(repeating: pairs[1].text, count: 8)).joined(separator: " "))
    XCTAssertNil(PDFReadingText.proseColumns(pairs + [row("spanning title", 663)], crop: crop))
    let numbers = pairs.map { row("31, 37, 41", $0.bounds.minY, x: $0.bounds.minX, width: 180) }
    XCTAssertNil(PDFReadingText.proseColumns(numbers, crop: crop))
  }

  func testScannerBordersAllowOnlyCompleteTextAndRetainIllustrations() throws {
    let rows = (0..<9).map { row("The pier and the headland are visible at low tide.", CGFloat(322 - $0 * 24)) }
    let pdf = try document([rows], borders: true)
    let page = try XCTUnwrap(pdf.page(at: 0))
    let contents = try XCTUnwrap(ReaderPageContent(page))
    let text = try XCTUnwrap(page.string)
    XCTAssertTrue(ReaderPageContent.retainsBody(contents.blocks, of: text))
    XCTAssertFalse(ReaderPageContent.retainsBody(contents.blocks, of: text + text))
    let framed = try document([rows], framed: true, borders: true)
    let result = try XCTUnwrap(ReaderPageContent(try XCTUnwrap(framed.page(at: 0))))
    XCTAssertFalse(result.illustrations.isEmpty)
  }

  func testBorderRecoveryReusesVerifiedTextAndStillRequiresTheCompleteBody() throws {
    let lines = (1...9).map { row("Marker \($0) is visible from the pier at low tide.", CGFloat(550 - $0 * 26)) }
    let pdf = try document([lines, [row("Short page.", 500)]])
    let page = try XCTUnwrap(pdf.page(at: 0))
    var attempts: [[CGRect]] = []
    let blocks = PDFReadingText.blocks(on: page, images: { masks in
      attempts.append(masks)
      return [self.crop]
    }, withoutBorder: { masks in
      attempts.append(masks)
      return []
    })
    XCTAssertEqual(attempts.count, 2)
    XCTAssertEqual(attempts.first?.count, lines.count)
    XCTAssertEqual(attempts.first, attempts.last)
    let recovered = try XCTUnwrap(blocks)
    XCTAssertEqual(recovered, try XCTUnwrap(PDFReadingText.blocks(on: page)))
    XCTAssertTrue(ReaderPageContent.retainsBody(recovered, of: lines.map(\.text).joined()))
    let short = try XCTUnwrap(pdf.page(at: 1))
    XCTAssertNil(PDFReadingText.blocks(on: short, images: { _ in [self.crop] }, withoutBorder: { _ in [] }))
    XCTAssertNotNil(PDFReadingText.blocks(on: short, images: { _ in [] }, withoutBorder: { _ in
      XCTFail("Ordinary text should only need one artwork pass")
      return []
    }))
  }

  func testLinkedContentsUseOnlyLocalPDFPageDestinations() throws {
    let pdf = try document([[row("Harbour", 610), row("Lighthouse", 560)], [], []])
    let page = try XCTUnwrap(pdf.page(at: 0))
    for n in [1, 2] {
      let target = try XCTUnwrap(pdf.page(at: n))
      let annotation = PDFAnnotation(bounds: CGRect(x: 43, y: 656 - 50 * n, width: 160, height: 24),
        forType: .link, withProperties: nil)
      annotation.action = PDFActionGoTo(destination: PDFDestination(page: target, at: .zero))
      page.addAnnotation(annotation)
    }
    XCTAssertEqual(PDFContents.chapters(in: pdf), [.init(page: 1, title: "Harbour"), .init(page: 2, title: "Lighthouse")])
  }

  @MainActor func testOnDeviceTextFromPageImageIsSelectableAndSearchable() async throws {
    let original = try document([[row("The lighthouse", 620, size: 36), row("Harbour station", 550, size: 36)]])
    let bitmap = try XCTUnwrap(ScannedPage.image(of: XCTUnwrap(original.page(at: 0))))
    let scan = try await ScannedPage.recognize(bitmap, rotation: 0)
    XCTAssertTrue(scan.text.localizedStandardContains("lighthouse"))
    XCTAssertTrue(scan.content.blocks.contains { $0.text.localizedStandardContains("station") })
  }

  func testPrintedIndexKeepsReferencesInColumnOrderAndSubentriesIndented() throws {
    let entries = [
      "Beaches, 32, 32", "at dusk, 36", "Clouds, 51,", "52–53", "Ferries, 71", "Foam, 72",
      "Islands, 81", "Mist, 90", "Sand, 115", "Shells, 125", "Tides, 131", "Zephyrs, 152",
    ]
    var lines = [row("Index", 650, size: 26)]
    for (offset, text) in entries.enumerated() {
      let indent: CGFloat = [1, 3].contains(offset) ? 20 : 0
      let x: CGFloat = offset < 6 ? 50 : 257
      lines.append(row(text, 570 - 20 * CGFloat(offset % 6), x: x + indent))
    }
    lines.append(row("185", 25, size: 10))
    let book = try document([lines])
    let page = try XCTUnwrap(book.page(at: 0))
    let content = try XCTUnwrap(ReaderPageContent(page))
    let expected = ["Index", "Beaches, 32, 32", "at dusk, 36", "Clouds, 51, 52–53"] + entries.dropFirst(4)
    XCTAssertEqual(content.blocks.map(\.text), Array(expected))
    XCTAssertEqual(content.blocks.prefix(3).map(\.kind), [.heading, .listItem, .subentry])
    XCTAssertTrue(content.illustrations.isEmpty)
  }

  func testIndexRequiresTwoClearColumnsOfReferences() throws {
    let left = (0..<6).map { row("Rock, 8", 550 - 18 * CGFloat($0), width: 135) }
    let right = (0..<6).map { row("Some prose", 550 - 18 * CGFloat($0), x: 250, width: 135) }
    XCTAssertNil(PDFReadingText.indexColumns(left + right))
    let entries = right.map { row("Sand, 11", $0.bounds.minY, x: 250, width: 130) }
    XCTAssertNotNil(PDFReadingText.indexColumns(left + entries))
    XCTAssertNil(PDFReadingText.indexColumns(left + entries + [row("Spanning, 10", 420)]))
    XCTAssertNil(PDFReadingText.indexColumns(left + entries + [row("Hidden, 9", 459, width: 135)]))
    XCTAssertNil(PDFReadingText.indexColumns(left + entries + [row("", 420, width: 110)]))
  }

  func testPrintedFolioIsNotAppendedToTheLastSentence() throws {
    let url = try XCTUnwrap(Bundle.module.url(
      forResource: "shores", withExtension: "pdf", subdirectory: "Fixtures"))
    let book = try XCTUnwrap(PDFDocument(url: url))
    for index in 0..<book.pageCount {
      let page = try XCTUnwrap(book.page(at: index))
      let content = try XCTUnwrap(ReaderPageContent(page))
      XCTAssertEqual(content.blocks.map(\.kind), [.heading, .paragraph, .image])
      XCTAssertEqual(content.blocks[1].text, "Notes from the coast / A. Rowan")
      let image = try XCTUnwrap(content.illustrations[2])
      XCTAssertEqual(image.width, 1152)
      XCTAssertEqual(Double(image.height) / Double(image.width), 0.79, accuracy: 0.02)
    }
  }

  func testRendersPlacedRasterAndEquationWithTheirCaptionInPageOrder() throws {
    let bitmap = try XCTUnwrap(CGContext(data: nil, width: 30, height: 12, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    bitmap.setFillColor(red: 0.1, green: 0.4, blue: 0.7, alpha: 1)
    bitmap.fill(CGRect(x: 0, y: 0, width: 30, height: 12))
    let book = try document([[
      row("A calm sea.", 570), row("Figure 1. Water", 350, size: 12), row("x = 2y", 250),
      row("The end.", 145), row("27", 24, size: 10),
    ]], image: try XCTUnwrap(bitmap.makeImage()))
    let content = try XCTUnwrap(ReaderPageContent(try XCTUnwrap(book.page(at: 0))))
    XCTAssertEqual(content.blocks.map(\.kind), [.paragraph, .image, .caption, .equation, .paragraph])
    XCTAssertEqual(content.illustrations.keys.sorted(), [1, 3])
    let frame = try XCTUnwrap(content.blocks.first { $0.kind == .image }?.bounds)
    XCTAssertEqual(frame.midY, picture.midY, accuracy: 2)
    XCTAssertEqual(frame.width, picture.width, accuracy: 6)
    XCTAssertEqual(content.blocks.last?.text, "The end.")
  }

  func testDetachesRunningTitleAndFolioWhileKeepingIllustrationCaptionAndEquationInOrder() throws {
    let pages = (1...2).map { number in
      [
        row("Reflections / \(number)", 670, size: 11), row("A good day at sea", 610, size: 22),
        row("A curious fox slowly stared at the sea with a huge toothy grin", 580),
        row("as the last ships sailed.", 562), row("An indented paragraph.", 544, x: 65),
        row("Figure 1. The sun", 360, size: 12), row("1. Count the sails.", 330),
        row("2. Count the ships.", 310), row("E = mc²", 220, x: 190),
        row("Another paragraph with  42    spaces.", 130), row("Page \(number) of 2", 30, size: 10),
      ]
    }
    let book = try document(pages)
    for index in 0..<book.pageCount {
      let page = try XCTUnwrap(book.page(at: index))
      let blocks = try XCTUnwrap(PDFReadingText.blocks(on: page) { masks in
        XCTAssertEqual(masks.count, pages[index].count)
        return [picture]
      })
      XCTAssertEqual(blocks.map(\.kind), [.heading, .paragraph, .paragraph, .image,
        .caption, .listItem, .listItem, .equation, .paragraph])
      XCTAssertEqual(blocks.first?.text, "A good day at sea")
      XCTAssertEqual(blocks.dropFirst().first?.text,
        "A curious fox slowly stared at the sea with a huge toothy grin as the last ships sailed.")
      XCTAssertEqual(blocks.first { $0.kind == .image }?.bounds, picture)
      XCTAssertTrue(blocks.first { $0.kind == .equation }?.bounds.contains(CGPoint(x: 191, y: 220)) == true)
      XCTAssertEqual(blocks.last?.text, "Another paragraph with 42 spaces.")
    }
  }

  func testSeparatedRunningTitleAndNumberDoNotDisableBodyText() throws {
    let pages = (1...3).map { n in
      [row("At the estuary", 668, size: 10), row(String(n), 668, x: 448, size: 10),
        row("A gull rose from the breakwater.", 570),
        row("The horizon cleared.", 500)]
    }
    let book = try document(pages)
    for i in 0..<3 {
      let page = try XCTUnwrap(book.page(at: i))
      let content = try XCTUnwrap(ReaderPageContent(page))
      XCTAssertEqual(content.blocks.map(\.text), ["A gull rose from the breakwater.", "The horizon cleared."])
    }
  }

  func testLabelsInsideArtworkStayInTheirFigureWithSurroundingProse() throws {
    let book = try document([[
      row("Watch where the light falls.", 550), row("North", 472), row("South", 399),
      row("The path changes here.", 302),
    ]])
    let page = try XCTUnwrap(book.page(at: 0))
    let blocks = try XCTUnwrap(PDFReadingText.blocks(on: page) { _ in [picture] })
    XCTAssertEqual(blocks.map(\.kind), [.paragraph, .image, .paragraph])
    XCTAssertTrue(blocks.first { $0.kind == .image }?.bounds.contains(picture) == true)
    XCTAssertEqual(blocks.last?.text, "The path changes here.")
  }

  func testCodeInsideAFrameRemainsSelectableWithIndentation() throws {
    func code(_ text: String, _ y: CGFloat, x: CGFloat = 80) -> PDFReadingText.Line {
      var run = row(text, y, x: x, size: 12)
      run.code = true
      return run
    }
    let book = try document([[
      row("Count the lights.", 560), code("if day {", 470),
      code("count = 3", 454, x: 94.4), code("}", 438),
      row("The tide is low.", 290),
    ]], framed: true)
    let content = try XCTUnwrap(ReaderPageContent(try XCTUnwrap(book.page(at: 0))))
    XCTAssertEqual(content.blocks.map(\.kind), [.paragraph, .code, .paragraph])
    XCTAssertEqual(content.blocks.first { $0.kind == .code }?.text, "if day {\n  count = 3\n}")
    XCTAssertTrue(content.illustrations.isEmpty)
  }

  func testNumberedCodeRunsRemainPartOfTheirListings() throws {
    var lines: [PDFReadingText.Line] = []
    for index in 0..<20 {
      let y = CGFloat(620 - index * 18)
      for var line in [row(String(120 + index), y, size: 12), row("let level = 1", y, x: 103, size: 12)] {
        line.code = true
        lines.append(line)
      }
    }
    let book = try document([lines])
    let page = try XCTUnwrap(book.page(at: 0))
    let content = try XCTUnwrap(ReaderPageContent(page))
    let text = content.blocks.filter { $0.kind == .code }.map(\.text).joined(separator: "\n")
    let rows = text.split(separator: "\n")
    XCTAssertEqual(rows.count, 20)
    for (index, line) in rows.enumerated() {
      XCTAssertTrue(line.hasPrefix(String(120 + index)))
      XCTAssertTrue(line.hasSuffix("let level = 1"))
    }
    XCTAssertTrue(content.illustrations.isEmpty)
  }

  func testInlineVariableDoesNotTurnASentenceIntoCode() throws {
    let sentence = "Read the sampleValue for today."
    let book = try document([[row(sentence, 550)]])
    let page = try XCTUnwrap(book.page(at: 0))
    let content = try XCTUnwrap(ReaderPageContent(page))
    XCTAssertEqual(content.blocks.map(\.kind), [.paragraph])
    XCTAssertEqual(content.blocks.first?.text, sentence)
  }

  func testSolidShadingKeepsProseSelectable() throws {
    let bitmap = try XCTUnwrap(CGContext(data: nil, width: 100, height: 50, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    bitmap.setFillColor(gray: 0.83, alpha: 1)
    bitmap.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
    let lines = ["A quiet day", "The tide was high.", "A gull flew east."].enumerated().map { index, text in
      row(text, CGFloat(475 - 28 * index), x: 83)
    }
    let book = try document([lines], image: try XCTUnwrap(bitmap.makeImage()))
    let page = try XCTUnwrap(book.page(at: 0))
    let content = try XCTUnwrap(ReaderPageContent(page))
    XCTAssertEqual(content.blocks.map(\.text), lines.map(\.text))
    XCTAssertTrue(content.illustrations.isEmpty)
  }

  func testNumbersAndShortWordsAreNotAutomaticallyFolios() throws {
    let labels = ["1984", "mix", "I", "Chapter 1", "Chapter 2"]
    let book = try document(labels.map { [row($0, 670, size: 20), row("On the quay", 560)] })
    for (index, label) in labels.enumerated() {
      let page = try XCTUnwrap(book.page(at: index))
      XCTAssertEqual(PDFReadingText.blocks(on: page)?.first?.text, label)
    }
  }

  func testParagraphBreaksHardAndSoftHyphensAndUnspacedScripts() {
    let lines = [
      row("The sea", 610), row("wall.", 592), row("A long-", 550), row("lived sea\u{00ad}", 532),
      row("bird.", 514), row("Wind.", 496, x: 66), row("潮", 445), row("水", 427),
    ]
    XCTAssertEqual(PDFReadingText.compose(lines, crop: crop)?.map(\.text),
      ["The sea wall.", "A long-lived seabird.", "Wind.", "潮水"])
  }

  func testShortLinesStaySeparateAndHangingListTextStaysTogether() {
    let lines = [
      row("A thin sail", 610, width: 108), row("on a dark sea", 592, width: 112),
      row("• Count the ships on the long horizon", 550), row("before twilight.", 532, x: 70),
      row("• Count the stars.", 514),
    ]
    XCTAssertEqual(PDFReadingText.compose(lines, crop: crop)?.map(\.text),
      ["A thin sail\non a dark sea", "• Count the ships on the long horizon before twilight.",
        "• Count the stars."])
  }

  func testDeclinesIncompleteOverlappingRotatedAndUnusablePages() throws {
    let book = try document([[row("A complete page.", 670)],
      [row("Left column", 580), row("Right column", 580, x: 300)]])
    let page = try XCTUnwrap(book.page(at: 0))
    XCTAssertEqual(PDFReadingText.blocks(on: page)?.map(\.text), ["A complete page."])
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in nil })
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in [crop] })
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in Array(repeating: picture, count: 17) })
    page.rotation = 90
    XCTAssertNil(PDFReadingText.blocks(on: page))
    XCTAssertNil(PDFReadingText.blocks(on: try XCTUnwrap(book.page(at: 1))))
    for value in ["", "\n42", "bad\u{fffd} text", String(repeating: "a", count: 65_537)] {
      XCTAssertFalse(PDFReadingText.canRead(value))
    }
  }
}
