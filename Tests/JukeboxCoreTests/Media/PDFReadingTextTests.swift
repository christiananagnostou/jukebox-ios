import CoreText
import PDFKit
import XCTest

@testable import JukeboxCore

final class PDFReadingTextTests: XCTestCase {
  private let crop = CGRect(x: 0, y: 0, width: 500, height: 700)
  private let picture = CGRect(x: 60, y: 380, width: 295, height: 120)

  private func document(_ pages: [[PDFReadingText.Line]], image: CGImage? = nil) throws -> PDFDocument {
    let data = NSMutableData()
    var bounds = crop
    let consumer = try XCTUnwrap(CGDataConsumer(data: data))
    let pdf = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
    for lines in pages {
      pdf.beginPDFPage(nil)
      if let image { pdf.draw(image, in: picture) }
      for line in lines {
        pdf.textPosition = line.bounds.origin
        let font = CTFontCreateWithName("TimesNewRomanPSMT" as CFString, line.bounds.height, nil)
        let text = NSAttributedString(string: line.text,
          attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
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
    XCTAssertTrue(PDFReadingText.canRead(page))
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in nil })
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in [crop] })
    XCTAssertNil(PDFReadingText.blocks(on: page) { _ in Array(repeating: picture, count: 17) })
    page.rotation = 90
    XCTAssertFalse(PDFReadingText.canRead(page))
    XCTAssertNil(PDFReadingText.blocks(on: page))
    XCTAssertNil(PDFReadingText.blocks(on: try XCTUnwrap(book.page(at: 1))))
    for value in ["", "\n42", "bad\u{fffd} text", String(repeating: "a", count: 65_537)] {
      XCTAssertFalse(PDFReadingText.canRead(value))
    }
  }
}
