import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func revealReaderSetting(_ element: XCUIElement, in app: XCUIApplication,
    file: StaticString = #filePath, line: UInt = #line) {
    for _ in 0..<4 where !element.isHittable { app.swipeUp() }
    XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
  }

  @MainActor func openReaderColorSettings(in app: XCUIApplication, file: StaticString = #filePath,
    line: UInt = #line) {
    let advanced = app.buttons["reader-advanced-appearance"]
    revealReaderSetting(advanced, in: app, file: file, line: line)
    advanced.tap()
    let colors = app.buttons["reader-colors"]
    revealReaderSetting(colors, in: app, file: file, line: line)
    colors.tap()
  }

  @MainActor func testReadingSettingsSharedAcrossPDFAndEPUB() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    app.tabBars.buttons["Library"].tap()
    func open(_ id: String) {
      let book = app.buttons["media-item-" + id].firstMatch
      revealInBrowse(book, app: app)
      book.tap()
      XCTAssertTrue(app.buttons["book-read"].waitForExistence(timeout: 6))
      app.buttons["book-read"].tap()
      XCTAssertTrue(app.buttons["book-appearance"].waitForExistence(timeout: 6))
    }
    func settings() { app.buttons["book-appearance"].tap() }
    func expose(_ element: XCUIElement) { revealReaderSetting(element, in: app) }
    open("coast")
    settings()
    let trim = app.buttons["Trim Margins"]
    XCTAssertTrue(trim.waitForExistence(timeout: 5))
    trim.tap()
    XCTAssertFalse(app.descendants(matching: .any)["reader-text-size"].exists,
      "Fixed PDF pages do not support typography")
    XCTAssertFalse(app.buttons["reader-colors"].exists, "Advanced appearance is collapsed by default")
    let amber = app.buttons["reader-theme-Amber"]
    expose(amber)
    amber.tap()
    XCTAssertTrue(amber.isSelected)
    capture("unified-pdf-settings", app: app)
    app.buttons["reader-style-done"].tap()
    XCTAssertTrue(hasValue("Trim Margins", in: app.buttons["book-appearance"]))
    app.buttons["Next page"].tap()
    XCTAssertTrue(app.staticTexts["book-position"].wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    open("fieldwork")
    settings()
    expose(app.descendants(matching: .any)["reader-text-size"].firstMatch)
    XCTAssertFalse(app.buttons["reader-colors"].exists)
    expose(amber)
    XCTAssertTrue(amber.isSelected, "EPUB should inherit PDF appearance")
    let dark = app.buttons["reader-theme-Dark"]
    expose(dark)
    dark.tap()
    XCTAssertTrue(dark.isSelected)
    capture("unified-epub-settings", app: app)
    let advancedLayout = app.buttons["reader-advanced-layout"]
    expose(advancedLayout)
    XCTAssertFalse(app.switches["epub-justify"].exists)
    advancedLayout.tap()
    expose(app.switches["epub-justify"])
    capture("unified-epub-advanced-layout", app: app)
    app.buttons["reader-style-done"].tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    open("coast")
    XCTAssertTrue(app.staticTexts["book-position"].wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    XCTAssertTrue(hasValue("Trim Margins", in: app.buttons["book-appearance"]))
    settings()
    expose(dark)
    XCTAssertTrue(dark.isSelected, "PDF should inherit EPUB appearance")
  }

  @MainActor func testEPUBAppearanceAtLargeType() throws {
    continueAfterFailure = false
    let app = launchFixture("--epub-reader", "--large-text", "--appearance-dark")
    defer { app.terminate() }
    let appearance = app.buttons["book-appearance"]
    XCTAssertTrue(appearance.wait(for: \.isHittable, toEqual: true, timeout: 6))
    XCTAssertEqual(appearance.label, "Reading settings")
    appearance.tap()
    let layout = app.buttons["epub-layout"].firstMatch
    XCTAssertTrue(layout.waitForExistence(timeout: 5))
    if !layout.isHittable { app.swipeUp() }
    layout.tap()
    app.buttons["Simple"].tap()
    capture("book-epub-large", app: app)
    app.buttons["reader-style-done"].tap()
    XCTAssertTrue(appearance.wait(for: \.isHittable, toEqual: true, timeout: 6))
    XCTAssertEqual(app.staticTexts["book-position"].label, "1 of 2")
  }

  @MainActor func testEPUBSimpleLayoutColorsAndRestore() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    func press(_ item: XCUIElement, line: UInt = #line) {
      XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 6), line: line)
      item.tap()
    }
    openCollection("Books", app: app)
    press(app.tabBars.buttons["Library"])
    let book = app.buttons["media-item-fieldwork"].firstMatch
    revealInBrowse(book, app: app)
    press(book)
    let read = app.buttons["book-read"]
    let appearance = app.buttons["book-appearance"]
    let done = app.buttons["reader-style-done"]
    let position = app.staticTexts["book-position"]
    press(read)
    press(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
    let text = app.descendants(matching: .any).matching(identifier: "reader-content").firstMatch
    let illustrated = try visibleFrame(text, timeout: 5)
    capture("book-epub-rich", app: app)
    press(appearance)
    let layout = app.segmentedControls["epub-layout"].buttons
    press(layout["Simple"])
    press(app.buttons["epub-margins"].firstMatch)
    press(app.buttons["Narrow"])
    openReaderColorSettings(in: app)
    press(app.buttons["pdf-theme-Night"])
    XCTAssertTrue(hasValue("56%", in: app.sliders["pdf-warmth"]))
    app.swipeUp()
    XCTAssertTrue(hasValue("14%", in: app.sliders["pdf-dimming"]))
    app.sliders["pdf-dimming"].adjust(toNormalizedSliderPosition: 0.8)
    press(app.buttons["pdf-reset-adjustments"])
    XCTAssertTrue(hasValue("14%", in: app.sliders["pdf-dimming"]))
    press(app.buttons["pdf-colors-done"])
    XCTAssertTrue(app.buttons["pdf-colors-done"].waitForNonExistence(timeout: 5))
    capture("book-epub-options", app: app)
    press(done)
    XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    let simple = try visibleFrame(text, timeout: 5)
    XCTAssertGreaterThan(simple.width, illustrated.width)
    XCTAssertLessThan(simple.height, illustrated.height)
    capture("book-epub-simple", app: app)
    press(app.buttons["book-pages"])
    let tile = app.buttons["book-page-2"]
    XCTAssertTrue(tile.wait(for: \.isSelected, toEqual: true, timeout: 5))
    capture("epub-night-grid", app: app)
    let sample = try screenColor(XCTUnwrap(app.screenshot().image.cgImage), screen: app.frame,
      xOffset: tile.frame.minX + 3, y: tile.frame.midY)
    XCTAssertGreaterThan(sample[0], sample[2], "Night paper should be warm: \(sample)")
    XCTAssertLessThan(sample[0], 55)
    press(app.buttons["close-book-pages"])
    text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 36, dy: 14)).tap()
    press(app.buttons["book-note-close"])
    press(app.navigationBars.buttons["Back"].firstMatch)
    press(read)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 6))
    let restored = try visibleFrame(text, timeout: 5)
    XCTAssertEqual(restored.width, simple.width, accuracy: 1)
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    XCTAssertLessThan(try screenColor(image, screen: app.frame, y: app.frame.midY).max() ?? 255, 75)
    press(appearance)
    XCTAssertTrue(layout["Simple"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    revealReaderSetting(app.buttons["reader-reset"], in: app)
    press(app.buttons["reader-reset"])
    press(done)
    XCTAssertTrue(done.waitForNonExistence(timeout: 5))
    XCTAssertEqual(try visibleFrame(text, timeout: 5).width, illustrated.width, accuracy: 1)
    XCTAssertEqual(position.label, "2 of 2")
  }

  @MainActor func testReadEPUBAndComicInLibrary() throws {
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
    let heading = app.staticTexts["The lower meadow"]
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: true, timeout: 3))
    XCTAssertTrue(appearance.exists)
    capture("book-epub", app: app)
    let bar = app.navigationBars.firstMatch
    func headerBrightness() throws -> Int {
      let image = try XCTUnwrap(bar.screenshot().image.cgImage)
      let bounds = CGRect(origin: .zero, size: bar.frame.size)
      let values = try stride(from: bounds.midX - 48, through: bounds.midX + 48, by: 1).map {
        try screenColor(image, screen: bounds, xOffset: $0, y: bounds.midY)[1]
      }
      XCTAssertGreaterThan((values.max() ?? 0) - (values.min() ?? 255), 100,
        "The book title must remain readable on Paper in dark mode")
      return try screenColor(image, screen: bounds, xOffset: bounds.width * 0.28, y: bounds.midY)[1]
    }
    let before = try headerBrightness()
    XCTAssertGreaterThan(before, 24, "Paper should be visible through the header")
    XCTAssertLessThan(before, 136, "Keep the controls legible against Paper")
    app.swipeUp()
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: false, timeout: 4))
    capture("book-epub-scrolled", app: app)
    XCTAssertLessThan(try headerBrightness(), 136)
    let text = app.descendants(matching: .any).matching(identifier: "reader-content").firstMatch
    checkReaderChrome(app, content: text, position: position, captureName: "book-epub-quiet")
    app.buttons["Next page"].tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 4))
    XCTAssertTrue(app.staticTexts["At the gate"].waitForExistence(timeout: 3))
    capture("book-epub-illustrated", app: app)
    text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 36, dy: 14)).tap()
    let closeNote = app.buttons["book-note-close"]
    XCTAssertTrue(closeNote.waitForExistence(timeout: 4))
    XCTAssertTrue(app.staticTexts["Ground beetles shelter beneath leaves in the meadow."].exists)
    capture("book-epub-note", app: app)
    closeNote.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 4))
    let finished = app.buttons["book-mark-finished"]
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: false, timeout: 5),
      "Opening the last EPUB chapter does not mark the book finished")
    finished.tap()
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: true, timeout: 5))
    finished.tap()
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: false, timeout: 5))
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
    back.tap()
    let options = app.buttons["progress-options"]
    XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 6))
    options.tap()
    let clear = app.buttons["Clear progress"]
    XCTAssertTrue(clear.waitForExistence(timeout: 5))
    capture("book-clear-progress", app: app)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.8)).tap()
    XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
    back.tap()
    app.tabBars.buttons["Home"].tap()
    try swipeReadingCards(app)
  }

  @MainActor private func swipeReadingCards(_ app: XCUIApplication) throws {
    let cards = app.descendants(matching: .any)["book-reading-cards"].firstMatch
    let signal = cards.buttons["media-item-signal"].firstMatch
    let fieldwork = cards.buttons["media-item-fieldwork"].firstMatch
    let play = app.buttons["book-continue-audio"]
    XCTAssertTrue(signal.wait(for: \.isHittable, toEqual: true, timeout: 6))
    let initial = try visibleFrame(signal, timeout: 6)
    let audio = try visibleFrame(play, timeout: 6)
    capture("book-first-resume", app: app)
    XCTAssertFalse(app.buttons["media-all-also-reading"].exists)
    XCTAssertFalse(fieldwork.exists && fieldwork.isHittable)
    swipeFeaturedCardLeft(app, frame: initial)
    XCTAssertTrue(fieldwork.wait(for: \.isHittable, toEqual: true, timeout: 6))
    XCTAssertEqual(fieldwork.frame.midX, initial.midX, accuracy: 1)
    XCTAssertEqual(fieldwork.frame.midY, initial.midY, accuracy: 1)
    XCTAssertEqual(play.frame.midY, audio.midY, accuracy: 1)
    capture("book-second-resume", app: app)
    let actions = cards.buttons.matching(identifier: "book-continue")
    try XCTUnwrap(actions.allElementsBoundByIndex.first { $0.isHittable }).tap()
    XCTAssertTrue(app.staticTexts["book-position"].wait(for: \.label, toEqual: "2 of 2", timeout: 6))
    XCTAssertTrue(app.buttons["book-mark-finished"].wait(for: \.isSelected, toEqual: false, timeout: 5))
  }
}
