import XCTest

extension JukeboxUITests {
  @MainActor func testPlayerAppearancePersistsAndSwitchesDuringLyrics() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--paused-album")
    defer { app.terminate() }

    let settings = app.buttons["Accounts"]
    XCTAssertTrue(waitForToolbarButton(settings, in: app, timeout: 10))
    settings.tap()
    openMusicSettings(in: app)
    let row = app.buttons["settings-player-appearance"]
    XCTAssertTrue(row.waitForExistence(timeout: 5))
    let initial = try XCTUnwrap(row.value as? String)
    XCTAssertTrue(["Sleeve", "Immersive"].contains(initial))
    let other = initial == "Sleeve" ? "Immersive" : "Sleeve"
    row.tap()
    let choice = app.buttons["player-appearance-" + other.lowercased()]
    XCTAssertTrue(choice.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(choice.isSelected)
    choice.tap()
    XCTAssertTrue(choice.wait(for: \.isSelected, toEqual: true, timeout: 3))
    capture("player-appearance-settings", app: app)
    returnToMusicSettings(in: app)
    XCTAssertTrue(hasValue(other, in: row))
    returnToSettings(in: app)
    closeSettings(in: app)

    app.terminate()
    app.launch()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 10))
    mini.tap()
    let cover = app.buttons["player-cover"]
    XCTAssertTrue(cover.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue(other, in: cover))
    let title = currentPlayerTitle(app)
    let elapsed = app.staticTexts["player-elapsed"]
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:07", timeout: 5))
    let lyrics = app.buttons[other == "Immersive" ? "player-live-lyric" : "player-lyrics"]
    XCTAssertTrue(lyrics.wait(for: \.isHittable, toEqual: true, timeout: 6))
    capture("player-" + other.lowercased(), app: app)
    lyrics.tap()
    let line = app.buttons["Seek to Paper windows catch the light"]
    XCTAssertTrue(line.wait(for: \.isSelected, toEqual: true, timeout: 6))

    app.buttons["player-more"].tap()
    let menu = app.buttons["Player appearance"]
    XCTAssertTrue(menu.waitForExistence(timeout: 4))
    menu.tap()
    let restore = app.buttons[initial]
    XCTAssertTrue(restore.waitForExistence(timeout: 4))
    restore.tap()
    XCTAssertTrue(hasValue(initial, in: cover))
    XCTAssertTrue(line.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(line.isSelected)
    capture("player-appearance-lyrics", app: app)
    cover.tap()
    XCTAssertTrue(line.waitForNonExistence(timeout: 4))
    XCTAssertEqual(currentPlayerTitle(app), title)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    XCTAssertEqual(elapsed.label, "0:07")
    capture("player-" + initial.lowercased(), app: app)
    for style in [other, initial] {
      app.buttons["player-more"].tap()
      app.buttons["Player appearance"].tap()
      app.buttons[style].tap()
      XCTAssertTrue(hasValue(style, in: cover))
      XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
      XCTAssertEqual(elapsed.label, "0:07")
    }
  }
}
