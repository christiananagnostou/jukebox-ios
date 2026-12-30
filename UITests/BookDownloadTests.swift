import XCTest

extension JukeboxUITests {
  @MainActor func testBookDownloadOpenAndRemove() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--download-library")
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    tapControl(book)
    tapControl(app.buttons["book-download"])
    XCTAssertTrue(app.buttons["book-download-remove"].waitForExistence(timeout: 8))
    tapControl(app.browseTabButtons["Home"])
    openAccountAction("settings-downloads", in: app)
    XCTAssertTrue(app.staticTexts["No downloads yet"].appears(within: 5))
    XCTAssertFalse(app.buttons["Reconnect"].exists)
    XCTAssertFalse(app.buttons["offline-books"].exists)
    returnToSettings(in: app)
    closeSettings(in: app)
    tapControl(app.buttons["book-downloads"])
    XCTAssertTrue(app.buttons["book-download-coast"].appears(within: 6))
    app.terminate()
    app.launchArguments.append("--disconnected")
    app.launch()
    XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 8))
    tapControl(app.buttons["offline-books"])
    let saved = app.buttons["book-download-coast"]
    XCTAssertTrue(saved.waitForExistence(timeout: 8))
    capture("books-offline", app: app)
    tapControl(saved)
    tapControl(app.buttons["book-read"])
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(position.waitForExistence(timeout: 8))
    let page = app.sliders["Page"]
    XCTAssertTrue(page.waitForExistence(timeout: 5))
    tapControl(app.buttons["Next page"])
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 6))
    let ribbon = app.buttons["book-bookmark"]
    tapControl(ribbon)
    XCTAssertTrue(ribbon.wait(for: \.label, toEqual: "Remove bookmark", timeout: 5))
    XCTAssertTrue(ribbon.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    page.adjust(toNormalizedSliderPosition: 1)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 6))
    tapControl(app.navigationBars.buttons["Back"].firstMatch)
    XCTAssertTrue(app.staticTexts["Page 3 of 3 - 100%"].waitForExistence(timeout: 6))
    tapControl(app.navigationBars.buttons["BackButton"].firstMatch)
    let progress = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Page 3 of 3", "Page 3 of 3"),
      object: saved)
    XCTAssertEqual(XCTWaiter.wait(for: [progress], timeout: 5), .completed)
    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["Reconnect"].appears(within: 8))
    tapControl(app.buttons["offline-books"])
    tapControl(app.buttons["downloaded-book-bookmarks"])
    let bookmark = app.buttons["library-bookmark-demo-coast-2"]
    tapControl(bookmark)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 6))
    XCTAssertEqual(ribbon.label, "Remove bookmark")
    tapControl(ribbon)
    XCTAssertTrue(ribbon.wait(for: \.label, toEqual: "Bookmark page", timeout: 5))
    XCTAssertTrue(ribbon.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    tapControl(app.navigationBars.buttons["BackButton"].firstMatch)
    XCTAssertTrue(app.staticTexts["No bookmarks yet"].appears(within: 7))
    XCTAssertFalse(bookmark.exists)
    capture("downloaded-bookmarks-empty", app: app)
    tapControl(app.navigationBars.buttons["BackButton"].firstMatch)
    XCTAssertTrue(saved.wait(for: \.isHittable, toEqual: true, timeout: 5))
    saved.tap()
    tapControl(app.buttons["book-download-remove"])
    let confirm = app.alerts["Remove download?"]
    tapControl(confirm.buttons["Cancel"])
    tapControl(app.buttons["book-download-remove"])
    tapControl(confirm.buttons["Remove"])
    XCTAssertTrue(app.staticTexts["No downloads yet"].waitForExistence(timeout: 6))
    XCTAssertFalse(saved.exists)
  }

  @MainActor func testAudiobookChapterTimer() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Books", app: app)
    tapControl(app.buttons["media-item-sound"].firstMatch)
    XCTAssertTrue(app.staticTexts["Audiobook · 0:18"].waitForExistence(timeout: 5))
    tapControl(app.buttons["media-play"])
    let transport = app.buttons["book-toggle"]
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 10))
    transport.tap()
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Play", timeout: 6))
    tapControl(app.buttons["audio-chapters"])
    tapControl(app.buttons["audio-chapter-0.0"])
    let elapsed = app.staticTexts["book-elapsed"]
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:00", timeout: 6))
    let sleep = app.buttons["audio-sleep"]
    tapControl(sleep)
    tapControl(app.buttons["End of chapter"])
    capture("audiobook-chapter-timer", app: app)
    tapControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 6))
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Play", timeout: 12))
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:06", timeout: 4))
    XCTAssertEqual(sleep.value as? String, "Off")
    tapControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 6))
    tapControl(app.buttons["media-close"])
  }
}
