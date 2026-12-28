import SwiftUI
import UIKit
import XCTest
@testable import Jukebox

final class CoverArtTests: XCTestCase {
  @MainActor func testResizingAndClippingReuseOnlyTheCurrentImage() throws {
    let bounds = CGRect(x: 0, y: 0, width: 32, height: 32)
    func image(_ color: UIColor) -> Data {
      UIGraphicsImageRenderer(size: bounds.size).pngData { context in
        color.setFill()
        context.fill(bounds)
      }
    }
    func cover(_ data: Data?, radius: CGFloat = 0) -> some View {
      ZStack {
        CoverArt(data: data, demo: false, cornerRadius: radius).measuredPlayerArtwork()
      }
    }
    let first = image(.red)
    let second = image(.blue)
    let run = UUID()
    CoverArt.beginMeasurement(run)
    defer { CoverArt.endMeasurement(run) }
    let host = UIHostingController(rootView: cover(nil))
    host.safeAreaRegions = []
    let view = try XCTUnwrap(host.view)
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    let parent = try XCTUnwrap(scene?.keyWindow?.rootViewController)
    view.frame = CGRect(x: 0, y: 0, width: 48, height: 48)
    parent.addChild(host)
    parent.view.addSubview(view)
    host.didMove(toParent: parent)
    defer {
      host.willMove(toParent: nil)
      view.removeFromSuperview()
      host.removeFromParent()
    }

    func layout(_ side: CGFloat) throws -> Int {
      view.frame = CGRect(x: 0, y: 0, width: side, height: side)
      view.setNeedsLayout()
      view.layoutIfNeeded()
      return try XCTUnwrap(CoverArt.measurement(run)).images
    }

    XCTAssertEqual(try layout(48), 0)
    host.rootView = cover(first)
    let initial = try layout(48)
    XCTAssertGreaterThan(initial, 0)
    XCTAssertEqual(try layout(128), initial)
    for radius in [CGFloat(12), 6, 0, 12] {
      host.rootView = cover(first, radius: radius)
      XCTAssertEqual(try layout(128), initial)
    }
    host.rootView = cover(second, radius: 12)
    let changed = try layout(128)
    XCTAssertGreaterThan(changed, initial)
    host.rootView = cover(nil)
    XCTAssertEqual(try layout(128), changed)
    host.rootView = cover(second)
    XCTAssertGreaterThan(try layout(128), changed)
  }
}
