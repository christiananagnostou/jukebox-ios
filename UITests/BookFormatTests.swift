import XCTest

extension JukeboxUITests {
  @MainActor func testReadEPUBAndComicInLibrary() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    app.tabBars.buttons["Library"].tap()
    let read = app.buttons["book-read"]
    let position = app.staticTexts["book-position"]
    let appearance = app.buttons["book-appearance"]
    func openBook(_ id: String) {
      let item = app.buttons["media-item-" + id].firstMatch
      XCTAssertTrue(item.waitForExistence(timeout: 6))
      revealInBrowse(item, app: app)
      item.tap()
      XCTAssertTrue(read.wait(for: \.isHittable, toEqual: true, timeout: 6))
      read.tap()
    }

    openBook("fieldwork")
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 6))
    XCTAssertTrue(app.staticTexts["The lower meadow"].waitForExistence(timeout: 3))
    XCTAssertTrue(appearance.exists)
    capture("book-epub", app: app)
    app.buttons["Next page"].tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 4))
    XCTAssertTrue(app.staticTexts["At the gate"].waitForExistence(timeout: 3))
    let back = app.navigationBars.buttons["Back"].firstMatch
    back.tap()
    XCTAssertTrue(read.waitForExistence(timeout: 6))
    back.tap()

    openBook("signal")
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 6))
    XCTAssertFalse(appearance.exists)
    let first = app.descendants(matching: .any)["comic-page-1"].firstMatch
    XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 4))
    capture("book-comic", app: app)
    first.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    let second = app.descendants(matching: .any)["comic-page-2"].firstMatch
    XCTAssertTrue(second.wait(for: \.isHittable, toEqual: true, timeout: 4))
  }
}
