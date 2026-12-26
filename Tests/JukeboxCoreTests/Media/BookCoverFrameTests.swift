import CoreGraphics
import XCTest

@testable import JukeboxCore

final class BookCoverFrameTests: XCTestCase {
  private func page(_ art: CGRect, whiteTop: Bool = false) throws -> CGImage {
    let canvas = try XCTUnwrap(CGContext(data: nil, width: 216, height: 316,
      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 216, height: 316))
    canvas.setFillColor(gray: 0.3, alpha: 1)
    canvas.fill(art)
    if whiteTop {
      canvas.setFillColor(gray: 1, alpha: 1)
      canvas.fill(CGRect(x: 12, y: 266, width: 180, height: 42))
    }
    return try XCTUnwrap(canvas.makeImage())
  }

  func testUniformWhiteScannerFrameIsOnlyRemovedFromDisplayCopy() throws {
    let framed = try page(CGRect(x: 8, y: 8, width: 200, height: 300))
    let cropped = BookCoverFrame.display(framed)
    XCTAssertEqual([cropped.width, cropped.height], [200, 300])
    XCTAssertEqual([framed.width, framed.height], [216, 316])
    XCTAssertTrue(BookCoverFrame.display(cropped) === cropped)
  }

  func testWhiteCoverDesignsLargeMarginsAndAsymmetricEdgesRemainIntact() throws {
    for original in [
      try page(CGRect(x: 8, y: 8, width: 200, height: 300), whiteTop: true),
      try page(CGRect(x: 40, y: 56, width: 136, height: 204)),
      try page(CGRect(x: 8, y: 8, width: 180, height: 300)),
      try page(CGRect(x: 0, y: 0, width: 216, height: 316)),
      try page(CGRect(x: 8, y: 8, width: 200, height: 270)),
    ] {
      XCTAssertTrue(BookCoverFrame.display(original) === original)
    }
  }
}
