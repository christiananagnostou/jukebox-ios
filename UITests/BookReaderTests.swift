import XCTest

extension JukeboxUITests {
  @MainActor func dismissPages(in app: XCUIApplication) {
    let bar = app.navigationBars["Book navigation"]
    XCTAssertTrue(bar.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["close-book-pages"].exists)
    let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
    start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.65)))
    XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
  }

  @MainActor func testPagesDrawerCentersCurrentRow() throws {
    continueAfterFailure = false
    let app = launchFixture("--long-book-slider", "--appearance-light")
    defer { app.terminate() }
    tap(app.buttons["book-pages"])
    let grid = app.scrollViews["book-page-grid"]
    let current = app.buttons["book-page-126"]
    let pages = app.buttons["book-pages-Pages"]
    func selectTab(_ tab: XCUIElement) throws {
      let frame = try visibleFrame(tab, timeout: 5)
      XCTAssertTrue(app.frame.contains(frame))
      XCTAssertTrue(tab.isEnabled)
      tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
      XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 5))
    }
    func checkCenter(_ name: String) {
      XCTAssertTrue(current.wait(for: \.isHittable, toEqual: true, timeout: 6))
      XCTAssertTrue(current.isSelected)
      let row = current.frame
      let bounds = grid.frame
      let rail = pages.frame
      XCTAssertLessThan(bounds.minY, rail.midY, "The page grid must scroll behind the pinned tabs")
      XCTAssertTrue(bounds.contains(row))
      XCTAssertEqual(row.midY, (rail.maxY + bounds.maxY) / 2, accuracy: row.height / 6,
        "Center the current row in the visible area below the tabs")
      capture(name, app: app)
    }
    checkCenter("pages-current-row")
    let railY = pages.frame.midY
    grid.swipeUp()
    XCTAssertEqual(pages.frame.midY, railY, accuracy: 1)
    capture("pages-pinned-tabs", app: app)
    try selectTab(app.buttons["book-pages-Bookmarks"])
    let first = app.buttons["book-jump-126"]
    XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertLessThan(app.scrollViews["book-guide-rows"].frame.minY, pages.frame.midY)
    XCTAssertGreaterThan(first.frame.minY, pages.frame.maxY)
    try selectTab(pages)
    checkCenter("pages-return-to-current-row")
    dismissPages(in: app)
    XCTAssertEqual(app.staticTexts["committed-page"].label, "Page 126")
  }

  @MainActor func testReaderAndEPUBBackAfterPageJump() {
    continueAfterFailure = false
    for fixture in ["--amber-reader", "--epub-reader"] {
      let app = launchFixture(fixture, "--appearance-dark")
      defer { app.terminate() }
      let pdf = fixture == "--amber-reader"
      if pdf { switchPDFMode("Reader", in: app) }
      let position = app.staticTexts["book-position"]
      let settings = app.buttons["book-appearance"]
      let count = pdf ? 3 : 2
      tap(app.buttons["book-pages"])
      tap(app.buttons["book-page-2"])
      XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of \(count)", timeout: 5))
      tap(settings)
      let back = app.buttons["Back to page 1"]
      let size = app.descendants(matching: .any)["reader-text-size"].firstMatch
      XCTAssertTrue(size.waitForExistence(timeout: 5))
      XCTAssertFalse(back.exists)
      tap(app.buttons["reader-style-done"])
      tap(app.buttons["book-pages"])
      XCTAssertTrue(back.waitForExistence(timeout: 5))
      let second = app.buttons["book-page-2"]
      XCTAssertTrue(second.wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTAssertGreaterThan(second.frame.minY, app.buttons["book-pages-Pages"].frame.maxY + 4,
        "The selection outline should clear the navigation tabs in short books")
      capture(pdf ? "reader-back" : "epub-back", app: app)
      tap(back)
      XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of \(count)", timeout: 5))
      tap(app.buttons["Next page"])
      tap(app.buttons["book-pages"])
      XCTAssertTrue(app.buttons["book-page-2"].waitForExistence(timeout: 5))
      XCTAssertFalse(back.exists)
    }
  }

  @MainActor func testScrubAndBrowseAmberPages() throws {
    continueAfterFailure = false
    let app = launchFixture("--amber-reader", "--appearance-dark")
    defer { app.terminate() }
    let slider = app.sliders["Page"]
    XCTAssertTrue(slider.waitForExistence(timeout: 6))
    tap(app.buttons["Next page"])
    let bookmark = app.buttons["book-bookmark"]
    tap(bookmark)
    XCTAssertTrue(bookmark.wait(for: \.label, toEqual: "Remove bookmark", timeout: 4))
    tap(app.buttons["Previous page"])
    XCTAssertTrue(bookmark.wait(for: \.label, toEqual: "Bookmark page", timeout: 4))
    let track = slider.frame
    let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
    let end = start.withOffset(CGVector(dx: track.width * 0.46, dy: -35))
    start.press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 1.2)
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    XCTAssertLessThan(position.frame.maxY, slider.frame.minY + 1)
    capture("amber-after-scrub", app: app)
    tap(app.buttons["book-pages"])
    let second = app.buttons["book-page-2"]
    XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 6))
    XCTAssertTrue(hasValue("Bookmarked", in: second))
    XCTAssertNotEqual(app.buttons["book-page-1"].value as? String, "Bookmarked")
    let tile = second.frame
    let screenshot = try XCTUnwrap(app.screenshot().image.cgImage)
    let sample = try screenColor(screenshot, screen: app.frame, xOffset: tile.midX, y: tile.minY + tile.width * 0.3)
    XCTAssertLessThan(sample[2], 12, "Amber thumbnails should have no blue: \(sample)")
    capture("amber-grid", app: app)
    tap(app.buttons["Back to page 1"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    tap(app.buttons["Next page"])
    XCTAssertTrue(bookmark.wait(for: \.label, toEqual: "Remove bookmark", timeout: 4))
    tap(bookmark)
    XCTAssertTrue(bookmark.wait(for: \.label, toEqual: "Bookmark page", timeout: 4))
    tap(app.buttons["book-pages"])
    XCTAssertTrue(second.waitForExistence(timeout: 5))
    XCTAssertNotEqual(second.value as? String, "Bookmarked")
    tap(app.buttons["book-pages-Bookmarks"])
    XCTAssertTrue(app.staticTexts["No bookmarks"].waitForExistence(timeout: 5))
  }

  @MainActor func testFinePageScrubInLongBook() throws {
    continueAfterFailure = false
    let app = launchFixture("--long-book-slider", "--appearance-light")
    defer {
      XCUIDevice.shared.orientation = .portrait
      app.terminate()
    }
    let slider = app.sliders["Page"]
    let page = app.staticTexts["committed-page"]
    let back = app.buttons["Back"]
    XCTAssertTrue(slider.waitForExistence(timeout: 6))
    XCTAssertEqual(page.label, "Page 126")
    for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
      XCUIDevice.shared.orientation = orientation
      XCTAssertTrue(slider.wait(for: \.isHittable, toEqual: true, timeout: 4))
      let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.125, dy: 0.5))
      let end = start.withOffset(CGVector(dx: slider.frame.width * 0.55, dy: -35))
      start.press(forDuration: 0.4, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.8)
      let target = try XCTUnwrap(Int((slider.value as? String) ?? ""))
      let pointsPerPageAtFullPrecision = 12.0
      let minimum = 126 + Int((slider.frame.width * 0.55 / pointsPerPageAtFullPrecision).rounded(.down))
      XCTAssertGreaterThanOrEqual(target, minimum)
      XCTAssertLessThanOrEqual(target, 490, "The lifted drag should travel less than half a book: \(target)")
      XCTAssertEqual(page.label, "Page \(target)")
      tap(back)
      XCTAssertEqual(page.label, "Page 126")
      XCTAssertFalse(back.isEnabled)
    }
    XCUIDevice.shared.orientation = .portrait
    XCTAssertTrue(slider.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let thumb = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.125, dy: 0.5))
    let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
    thumb.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.12)
    XCTAssertTrue(page.wait(for: \.label, toEqual: "Page 1,000", timeout: 5))
    XCTAssertEqual(slider.value as? String, "1000")
    tap(app.buttons["book-pages"])
    let history = app.buttons["Back to page 126"]
    let last = app.buttons["book-page-1000"]
    XCTAssertTrue(history.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(last.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(last.isSelected)
    let grid = app.scrollViews["book-page-grid"].frame
    let button = history.frame
    XCTAssertEqual(button.midX, grid.midX, accuracy: 2)
    XCTAssertGreaterThan(button.minY, grid.midY)
    XCTAssertGreaterThanOrEqual(button.height, 44)
    XCTAssertLessThan(last.frame.maxY, button.minY, "The last page must clear the floating return button")
    capture("pages-history-last-row", app: app)
    dismissPages(in: app)
    tap(back)
    XCTAssertEqual(page.label, "Page 126")
  }

  @MainActor private func tap(_ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    tapControl(button, timeout: 6, file: file, line: line)
  }

  @MainActor private func switchPDFMode(_ mode: String, in app: XCUIApplication) {
    tap(app.buttons["book-appearance"])
    let button = app.segmentedControls["book-mode"].buttons[mode]
    tap(button)
    XCTAssertTrue(button.isSelected)
    tap(app.buttons["reader-style-done"])
    XCTAssertTrue(app.buttons["reader-style-done"].waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.segmentedControls["book-mode"].exists)
  }

  @MainActor func testPDFTrimNightColorsAndPageJump() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tap(book)
    tap(app.buttons["book-read"])
    let zoom = app.buttons["book-appearance"]
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(zoom.waitForExistence(timeout: 6))
    XCTAssertEqual(zoom.label, "Reading settings")
    app.sliders["Page"].adjust(toNormalizedSliderPosition: 0.5)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 4))
    let frame = app.frame
    func edge(_ image: CGImage) throws -> Int {
      try screenColor(image, screen: frame, xOffset: frame.width * 0.055, y: frame.height * 0.5)[0]
    }
    func paper(_ image: CGImage) throws -> [Int] {
      try screenColor(image, screen: frame, xOffset: frame.width / 2, y: frame.height * 0.37)
    }
    capture("pdf-whole", app: app)
    let whole = try XCTUnwrap(app.screenshot().image.cgImage)
    XCTAssertGreaterThan(try edge(whole), 200)
    tap(zoom)
    capture("pdf-tools", app: app, screen: true)
    XCTAssertFalse(app.buttons["Go to Page…"].exists)
    XCTAssertFalse(app.buttons["Zoom In"].exists)
    XCTAssertFalse(app.buttons["200% of page"].exists)
    XCTAssertFalse(app.buttons["Back to page 1"].exists)
    tap(app.buttons["Trim Margins"])
    tap(app.buttons["reader-style-done"])
    XCTAssertTrue(hasValue("Trim Margins", in: zoom))
    capture("pdf-trim", app: app)
    let trimmed = try XCTUnwrap(app.screenshot().image.cgImage)
    XCTAssertLessThan(try edge(trimmed), 170, "Trimming should expand the illustration toward the left edge")
    XCTAssertGreaterThan(try paper(trimmed)[0], 200)
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    app.swipeRight()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    XCTAssertTrue(hasValue("Trim Margins", in: zoom))
    tap(zoom)
    chooseReaderPreset("Amber", in: app)
    openReaderColorSettings(in: app)
    XCTAssertTrue(hasValue("70%", in: app.sliders["pdf-warmth"]))
    capture("pdf-amber", app: app)
    let done = app.buttons["reader-style-done"]
    tap(done)
    tap(zoom)
    chooseReaderPreset("Sage", in: app)
    openReaderColorSettings(in: app)
    XCTAssertTrue(hasValue("6%", in: app.sliders["pdf-warmth"]))
    app.sliders["pdf-warmth"].adjust(toNormalizedSliderPosition: 0.5)
    revealReaderSetting(app.sliders["pdf-contrast"], in: app)
    app.sliders["pdf-contrast"].adjust(toNormalizedSliderPosition: 0.8)
    capture("pdf-sage-adjusted", app: app)
    tap(done)
    tap(zoom)
    chooseReaderPreset("Night", in: app)
    openReaderColorSettings(in: app)
    XCTAssertTrue(hasValue("56%", in: app.sliders["pdf-warmth"]))
    revealReaderSetting(app.sliders["pdf-contrast"], in: app)
    XCTAssertTrue(hasValue("8%", in: app.sliders["pdf-contrast"]))
    XCTAssertTrue(done.isEnabled)
    capture("pdf-color-panel", app: app)
    tap(done)
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    capture("pdf-night", app: app)
    let night = try XCTUnwrap(app.screenshot().image.cgImage)
    tap(app.buttons["book-pages"])
    tap(app.buttons["Back to page 1"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 4))
    tap(app.navigationBars.buttons["Back"].firstMatch)
    tap(app.buttons["book-read"])
    XCTAssertTrue(zoom.waitForExistence(timeout: 6))
    XCTAssertTrue(hasValue("Trim Margins", in: zoom))
    capture("pdf-night-reopen", app: app)
    let reopened = try XCTUnwrap(app.screenshot().image.cgImage)
    tap(zoom)
    chooseReaderPreset("Original", in: app)
    tap(done)
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
    XCTAssertGreaterThan(try paper(XCTUnwrap(app.screenshot().image.cgImage))[0], 200)
    for image in [night, reopened] {
      let dark = try paper(image)
      XCTAssertLessThan(dark.max() ?? 255, 90, "The PDF itself should be dark")
    }
  }

  @MainActor func testPDFTrimScrollAndPinch() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer {
      XCUIDevice.shared.orientation = .portrait
      app.terminate()
    }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tap(book)
    tap(app.buttons["book-read"])
    let zoom = app.buttons["book-appearance"]
    let position = app.staticTexts["book-position"]
    tap(app.buttons["Next page"])
    tap(zoom)
    tap(app.buttons["Trim Margins"])
    tap(app.buttons["reader-style-done"])
    XCTAssertTrue(hasValue("Trim Margins", in: zoom))
    XCUIDevice.shared.orientation = .landscapeLeft
    XCTAssertTrue(zoom.wait(for: \.isHittable, toEqual: true, timeout: 5))
    capture("pdf-trim-top", app: app, screen: true)
    func sample() throws -> [Int] {
      let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
      let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
      return try (3...7).flatMap { x in
        try screenColor(image, screen: frame, xOffset: frame.width * CGFloat(x) / 10, y: frame.midY)
      }
    }
    let top = try sample()
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24))
    start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.2)
    XCTAssertEqual(position.label, "2 of 3")
    capture("pdf-trim-scroll", app: app, screen: true)
    let scrolled = try sample()
    let changed = zip(top, scrolled).filter { abs($0 - $1) > 40 }
    XCTAssertFalse(changed.isEmpty, "Expected a scroll from title to artwork: \(top) → \(scrolled)")
    XCTAssertTrue(hasValue("Trim Margins", in: zoom), "\(String(describing: zoom.value))")
    let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
    let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.5))
    right.press(forDuration: 0.08, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    XCUIDevice.shared.orientation = .portrait
    tap(app.buttons["Previous page"])
    app.pinch(withScale: 1.8, velocity: 1.2)
    app.swipeLeft()
    let value = try XCTUnwrap(zoom.value as? String)
    XCTAssertTrue(value.hasSuffix("% of trimmed width"), value)
    app.swipeLeft()
    app.swipeRight()
    app.swipeRight()
    XCTAssertEqual(position.label, "2 of 3")
    tap(zoom)
    tap(app.buttons["Fit Page"])
    tap(app.buttons["reader-style-done"])
    XCTAssertTrue(hasValue("Fit Page", in: zoom))
    app.swipeRight()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
  }

  @MainActor func testPDFBackFollowsLocalLinkAndBrowser() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tap(book)
    tap(app.buttons["book-read"])
    tap(app.buttons["book-pages"])
    tap(app.buttons["book-page-2"])
    let position = app.staticTexts["book-position"]
    let zoom = app.buttons["book-appearance"]
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(app.links.firstMatch)
    if !zoom.waitForExistence(timeout: 2) {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
    }
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    for number in [2, 1] {
      tap(app.buttons["book-pages"])
      tap(app.buttons["Back to page \(number)"])
      XCTAssertTrue(position.wait(for: \.label, toEqual: "\(number) of 3", timeout: 5))
    }
    tap(zoom)
    tap(app.buttons["Trim Margins"])
    tap(app.buttons["reader-style-done"])
    app.sliders["Page"].adjust(toNormalizedSliderPosition: 1)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    tap(app.buttons["Back to page 1"])
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(app.links.firstMatch)
    if !zoom.waitForExistence(timeout: 2) {
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
    }
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    tap(app.buttons["Back to page 2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))

    tap(app.buttons["book-pages"])
    tap(app.buttons["book-page-1"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    tap(app.buttons["book-page-3"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    let recent = app.buttons["Back to page 1"]
    XCTAssertTrue(recent.wait(for: \.isHittable, toEqual: true, timeout: 5))
    recent.press(forDuration: 0.8)
    let newer = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Return to page 1")).firstMatch
    let older = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Return to page 2")).firstMatch
    XCTAssertTrue(newer.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(older.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertLessThan(newer.frame.minY, older.frame.minY)
    capture("book-navigation-history", app: app)
    older.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Back to page ")).firstMatch.exists)
    dismissPages(in: app)
    tap(app.buttons["Previous page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Back to page ")).firstMatch.exists)
  }

  @MainActor func testOriginalPDFZoomPersistsAcrossOpen() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer {
      XCUIDevice.shared.orientation = .portrait
      app.terminate()
    }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tap(book)
    let read = app.buttons["book-read"]
    tap(read)
    let zoom = app.buttons["book-appearance"]
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(zoom.waitForExistence(timeout: 6))
    XCTAssertEqual(zoom.value as? String, "Fit Page")
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 4))
    XCUIDevice.shared.orientation = .landscapeLeft
    XCTAssertTrue(zoom.wait(for: \.isHittable, toEqual: true, timeout: 5))
    capture("pdf-fit-page", app: app, screen: true)
    tap(zoom)
    XCTAssertTrue(app.buttons["Fit Width"].waitForExistence(timeout: 4))
    capture("pdf-zoom-choices", app: app, screen: true)
    tap(app.buttons["Fit Width"])
    tap(app.buttons["reader-style-done"])
    XCTAssertTrue(hasValue("Fit Width", in: zoom))
    capture("pdf-fit-width", app: app, screen: true)
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 4))
    XCTAssertTrue(hasValue("Fit Width", in: zoom))
    capture("pdf-width-next", app: app, screen: true)
    XCUIDevice.shared.orientation = .portrait
    tap(zoom)
    tap(app.buttons["Fit Page"])
    tap(app.buttons["reader-style-done"])
    app.pinch(withScale: 2.1, velocity: 1.2)
    let pinched = try XCTUnwrap(zoom.value as? String)
    XCTAssertTrue(pinched.hasSuffix("% of page"), pinched)
    tap(app.buttons["Previous page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 4))
    XCTAssertTrue(hasValue(pinched, in: zoom))
    capture("pdf-enlarged", app: app)
    let enlarged = try XCTUnwrap(app.screenshot().image.cgImage)
    switchPDFMode("Reader", in: app)
    XCTAssertTrue(app.descendants(matching: .any)["reader-content"].firstMatch.waitForExistence(timeout: 5))
    switchPDFMode("Original", in: app)
    XCTAssertTrue(zoom.waitForExistence(timeout: 5))
    XCTAssertEqual(zoom.value as? String, pinched)
    tap(app.navigationBars.buttons["Back"].firstMatch)
    tap(read)
    XCTAssertTrue(zoom.waitForExistence(timeout: 6))
    XCTAssertEqual(zoom.value as? String, pinched)
    capture("pdf-restored", app: app)
    let restored = try XCTUnwrap(app.screenshot().image.cgImage)
    tap(zoom)
    tap(app.buttons["Fit Page"])
    tap(app.buttons["reader-style-done"])
    XCTAssertEqual(zoom.value as? String, "Fit Page")
    capture("pdf-reset", app: app)
    let reset = try XCTUnwrap(app.screenshot().image.cgImage)
    let frame = app.frame
    func samples(_ image: CGImage) throws -> [Int] {
      try (3...7).flatMap { y in
        try (1...9).flatMap { x in
          try screenColor(image, screen: frame, xOffset: CGFloat(x) * frame.width / 10,
            y: CGFloat(y) * frame.height / 10)
        }
      }
    }
    let whole = try samples(reset)
    for image in [enlarged, restored] {
      let changed = zip(whole, try samples(image)).filter { abs($0 - $1) > 40 }
      XCTAssertGreaterThan(changed.count, 12, "The illustration should visibly enlarge after a turn or reopen")
    }
    app.pinch(withScale: 1.6, velocity: 1.2)
    app.swipeLeft()
    app.swipeLeft()
    XCTAssertEqual(position.label, "2 of 3")
    app.swipeRight()
    app.swipeRight()
    XCTAssertEqual(position.label, "2 of 3")
    XCTAssertTrue(zoom.wait(for: \.isHittable, toEqual: true, timeout: 4))
    capture("pdf-pinch", app: app)
    let custom = try XCTUnwrap(zoom.value as? String)
    XCTAssertTrue(custom.hasSuffix("% of page"), custom)
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 4))
    XCTAssertTrue(hasValue(custom, in: zoom))
    capture("pdf-pinch-next", app: app)
  }

  @MainActor func testBookNavigationUsesSameDestinationsAcrossFormats() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    app.browseTabButtons["Library"].tap()

    let navigation = app.buttons["book-pages"]
    let position = app.staticTexts["book-position"]
    func open(_ id: String) {
      let book = app.buttons["media-item-" + id].firstMatch
      revealInBrowse(book, app: app)
      tap(book)
      tap(app.buttons["book-read"])
      tap(navigation)
      XCTAssertTrue(app.navigationBars["Book navigation"].waitForExistence(timeout: 5))
      for title in ["Pages", "Contents", "Search", "Bookmarks"] {
        XCTAssertTrue(app.buttons["book-pages-" + title].exists, title)
      }
    }

    open("coast")
    XCTAssertTrue(app.buttons["book-page-1"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    tap(app.buttons["book-pages-Bookmarks"])
    XCTAssertTrue(app.staticTexts["No bookmarks"].waitForExistence(timeout: 5))
    tap(app.buttons["book-pages-Search"])
    XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
    tap(app.buttons["book-pages-Pages"])
    XCTAssertTrue(app.searchFields.firstMatch.waitForNonExistence(timeout: 5))
    tap(app.buttons["book-page-2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(app.navigationBars.buttons["Back"].firstMatch)
    tap(app.navigationBars.buttons["Back"].firstMatch)

    open("fieldwork")
    tap(app.buttons["book-pages-Contents"])
    let chapters = app.scrollViews["book-guide-rows"]
    XCTAssertTrue(chapters.appears(within: 5))
    XCTAssertLessThan(chapters.frame.minY, app.buttons["book-pages-Contents"].frame.midY)
    tap(app.buttons["book-jump-2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
    XCTAssertTrue(app.buttons["book-mark-finished"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    tap(navigation)
    let epubBack = app.buttons["Back to page 1"]
    XCTAssertTrue(epubBack.wait(for: \.isHittable, toEqual: true, timeout: 5))
    epubBack.press(forDuration: 0.8)
    tap(app.buttons["Return to page 1 · The lower meadow"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 5))
    tap(navigation)
    tap(app.buttons["book-pages-Contents"])
    tap(app.buttons["book-jump-2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
    XCTAssertTrue(app.buttons["book-mark-finished"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    tap(app.buttons["book-bookmark"])
    XCTAssertTrue(app.buttons["book-bookmark"].wait(for: \.label, toEqual: "Remove bookmark", timeout: 5))
    tap(navigation)
    tap(app.buttons["book-page-1"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 5))
    let ribbon = app.buttons["book-bookmark"]
    XCTAssertTrue(ribbon.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    ribbon.press(forDuration: 0.8)
    tap(app.buttons["Go to page 2 · At the gate"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
    XCTAssertEqual(ribbon.label, "Remove bookmark")
    tap(app.buttons["Previous page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 5))
    XCTAssertEqual(ribbon.label, "Bookmark page")
    tap(navigation)
    tap(app.buttons["book-pages-Bookmarks"])
    tap(app.buttons["book-jump-2"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
    tap(navigation)
    dismissPages(in: app)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 2", timeout: 5))
  }

  @MainActor func testBookmarkRibbonMenuJumpsWithoutChangingMarks() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    revealInBrowse(book, app: app)
    tap(book)
    tap(app.buttons["book-read"])

    let ribbon = app.buttons["book-bookmark"]
    let position = app.staticTexts["book-position"]
    let navigation = app.buttons["book-pages"]
    XCTAssertTrue(ribbon.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(ribbon.label, "Bookmark page")
    ribbon.press(forDuration: 0.8)
    let empty = app.buttons["No bookmarks yet"]
    XCTAssertTrue(empty.waitForExistence(timeout: 5))
    XCTAssertFalse(empty.isEnabled)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.75)).tap()
    XCTAssertTrue(empty.waitForNonExistence(timeout: 5))
    XCTAssertTrue(ribbon.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(ribbon.label, "Bookmark page", "Opening an empty menu must not toggle the bookmark")

    tap(ribbon)
    XCTAssertTrue(ribbon.wait(for: \.label, toEqual: "Remove bookmark", timeout: 5))
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    XCTAssertTrue(ribbon.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    tap(ribbon)
    XCTAssertTrue(ribbon.wait(for: \.label, toEqual: "Remove bookmark", timeout: 5))
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    XCTAssertTrue(ribbon.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    XCTAssertEqual(ribbon.label, "Bookmark page")

    ribbon.press(forDuration: 0.8)
    let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Go to page 1")).firstMatch
    let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Go to page 2")).firstMatch
    XCTAssertTrue(first.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(second.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertLessThan(first.frame.minY, second.frame.minY)
    capture("book-ribbon-saved-locations", app: app)
    first.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    XCTAssertEqual(ribbon.label, "Remove bookmark")

    XCTAssertTrue(ribbon.wait(for: \.isHittable, toEqual: true, timeout: 5))
    ribbon.press(forDuration: 0.8)
    tap(first)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    XCTAssertEqual(ribbon.label, "Remove bookmark", "Selecting the current bookmark must not remove it")
    tap(navigation)
    tap(app.buttons["Back to page 3"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    XCTAssertEqual(ribbon.label, "Bookmark page", "Jumping from an unmarked page must not mark the origin")
    XCTAssertTrue(app.buttons["book-mark-finished"].wait(for: \.isSelected, toEqual: true, timeout: 5))
  }

  @MainActor func testLibraryBookmarksCombineBooksAndOpenSavedPages() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    defer { app.terminate() }
    openCollection("Books", app: app)
    tap(app.browseTabButtons["Library"])
    let position = app.staticTexts["book-position"]
    let mark = app.buttons["book-bookmark"]
    let back = app.navigationBars.buttons["Back"].firstMatch
    func open(_ id: String) {
      let book = app.buttons["media-item-" + id].firstMatch
      revealInBrowse(book, app: app)
      tap(book)
      tap(app.buttons["book-read"])
    }
    func changeMark(to selected: Bool) {
      tap(mark)
      XCTAssertTrue(mark.wait(for: \.label, toEqual: selected ? "Remove bookmark" : "Bookmark page", timeout: 5))
      XCTAssertTrue(mark.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    }
    open("coast")
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    tap(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    changeMark(to: true)
    tap(back)
    tap(back)
    open("fieldwork")
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 5))
    changeMark(to: true)
    tap(back)
    tap(back)

    let tab = app.buttons["book-tab-Bookmarks"]
    revealBookTab(tab, in: app)
    let pdf = app.buttons["library-bookmark-demo-coast-2"]
    let epub = app.buttons["library-bookmark-demo-fieldwork-1"]
    XCTAssertTrue(epub.appears(within: 7))
    if !pdf.isHittable { app.swipeUp() }
    XCTAssertTrue(pdf.wait(for: \.isHittable, toEqual: true, timeout: 5))
    capture("library-bookmarks", app: app)
    tap(pdf)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 6))
    XCTAssertEqual(mark.label, "Remove bookmark")
    changeMark(to: false)
    tap(back)
    XCTAssertTrue(pdf.waitForNonExistence(timeout: 7))
    XCTAssertTrue(epub.wait(for: \.isHittable, toEqual: true, timeout: 5))
    tap(epub)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 2", timeout: 6))
    XCTAssertEqual(mark.label, "Remove bookmark")
    changeMark(to: false)
    tap(back)
    XCTAssertTrue(app.staticTexts["No bookmarks yet"].appears(within: 7))
    XCTAssertTrue(tab.isSelected)
  }

  @MainActor func testSearchScannedPageOnDevice() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    tap(book)
    tap(app.buttons["book-read"])
    tap(app.buttons["book-pages"])
    tap(app.buttons["book-pages-Search"])
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("distant")
    let scan = app.buttons["book-scan-search"]
    tap(scan)
    let match = app.buttons["book-page-1"]
    XCTAssertTrue(match.wait(for: \.isHittable, toEqual: true, timeout: 20))
    XCTAssertFalse(scan.exists)
    XCTAssertTrue(match.isSelected)
    let tab = app.buttons["book-pages-Search"].frame
    XCTAssertLessThan(app.scrollViews["book-page-grid"].frame.minY, tab.midY)
    XCTAssertGreaterThan(match.frame.minY, tab.maxY + 4)
    capture("reader-scanned-page-match", app: app)
    match.tap()
    let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'distant'")).firstMatch
    XCTAssertTrue(result.waitForExistence(timeout: 4))
    capture("reader-search-scan", app: app)
    let open = app.buttons["book-open-match"]
    XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(open.label, "Open page 1")
    let image = try XCTUnwrap(open.screenshot().image.cgImage)
    let bounds = CGRect(origin: .zero, size: open.frame.size)
    let pixels = try stride(from: bounds.midX - 50, to: bounds.midX + 50, by: 1).map {
      try screenColor(image, screen: bounds, xOffset: $0, y: bounds.midY)
    }
    XCTAssertTrue(pixels.contains { $0.allSatisfy { $0 < 120 } }, "Expected dark text")
    XCTAssertTrue(pixels.contains { $0.allSatisfy { $0 > 190 } }, "Expected light fill")
    open.tap()
    XCTAssertTrue(app.staticTexts["book-position"].wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    tap(app.buttons["book-pages"])
    tap(app.buttons["book-pages-Search"])
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("distant")
    XCTAssertTrue(app.buttons["book-page-2"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(match.waitForExistence(timeout: 4))
    XCTAssertFalse(scan.exists)
  }

  @MainActor func checkReaderGlass(
    _ labels: [CGRect], image: CGImage, screen: CGRect, dark: Bool,
    file: StaticString = #filePath, line: UInt = #line
  ) throws {
    var surfaces = [Int]()
    for label in labels {
      let samples = try stride(from: label.minX, to: label.maxX, by: 1).map { x in
        try screenColor(image, screen: screen, xOffset: x - screen.minX, y: label.midY)
      }
      let luminance = samples.map { rgb in
        zip(rgb, [0.2126, 0.7152, 0.0722]).reduce(0.0) { sum, pair in
          let v = Double(pair.0) / 255
          return sum + pair.1 * (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
        }
      }
      let lightest = try XCTUnwrap(luminance.max())
      let darkest = try XCTUnwrap(luminance.min())
      XCTAssertGreaterThanOrEqual((lightest + 0.05) / (darkest + 0.05), 4.5,
        "Keep text distinct from its glass", file: file, line: line)
      let green = samples.map { $0[1] }.sorted()
      XCTAssertGreaterThan(green[green.count - 1] - green[0], 100,
        "The label must stand out from its background", file: file, line: line)
      let glass = green[dark ? green.count / 4 : 3 * green.count / 4]
      surfaces.append(glass)
      if dark {
        XCTAssertLessThan(glass, 136, "Use dark glass on dark paper", file: file, line: line)
      } else {
        XCTAssertGreaterThan(glass, 136, "Use light glass on bright paper", file: file, line: line)
      }
    }
    let spread = try XCTUnwrap(surfaces.max()) - XCTUnwrap(surfaces.min())
    XCTAssertLessThan(spread, 64, "Title and page count should match on uniform paper", file: file, line: line)
  }

  @MainActor func testReaderGlassMatchesDarkPaperInLightMode() throws {
    continueAfterFailure = false
    let app = launchFixture("--amber-reader", "--appearance-light")
    defer { app.terminate() }
    let title = app.staticTexts["book-reader-title"]
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(title.appears(within: 6))
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    try checkReaderGlass([title.frame, position.frame], image: image, screen: app.frame, dark: true)
    for y in [title.frame.midY, position.frame.midY] {
      let paper = try screenColor(image, screen: app.frame, y: y)
      XCTAssertLessThan(try XCTUnwrap(paper.max()), 50,
        "Expected dark paper outside the controls at \(y), got \(paper)")
    }
    capture("light-controls-amber-paper", app: app)
  }

  @MainActor func testReaderAppearanceBookmarksAndFinishedShelf() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    let position = app.staticTexts["book-position"]
    let read = app.buttons["book-read"]
    let appearance = app.buttons["book-appearance"]
    let dark = app.buttons["reader-theme-Black"]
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
    XCTAssertTrue(appearance.exists)
    tap(appearance)
    chooseReaderPreset("Original", in: app)
    tap(app.buttons["reader-style-done"])
    let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let title = app.staticTexts["book-reader-title"]
    XCTAssertTrue(title.appears(within: 5))
    XCTAssertEqual(title.label, "On distant shores")
    let screen = app.frame
    let pages = app.buttons["book-pages"].frame
    XCTAssertGreaterThanOrEqual(pages.minX - screen.minX, 16)
    XCTAssertGreaterThanOrEqual(screen.maxX - appearance.frame.maxX, 16)
    XCTAssertGreaterThanOrEqual(pages.minY - position.frame.maxY, 4)
    let barCenters = [back.frame.midY, position.frame.midY]
    capture("original-controls", app: app)
    let controls = try XCTUnwrap(app.screenshot().image.cgImage)
    try checkReaderGlass([title.frame, position.frame], image: controls, screen: screen, dark: false)
    center.tap()
    XCTAssertTrue(position.waitForNonExistence(timeout: 4))
    XCTAssertTrue(title.waitForNonExistence(timeout: 4))
    capture("original-quiet", app: app)
    let quiet = try XCTUnwrap(app.screenshot().image.cgImage)
    for y in barCenters {
      let visible = try screenColor(controls, screen: screen, y: y)
      XCTAssertTrue(visible.allSatisfy { $0 > 225 }, "The white PDF should show outside the controls")
      let edge = try screenColor(quiet, screen: screen, xOffset: screen.width * 0.22, y: y)
      XCTAssertTrue(edge.allSatisfy { $0 > 247 }, "No shading should remain outside the printed page")
    }
    center.tap()
    XCTAssertTrue(position.waitForExistence(timeout: 4))
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    capture("book-original-folio", app: app)
    switchPDFMode("Reader", in: app)
    XCTAssertTrue(appearance.waitForExistence(timeout: 6))
    let content = app.descendants(matching: .any).matching(identifier: "reader-content").firstMatch
    XCTAssertTrue(content.waitForExistence(timeout: 5))
    app.swipeRight()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 5))
    let printed = app.staticTexts["book-printed-label"]
    XCTAssertTrue(printed.waitForExistence(timeout: 3))
    capture("reader-printed", app: app)
    let recognize = app.buttons["book-recognize"]
    XCTAssertTrue(recognize.waitForExistence(timeout: 3))
    recognize.tap()
    XCTAssertTrue(app.staticTexts["book-recognized-label"].waitForExistence(timeout: 15))
    XCTAssertTrue(content.waitForExistence(timeout: 3))
    capture("reader-recognized", app: app)
    recognize.tap()
    XCTAssertTrue(printed.waitForExistence(timeout: 4))
    switchPDFMode("Original", in: app)
    XCTAssertTrue(printed.waitForNonExistence(timeout: 4))
    switchPDFMode("Reader", in: app)
    XCTAssertTrue(appearance.waitForExistence(timeout: 4))
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    XCTAssertTrue(content.waitForExistence(timeout: 5))
    XCTAssertFalse(printed.exists)
    tap(appearance)
    chooseReaderPreset("Paper", in: app)
    tap(app.buttons["reader-style-done"])
    capture("book-reader-paper", app: app)
    checkReaderChrome(app, content: content, position: position, captureName: "reader-paper-quiet")
    let top = content.coordinate(withNormalizedOffset: .zero)
    let firstWord = top.withOffset(CGVector(dx: 13, dy: 15))
    let endHandle = top.withOffset(CGVector(dx: 26, dy: 34))
    let lastWord = top.withOffset(CGVector(dx: 225, dy: 15))
    firstWord.press(forDuration: 0.8)
    let copy = app.descendants(matching: .any).matching(
      NSPredicate(format: "label == 'Copy'")).firstMatch
    XCTAssertTrue(copy.waitForExistence(timeout: 4))
    capture("book-selected-word", app: app)
    endHandle.press(forDuration: 0.15, thenDragTo: lastWord)
    XCTAssertTrue(copy.waitForExistence(timeout: 4))
    XCTAssertEqual(position.label, "2 of 3")
    capture("book-selection", app: app)
    top.withOffset(CGVector(dx: 271, dy: 15)).tap()
    XCTAssertTrue(copy.waitForNonExistence(timeout: 4))
    XCTAssertTrue(position.exists, "Dismissing a selection must leave the page controls visible")
    capture("reader-selection-cleared", app: app)
    XCTAssertEqual(appearance.label, "Reading settings")
    tap(appearance)
    chooseReaderPreset("Amber", in: app)
    capture("book-reader-amber", app: app)
    chooseReaderPreset("Black", in: app)
    capture("book-reader-appearance", app: app)
    tap(app.buttons["reader-style-done"])
    tap(mark)
    XCTAssertTrue(mark.wait(for: \.label, toEqual: "Remove bookmark", timeout: 4))
    capture("book-reader-dark", app: app)
    checkReaderChrome(app, content: content, position: position, captureName: "reader-quiet")
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 5))
    XCTAssertEqual(mark.label, "Bookmark page")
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
    XCTAssertEqual(mark.label, "Remove bookmark")
    tap(appearance)
    XCTAssertTrue(dark.wait(for: \.isSelected, toEqual: true, timeout: 6))
    tap(app.buttons["reader-style-done"])
    tap(back)
    XCTAssertTrue(read.waitForExistence(timeout: 5))
    tap(back)
    tap(app.browseTabButtons["Library"])
    let shelf = app.buttons["book-tab-Finished"]
    XCTAssertTrue(app.buttons["book-tab-All"].waitForExistence(timeout: 5))
    revealBookTab(shelf, in: app)
    XCTAssertTrue(book.waitForExistence(timeout: 6))
  }

  @MainActor func testFinishedBooksTimelineGridAndUndoPreserveResume() {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    let book = app.buttons["media-item-coast"].firstMatch
    let audio = app.buttons["media-item-sound"].firstMatch
    let read = app.buttons["book-read"]
    let position = app.staticTexts["book-position"]
    let back = app.navigationBars.buttons["Back"].firstMatch
    let finished = app.buttons["book-list-finished"]

    openCollection("Books", app: app)
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    tap(book)
    tap(read)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 8))
    app.swipeLeft()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    tap(back)
    tap(app.buttons["progress-options"])
    tap(finished)
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: true, timeout: 5))
    tap(back)

    XCTAssertTrue(audio.wait(for: \.isHittable, toEqual: true, timeout: 6))
    audio.press(forDuration: 0.8)
    tap(finished)
    XCTAssertTrue(app.buttons["book-continue-audio"].waitForNonExistence(timeout: 5))
    let shelf = app.buttons["media-all-finished"]
    XCTAssertTrue(shelf.waitForExistence(timeout: 6))
    if !shelf.isHittable { revealInBrowse(shelf, app: app) }
    tap(shelf)
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(app.buttons["book-tab-Finished"].wait(for: \.isSelected, toEqual: true, timeout: 5))

    let layout = app.buttons["finished-layout"]
    XCTAssertTrue(hasValue("Timeline", in: layout))
    let undated = app.staticTexts["finished-year-unknown"]
    XCTAssertTrue(undated.waitForExistence(timeout: 6))
    XCTAssertTrue(book.exists)
    XCTAssertTrue(audio.exists)
    XCTAssertLessThan(book.frame.midY, undated.frame.midY)
    XCTAssertLessThan(undated.frame.midY, audio.frame.midY)
    capture("books-finished-timeline", app: app)

    tap(layout)
    tap(app.buttons["Grid"])
    XCTAssertTrue(hasValue("Grid", in: layout))
    XCTAssertTrue(undated.waitForNonExistence(timeout: 5))
    XCTAssertTrue(book.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(audio.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertNotEqual(book.frame.midX, audio.frame.midX)
    capture("books-finished-grid", app: app)

    for item in [audio, book] {
      XCTAssertTrue(item.wait(for: \.isHittable, toEqual: true, timeout: 5))
      item.press(forDuration: 0.8)
      XCTAssertTrue(finished.wait(for: \.label, toEqual: "Undo finished", timeout: 5))
      tap(finished)
      XCTAssertTrue(item.waitForNonExistence(timeout: 5))
    }
    let reading = app.buttons["book-tab-Reading"]
    revealBookTab(reading, in: app)
    tap(audio)
    XCTAssertTrue(app.buttons["media-play"].wait(for: \.label, toEqual: "Resume at 0:06", timeout: 5))
    tap(back)
    tap(book)
    tap(read)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 8))
  }
}
