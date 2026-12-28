import SwiftUI
import XCTest
@testable import Jukebox

final class PlayerLiftTests: XCTestCase {
  @MainActor func testDraggingFromEitherEndFollowsTheSamePosition() {
    let travel = PlayerLift.travel
    for step in 0...68 {
      let fraction = CGFloat(step) / 68
      let distance = travel * fraction
      let down = PlayerLift(compact: false, drag: distance)
      let up = PlayerLift(compact: true, drag: distance - travel)
      for lift in [down, up] {
        XCTAssertEqual(lift.collapse, fraction, accuracy: 0.0001)
        XCTAssertEqual(lift.span, 1 - fraction, accuracy: 0.0001)
        XCTAssertEqual(lift.bottom, travel - distance, accuracy: 0.0001)
      }
    }
  }

  @MainActor func testHoldingBeyondEitherEndMatchesTheReleasedState() {
    for compact in [false, true] {
      let rest = PlayerLift(compact: compact, drag: 0)
      for extra in [CGFloat.zero, 1, 10, 100] {
        let distance = (PlayerLift.travel + extra) * (compact ? 1 : -1)
        let held = PlayerLift(compact: !compact, drag: distance)
        XCTAssertEqual(held.collapse, rest.collapse)
        XCTAssertEqual(held.span, rest.span)
        XCTAssertEqual(held.bottom, rest.bottom)
      }
    }
  }
}
