import XCTest

extension JukeboxUITests {
  @MainActor func testReaderAppearanceBookmarksAndFinishedShelf() {
    continueAfterFailure = false
    let app = launchFixture("--appearance-dark", transportArgument)
    defer { app.terminate() }
    func tap(_ button: XCUIElement) {
      XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 6))
      button.tap()
    }
    let position = app.staticTexts["book-position"]
    let read = app.buttons["book-read"]
    let appearance = app.buttons["book-appearance"]
    let dark = app.buttons["reader-theme-Dark"]
    let mark = app.buttons["book-bookmark"]
    let finished = app.buttons["book-mark-finished"]
    let back = app.navigationBars.buttons["Back"].firstMatch
    let book = app.buttons["media-item-coast"].firstMatch

    openCollection("Books", app: app)
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    tap(book)
    tap(read)
    XCTAssertTrue(position.waitForExistence(timeout: 8))
    XCTAssertFalse(appearance.exists)
    app.sliders["Page"].adjust(toNormalizedSliderPosition: 0.5)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(app.segmentedControls["book-mode"].buttons.element(boundBy: 1))
    XCTAssertTrue(appearance.waitForExistence(timeout: 6))
    capture("book-reader-paper", app: app)
    tap(appearance)
    tap(dark)
    XCTAssertTrue(dark.isSelected)
    capture("book-reader-appearance", app: app)
    tap(app.buttons["reader-style-done"])
    tap(mark)
    XCTAssertTrue(mark.wait(for: \.isSelected, toEqual: true, timeout: 4))
    capture("book-reader-dark", app: app)
    let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.tap()
    XCTAssertTrue(position.waitForNonExistence(timeout: 4))
    center.tap()
    XCTAssertTrue(position.waitForExistence(timeout: 4))
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    XCTAssertFalse(mark.isSelected)
    tap(finished)
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: true, timeout: 4))
    tap(app.buttons["book-pages"])
    tap(app.buttons["book-pages-Bookmarks"])
    tap(app.buttons["book-jump-2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(back)
    tap(app.buttons["book-saved-pages"])
    tap(app.buttons["book-jump-2"])
    XCTAssertTrue(appearance.waitForExistence(timeout: 8))
    XCTAssertEqual(position.label, "2 of 3")
    XCTAssertTrue(mark.isSelected)
    tap(appearance)
    XCTAssertTrue(dark.wait(for: \.isSelected, toEqual: true, timeout: 6))
    tap(app.buttons["reader-style-done"])
    tap(back)
    XCTAssertTrue(read.waitForExistence(timeout: 5))
    tap(back)
    tap(app.tabBars.buttons["Library"])
    let shelf = app.buttons["book-tab-Finished"]
    XCTAssertTrue(app.buttons["book-tab-All"].waitForExistence(timeout: 5))
    if !shelf.isHittable { app.buttons["book-tab-Reading"].swipeLeft() }
    tap(shelf)
    XCTAssertTrue(shelf.wait(for: \.isSelected, toEqual: true, timeout: 4))
    XCTAssertTrue(book.waitForExistence(timeout: 6))
  }
}
