import SwiftUI
import XCTest
@testable import Jukebox

final class HomeGuideTests: XCTestCase {
  @MainActor func testEveryRecoveryStateFitsNarrowAndMirroredLayouts() throws {
    let states: [HomeGuide.Reason] = [.empty, .hidden, .sparse, .unavailable, .libraryChanged("Fiction"),
      .libraryChanged(nil), .offline]
    for mode in MediaMode.allCases {
      for state in states {
        for size in [DynamicTypeSize.large, .accessibility2] {
          let width: CGFloat = size.isAccessibilitySize ? 320 : 402
          let action: (() -> Void)?
          switch state {
          case .hidden, .libraryChanged, .offline: action = nil
          default: action = {}
          }
          var heights: [CGFloat] = []
          for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let content = HomeGuide(state, mode: mode, action: action)
              .environment(\.horizontalSizeClass, .compact)
              .environment(\.dynamicTypeSize, size)
              .environment(\.layoutDirection, direction)
              .environment(\.displayScale, 3)
              .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: content)
            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
            var bounds: CGSize?
            renderer.render { size, _ in bounds = size }
            let measured = try XCTUnwrap(bounds)
            let context = "\(mode) \(state) \(size) \(direction)"
            XCTAssertEqual(measured.width, width, accuracy: 1 / 3, context)
            XCTAssertGreaterThanOrEqual(measured.height, 420, context)
            if !size.isAccessibilitySize { XCTAssertLessThan(measured.height, 698, context) }
            heights.append(measured.height)
          }
          XCTAssertEqual(heights[0], heights[1], accuracy: 1 / 3, "\(mode) \(state) \(size)")
        }
      }
    }
  }
}
