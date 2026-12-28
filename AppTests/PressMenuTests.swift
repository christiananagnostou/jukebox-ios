import XCTest
@testable import Jukebox

final class PressMenuTests: XCTestCase {
  @MainActor func testOpeningRowCannotSelectItselfUnderAStationaryFinger() {
    let menu = BarMenu()
    let row = CGRect(x: 0, y: 0, width: AppMenu.width, height: AppMenu.row)
    let point = CGPoint(x: row.midX, y: row.midY)
    menu.show(.player)
    menu.limit(to: row, for: .player)
    menu.register(.hide, frame: row, for: .player)
    menu.track(point, distance: 0, from: .player)
    XCTAssertNil(menu.highlight)
    menu.track(point, distance: row.height, from: .player)
    XCTAssertEqual(menu.highlight, .hide)
    menu.track(point, distance: AppMenu.slop, from: .player)
    XCTAssertNil(menu.highlight)
    XCTAssertEqual(menu.active, .player)
  }

  func testNewSelectionCancelsThePreviousCloseEvenWhenTheMenuIsAlreadyHidden() async {
    let stale = expectation(description: "The replaced choice must not open")
    stale.isInverted = true
    let current = expectation(description: "The latest choice opens once")
    current.assertForOverFulfill = true
    await MainActor.run {
      let menu = BarMenu()
      menu.show(.media)
      menu.dismiss(reduced: false) { stale.fulfill() }
      XCTAssertNil(menu.active)
      menu.show(.media)
      menu.dismiss(reduced: true) {
        XCTAssertNil(menu.active)
        current.fulfill()
      }
    }
    await fulfillment(of: [current, stale], timeout: 1)
  }

  func testLeavingTheShellOrOpeningPlayerActionsRetiresTheChoice() async {
    let retired = expectation(description: "A retired choice must not open")
    retired.isInverted = true
    await MainActor.run {
      let menu = BarMenu()
      menu.show(.media)
      menu.dismiss(reduced: true) { retired.fulfill() }
      menu.cancelSelection()
      let other = BarMenu()
      other.show(.media)
      other.dismiss(reduced: false) { retired.fulfill() }
      other.show(.player)
      XCTAssertEqual(other.active, .player)
    }
    await fulfillment(of: [retired], timeout: 1)
  }
}
