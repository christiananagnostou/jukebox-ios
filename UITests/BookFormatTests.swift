import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func chooseReaderPreset(_ name: String, in app: XCUIApplication,
    file: StaticString = #filePath, line: UInt = #line) {
    let row = app.scrollViews["reader-presets"].firstMatch
    revealReaderSetting(row, in: app, file: file, line: line)
    let button = app.buttons["reader-theme-" + name]
    for _ in 0..<4 where !button.isHittable {
      if button.frame.midX < row.frame.midX { row.swipeRight(velocity: .slow) }
      else { row.swipeLeft(velocity: .slow) }
    }
    XCTAssertTrue(button.isHittable, file: file, line: line)
    button.tap()
    XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 4), file: file, line: line)
  }

  @MainActor func revealReaderSetting(_ element: XCUIElement, in app: XCUIApplication,
    file: StaticString = #filePath, line: UInt = #line) {
    for _ in 0..<4 where !element.isHittable {
      let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.83))
      let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
      start.press(forDuration: 0.05, thenDragTo: end)
    }
    XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
  }

  @MainActor func openReaderColorSettings(in app: XCUIApplication, file: StaticString = #filePath,
    line: UInt = #line) {
    let advanced = app.buttons["Advanced appearance"]
    revealReaderSetting(advanced, in: app, file: file, line: line)
    advanced.tap()
    revealReaderSetting(app.sliders["pdf-warmth"], in: app, file: file, line: line)
  }

  @MainActor func testUnreadableReadingSettingsRequireConfirmedReset() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--unreadable-reader-settings", transportArgument)
    openCollection("Books", app: app)
    tapControl(app.browseTabButtons["Library"])
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tapControl(book)
    let settings = app.buttons["book-appearance"]
    let warning = app.staticTexts["reader-settings-unreadable"]
    let reset = app.buttons["reader-reset"]
    let mode = app.segmentedControls["book-mode"].buttons
    func open() {
      tapControl(app.buttons["book-read"])
      tapControl(settings)
    }
    func close() {
      tapControl(app.buttons["reader-style-done"])
      XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
      tapControl(app.navigationBars.buttons["Back"].firstMatch)
    }
    open()
    XCTAssertTrue(warning.appears(within: 5))
    capture("reading-settings-unreadable", app: app)
    tapControl(mode["Reader"])
    tapControl(reset)
    tapControl(app.alerts.buttons["Cancel"])
    XCTAssertTrue(mode["Reader"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    close()
    open()
    XCTAssertTrue(warning.appears(within: 5))
    XCTAssertTrue(mode["Original"].isSelected)
    tapControl(reset)
    tapControl(app.alerts.buttons["Restore defaults"])
    XCTAssertTrue(warning.waitForNonExistence(timeout: 5))
    tapControl(mode["Reader"])
    close()
    open()
    XCTAssertTrue(mode["Reader"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertFalse(warning.exists)
  }

  @MainActor func testReadingSettingsSharedAcrossPDFAndEPUB() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    app.browseTabButtons["Library"].tap()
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
    XCTAssertFalse(app.segmentedControls["book-mode"].exists)
    settings()
    let trim = app.buttons["Trim Margins"]
    XCTAssertTrue(trim.waitForExistence(timeout: 5))
    let done = app.buttons["reader-style-done"]
    XCTAssertGreaterThan(done.frame.midY, app.frame.height * 0.2, "Leave the current page visible")
    XCTAssertFalse(app.staticTexts["PDF zoom"].exists)
    XCTAssertFalse(app.buttons["reader-margins"].exists)
    trim.tap()
    XCTAssertFalse(app.descendants(matching: .any)["reader-text-size"].exists,
      "Fixed PDF pages do not support typography")
    XCTAssertFalse(app.sliders["pdf-warmth"].exists, "Advanced appearance is collapsed by default")
    let amber = app.buttons["reader-theme-Amber"]
    chooseReaderPreset("Amber", in: app)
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
    XCTAssertFalse(app.sliders["pdf-warmth"].exists)
    expose(amber)
    XCTAssertTrue(amber.isSelected, "EPUB should inherit PDF appearance")
    let margins = app.buttons["reader-margins"].firstMatch
    margins.tap()
    app.buttons["Wide"].tap()
    let dark = app.buttons["reader-theme-Black"]
    chooseReaderPreset("Black", in: app)
    capture("unified-epub-settings", app: app)
    let advancedLayout = app.buttons["Advanced layout"]
    expose(advancedLayout)
    let justify = app.switches["Justify paragraphs"]
    XCTAssertFalse(justify.exists)
    advancedLayout.tap()
    let hyphenation = app.switches["Hyphenation"]
    expose(hyphenation)
    for control in [justify, hyphenation] {
      expose(control)
      XCTAssertTrue(app.frame.contains(control.frame))
      XCTAssertTrue(hasValue("0", in: control))
      control.coordinate(withNormalizedOffset: CGVector(dx: 0.89, dy: 0.5)).tap()
      XCTAssertTrue(hasValue("1", in: control), "\(control.label) should be on in EPUB")
    }
    XCTAssertLessThan(done.frame.midY, app.frame.height * 0.2)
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
    app.segmentedControls["book-mode"].buttons["Reader"].tap()
    XCTAssertTrue(margins.waitForExistence(timeout: 5))
    XCTAssertTrue(margins.label.contains("Wide") || margins.value as? String == "Wide")
    XCTAssertFalse(trim.exists)
    capture("unified-pdf-reader-settings", app: app)
    expose(advancedLayout)
    advancedLayout.tap()
    expose(hyphenation)
    XCTAssertTrue(hasValue("1", in: justify))
    XCTAssertTrue(hasValue("1", in: hyphenation))
    done.tap()
    let text = app.descendants(matching: .any).matching(identifier: "reader-content").firstMatch
    let wide = try visibleFrame(text, timeout: 6)
    settings()
    margins.tap()
    app.buttons["Narrow"].tap()
    done.tap()
    XCTAssertGreaterThan(try visibleFrame(text, timeout: 5).width, wide.width)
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
    press(app.browseTabButtons["Library"])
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
    press(app.buttons["reader-margins"].firstMatch)
    press(app.buttons["Narrow"])
    chooseReaderPreset("Night", in: app)
    openReaderColorSettings(in: app)
    XCTAssertTrue(hasValue("56%", in: app.sliders["pdf-warmth"]))
    revealReaderSetting(app.sliders["pdf-dimming"], in: app)
    XCTAssertTrue(hasValue("14%", in: app.sliders["pdf-dimming"]))
    app.sliders["pdf-dimming"].adjust(toNormalizedSliderPosition: 0.8)
    revealReaderSetting(app.buttons["pdf-reset-adjustments"], in: app)
    press(app.buttons["pdf-reset-adjustments"])
    XCTAssertTrue(hasValue("14%", in: app.sliders["pdf-dimming"]))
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
    dismissPages(in: app)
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
    openCollection("Books", app: app)
    app.browseTabButtons["Library"].tap()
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
    let title = app.staticTexts["book-reader-title"]
    XCTAssertTrue(title.appears(within: 5))
    XCTAssertEqual(title.label, "Fieldwork")
    func checkHeader() throws {
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      try checkReaderGlass([title.frame], image: image, screen: app.frame, dark: true)
    }
    try checkHeader()
    app.swipeUp()
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: false, timeout: 4))
    capture("book-epub-scrolled", app: app)
    try checkHeader()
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
    app.browseTabButtons["Home"].tap()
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
