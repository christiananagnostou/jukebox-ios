import XCTest
@testable import Jukebox

final class FeaturePagerTests: XCTestCase {
  func testACompletedSlideCannotFireTwiceOrOverwriteANewerPageJump() {
    var landing = PageLanding<Int>()
    let token = landing.begin(from: 3, to: 4)
    XCTAssertEqual(landing.finish(token, selected: 3), .select(4))
    XCTAssertEqual(landing.finish(token, selected: 3), .obsolete)

    let interrupted = landing.begin(from: 4, to: 5)
    for selected in [9, nil] as [Int?] {
      let old = landing.begin(from: 4, to: 5)
      XCTAssertEqual(landing.finish(interrupted, selected: 4), .obsolete)
      XCTAssertEqual(landing.finish(old, selected: selected), .reset)
      XCTAssertEqual(landing.finish(old, selected: 4), .obsolete)
    }
  }

  func testAnInterruptedTurnCanFinishBeforeTheNextSwipeInEitherDirection() {
    for direction in [-1, 1] {
      var landing = PageLanding<Int>()
      let first = landing.begin(from: 7, to: 7 + direction)
      XCTAssertEqual(landing.finish(selected: 7), .select(7 + direction))
      let next = landing.begin(from: 7 + direction, to: 7)
      XCTAssertEqual(landing.finish(first, selected: 7 + direction), .obsolete)
      XCTAssertEqual(landing.finish(next, selected: 7 + direction), .select(7))
      XCTAssertEqual(landing.finish(selected: 7), .obsolete)
    }
  }
}
