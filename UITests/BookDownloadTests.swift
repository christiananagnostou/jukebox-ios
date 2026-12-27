import XCTest

extension JukeboxUITests {
  @MainActor private func tapBookControl(
    _ button: XCUIElement, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), file: file, line: line)
    button.tap()
  }

  @MainActor func testBookDownloadOpenAndRemove() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--download-library")
    defer { app.terminate() }
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"].firstMatch
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    tapBookControl(book)
    tapBookControl(app.buttons["book-download"])
    XCTAssertTrue(app.buttons["book-download-remove"].waitForExistence(timeout: 8))
    app.terminate()
    app.launchArguments.append("--disconnected")
    app.launch()
    XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 8))
    tapBookControl(app.buttons["offline-books"])
    let saved = app.buttons["book-download-coast"]
    XCTAssertTrue(saved.waitForExistence(timeout: 8))
    capture("books-offline", app: app)
    tapBookControl(saved)
    tapBookControl(app.buttons["book-read"])
    XCTAssertTrue(app.staticTexts["book-position"].waitForExistence(timeout: 8))
    tapBookControl(app.navigationBars.buttons["Back"].firstMatch)
    tapBookControl(app.buttons["book-download-remove"])
    let confirm = app.alerts["Remove download?"]
    tapBookControl(confirm.buttons["Cancel"])
    tapBookControl(app.buttons["book-download-remove"])
    tapBookControl(confirm.buttons["Remove"])
    XCTAssertTrue(app.staticTexts["No downloads yet"].waitForExistence(timeout: 6))
    XCTAssertFalse(saved.exists)
  }

  @MainActor func testAudiobookChapterTimer() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Books", app: app)
    tapBookControl(app.buttons["media-item-sound"].firstMatch)
    XCTAssertTrue(app.staticTexts["Audiobook · 0:18"].waitForExistence(timeout: 5))
    tapBookControl(app.buttons["media-play"])
    let transport = app.buttons["book-toggle"]
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 10))
    transport.tap()
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Play", timeout: 6))
    tapBookControl(app.buttons["audio-chapters"])
    tapBookControl(app.buttons["audio-chapter-0.0"])
    let elapsed = app.staticTexts["book-elapsed"]
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:00", timeout: 6))
    let sleep = app.buttons["audio-sleep"]
    tapBookControl(sleep)
    tapBookControl(app.buttons["End of chapter"])
    capture("audiobook-chapter-timer", app: app)
    tapBookControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 6))
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Play", timeout: 12))
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:06", timeout: 4))
    XCTAssertEqual(sleep.value as? String, "Off")
    tapBookControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause", timeout: 6))
    tapBookControl(app.buttons["media-close"])
  }
}
