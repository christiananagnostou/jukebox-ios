import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func openCollection(
    _ title: String, app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let picker = app.buttons["media-picker"]
    guard waitForButton(picker, in: app, timeout: 20, onTimeout: { details in
      XCTFail(
        "Media picker unavailable before choosing \(title), \(details), app state \(app.state.rawValue)",
        file: file, line: line)
    }) else { return }
    #if !JUKEBOX_CI
      let captureMenu = title == "Books" && app.browseTabButtons["Search"].isSelected
    #endif
    picker.mediaButtonCenter.tap()
    let choice = app.buttons["collection-" + title.lowercased()]
    XCTAssertTrue(choice.waitForExistence(timeout: 3))
    #if !JUKEBOX_CI
      if captureMenu { capture("media-menu", app: app) }
    #endif
    choice.tap()
    let active = app.buttons.matching(
      NSPredicate(
        format: "identifier == 'media-picker' AND value == %@", title)
    ).firstMatch
    XCTAssertTrue(active.waitForExistence(timeout: 6))
    XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
  }

  @MainActor private func chooseCollection(
    _ name: String, from current: String, page: String, in app: XCUIApplication,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let tabs = app.browseTabButtons
    let picker = app.buttons["media-picker"]
    XCTAssertTrue(picker.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
    XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
    picker.mediaButtonCenter.tap()
    XCTAssertTrue(picker.wait(for: \.isSelected, toEqual: true, timeout: 5), file: file, line: line)
    XCTAssertTrue(tabs[page].isSelected)
    var previous: CGRect?
    for title in ["Music", "Movies", "Photos", "Books"] {
      let choice = app.buttons["collection-" + title.lowercased()]
      XCTAssertTrue(choice.isHittable, file: file, line: line)
      XCTAssertGreaterThanOrEqual(choice.frame.height, 44, file: file, line: line)
      XCTAssertGreaterThanOrEqual(choice.frame.width, 44, file: file, line: line)
      XCTAssertEqual(choice.isSelected, title == current)
      XCTAssertLessThan(choice.frame.maxY, picker.frame.minY)
      if let previous { XCTAssertGreaterThanOrEqual(choice.frame.minY + 1, previous.maxY) }
      previous = choice.frame
    }
    if current == "Music", page == "Library" {
      capture("split-from-library", app: app)
    }
    if name == current { picker.mediaButtonCenter.tap() }
    else { app.buttons["collection-" + name.lowercased()].tap() }
    XCTAssertTrue(tabs[page].wait(for: \.isSelected, toEqual: true, timeout: 6), file: file, line: line)
    if name != current {
      XCTAssertTrue(hasValue(name, in: app.buttons["media-picker"]), file: file, line: line)
    }
  }

  @MainActor func testSplitBarKeepsAlbumAndPlaybackAcrossPhotoDetails() throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture()
    let album = app.buttons["Open The quiet hours"].firstMatch
    revealInBrowse(album, app: app)
    album.tap()
    let second = app.buttons["song-fixture-track-1"]
    XCTAssertTrue(second.waitForExistence(timeout: 5))
    chooseCollection("Music", from: "Music", page: "Home", in: app)
    XCTAssertTrue(second.wait(for: \.isHittable, toEqual: true, timeout: 5))
    second.press(forDuration: 0.85)
    XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Add to queue"].exists)
    capture("song-menu", app: app, screen: true)
    app.buttons["Play"].firstMatch.tap()
    let mini = app.buttons["Open now playing"].firstMatch
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 6))
    toggle.tap()
    let song = try XCTUnwrap(mini.value as? String)
    XCTAssertTrue(song.contains("A place to return"))
    app.browseTabButtons["Library"].tap()
    chooseCollection("Movies", from: "Music", page: "Library", in: app)
    chooseCollection("Books", from: "Movies", page: "Library", in: app)
    chooseCollection("Photos", from: "Books", page: "Library", in: app)
    let picture = app.buttons["media-item-sea"]
    XCTAssertTrue(picture.wait(for: \.isHittable, toEqual: true, timeout: 6))
    picture.press(forDuration: 0.85)
    let info = app.buttons["Photo information"]
    XCTAssertTrue(info.waitForExistence(timeout: 4))
    capture("photo-menu", app: app, screen: true)
    info.tap()
    XCTAssertTrue(app.staticTexts["Meridian X2"].waitForExistence(timeout: 5))
    capture("photo-info-direct", app: app)
    app.buttons["Hide information"].tap()
    let close = app.buttons["photo-close"]
    XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
    close.tap()
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(mini.value as? String, song)
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertTrue(picture.isHittable)
  }

  @MainActor func testLargeTextCollectionsKeepsPlayerAndLastChoiceReachable() throws {
    continueAfterFailure = false
    let app = launchFixture("--large-text", "--appearance-dark", transportArgument)
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    let play = app.buttons["album-play"]
    XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 5))
    play.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 8))
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 4))
    let mini = app.buttons["Open now playing"].firstMatch
    let song = try XCTUnwrap(mini.value as? String)
    let collections = app.buttons["media-picker"]
    collections.mediaButtonCenter.tap()
    XCTAssertTrue(app.buttons["collection-movies"].waitForExistence(timeout: 5))
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 5))
    mini.tap()
    let close = app.buttons["close-player"]
    XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    close.tap()
    XCTAssertTrue(collections.wait(for: \.isSelected, toEqual: true, timeout: 5))
    let last = app.buttons["collection-books"]
    XCTAssertTrue(last.isHittable)
    XCTAssertLessThan(last.frame.maxY, mini.frame.minY)
    XCTAssertLessThanOrEqual(last.frame.maxX, collections.frame.maxX)
    capture("collections-large", app: app)
    last.tap()
    XCTAssertTrue(app.browseTabButtons["Home"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(hasValue("Books", in: app.buttons["media-picker"]))
    XCTAssertEqual(mini.value as? String, song)
  }

  @MainActor func testEmptySearchBroadensMusicAndRefocusesPhotos() async throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture()
    let field = showSearchField(app)
    try await enterText("Orchard lights\n", into: field, in: app, expecting: "Orchard lights", verticalOffset: 0)
    app.buttons["search-filter-Songs"].tap()
    let recovery = app.buttons["search-recovery"]
    XCTAssertTrue(recovery.wait(for: \.label, toEqual: "Search all categories", timeout: 6))
    recovery.tap()
    XCTAssertTrue(app.buttons["search-filter-All"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertEqual(field.value as? String, "Orchard lights")
    XCTAssertTrue(recovery.wait(for: \.label, toEqual: "New search", timeout: 6))
    chooseCollection("Photos", from: "Music", page: "Search", in: app)
    try await enterText("Orchard lights\n", into: field, in: app, expecting: "Orchard lights", verticalOffset: 0)
    XCTAssertTrue(recovery.wait(for: \.isHittable, toEqual: true, timeout: 6))
    recovery.tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    XCTAssertNotEqual(field.value as? String, "Orchard lights")
    dismissSearchKeyboard(app)
    chooseCollection("Music", from: "Photos", page: "Search", in: app)
    XCTAssertEqual(field.value as? String, "Orchard lights")
    XCTAssertTrue(recovery.wait(for: \.isHittable, toEqual: true, timeout: 6))
    recovery.tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    XCTAssertNotEqual(field.value as? String, "Orchard lights")
  }

  @MainActor func revealBookTab(
    _ tab: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    selectLibraryTab(tab, in: app, strip: "book-category-tabs", file: file, line: line)
  }

  @MainActor private func repeatFixtureSong(_ app: XCUIApplication) {
    let mode = app.buttons["player-repeat"]
    for value in ["all", "one"] {
      tapControl(mode)
      XCTAssertEqual(mode.value as? String, value)
    }
  }

  @MainActor func testDismissAndRestoreMiniPlayerAcrossMedia() throws {
    let app = launchPlaybackFixture()
    loadPausedFixtureAlbum(app)
    tapControl(app.buttons["Open now playing"].firstMatch)
    repeatFixtureSong(app)
    tapControl(app.buttons["close-player"])
    XCTAssertTrue(app.buttons["close-player"].waitForNonExistence(timeout: 5))
    openCollection("Movies", app: app)
    let mini = app.buttons["Open now playing"].firstMatch
    XCTAssertTrue(mini.waitForExistence(timeout: 6))
    let song = try XCTUnwrap(mini.value as? String)
    let home = app.browseTabButtons["Home"]
    let library = app.browseTabButtons["Library"]
    let original = [home.frame.midX, library.frame.midX]
    let initialY = mini.frame.midY
    let toggle = app.buttons["mini-toggle"]
    func swipe(_ distance: CGFloat, speed: XCUIGestureVelocity, hold: TimeInterval) {
      let origin = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
      origin.press(
        forDuration: 0.06, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: distance)),
        withVelocity: speed, thenHoldForDuration: hold)
    }
    func checkTabs() {
      XCTAssertEqual(home.frame.midX, original[0], accuracy: 1)
      XCTAssertEqual(library.frame.midX, original[1], accuracy: 1)
    }
    swipe(23, speed: .slow, hold: 0.25)
    XCTAssertTrue(mini.isHittable)
    XCTAssertEqual(mini.frame.midY, initialY, accuracy: 1)
    XCTAssertEqual(toggle.label, "Play")
    for playing in [false, true] {
      if playing {
        toggle.tap()
        XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 4))
      }
      mini.press(forDuration: 0.34)
      let hide = app.buttons["player-action-eye.slash"]
      XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 4))
      XCTAssertTrue(app.buttons["player-action-music.note"].isHittable)
      XCTAssertFalse(app.buttons["Pause and hide player"].exists)
      XCTAssertLessThanOrEqual(hide.frame.maxY, mini.frame.minY)
      if playing {
        let point = hide.frame
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.2)).tap()
        XCTAssertTrue(hide.waitForNonExistence(timeout: 3))
        let from = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let target = from.withOffset(CGVector(dx: point.midX - mini.frame.midX, dy: point.midY - mini.frame.midY))
        from.press(forDuration: 0.35, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.14)
      } else {
        capture("player-menu-wide", app: app)
        hide.tap()
      }
      XCTAssertTrue(mini.waitForNonExistence(timeout: 4))
      XCTAssertTrue(toggle.waitForNonExistence(timeout: 4))
      checkTabs()
      if !playing { capture("media-after-player-gesture", app: app) }
      let picker = app.buttons["media-picker"]
      XCTAssertTrue(picker.isHittable)
      picker.mediaButtonCenter.press(forDuration: 0.85)
      let restore = app.buttons["Show player"]
      XCTAssertTrue(restore.waitForExistence(timeout: 5))
      if !playing { capture("media-menu-hidden-player", app: app) }
      restore.tap()
      XCTAssertTrue(mini.waitForExistence(timeout: 4))
      XCTAssertEqual(toggle.label, playing ? "Pause" : "Play")
      XCTAssertEqual(mini.value as? String, song)
      XCTAssertEqual(mini.frame.midY, initialY, accuracy: 1)
      checkTabs()
    }
    mini.tap()
    XCTAssertTrue(app.navigationBars["Now playing"].waitForExistence(timeout: 4))
  }

  @MainActor func testPlayerPullAndReleasePerformance() {
    continueAfterFailure = false
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    let open = app.buttons["Open now playing"]
    let next = app.buttons["Next track"]
    XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let wide = open.frame
    let tabs = app.browseTabs.frame
    let picker = app.buttons["media-picker"]
    let corner = picker.frame
    let options = XCTMeasureOptions()
    options.iterationCount = 5
    measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app)], options: options) {
      for dy: CGFloat in [78, -116] {
        let start = open.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: dy)),
          withVelocity: XCUIGestureVelocity(rawValue: 88), thenHoldForDuration: 0.25)
        XCTAssertEqual(next.exists && next.isHittable, dy < 0)
        XCTAssertEqual(app.browseTabs.frame.midY, tabs.midY, accuracy: 1)
        XCTAssertEqual(picker.frame, corner)
      }
      XCTAssertEqual(open.frame, wide)
    }
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertFalse(app.buttons["player-toggle"].exists)
  }

  @MainActor func testSplitBarKeepsPlaybackAndMediaGesturesIndependent() async throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let picker = app.buttons["media-picker"]
    let home = app.browseTabButtons["Home"]
    XCTAssertTrue(picker.waitForExistence(timeout: 8))
    XCTAssertTrue(home.isSelected)
    XCTAssertFalse(app.otherElements["mini-player"].exists)
    capture("split-no-queue", app: app)
    let button = picker.mediaButtonCenter
    button.press(forDuration: 0.65)
    let initialChoice = app.buttons["collection-movies"]
    XCTAssertTrue(initialChoice.wait(for: \.isHittable, toEqual: true, timeout: 3))
    let movies = try await settledControlFrame(initialChoice, in: app, timeout: 3)
    button.tap()
    XCTAssertTrue(initialChoice.waitForNonExistence(timeout: 3))
    XCTAssertTrue(picker.wait(for: \.isSelected, toEqual: false, timeout: 3))
    let origin = try await settledControlFrame(picker, in: app, timeout: 3)
    XCTAssertTrue(app.frame.contains(movies) && app.frame.contains(origin))
    button.press(forDuration: 0.4, thenDragTo: button.withOffset(CGVector(
      dx: movies.midX - origin.midX, dy: movies.midY - origin.midY)),
      withVelocity: .slow, thenHoldForDuration: 0.1)
    XCTAssertTrue(hasValue("Movies", in: picker))
    openCollection("Music", app: app)
    loadPausedFixtureAlbum(app)
    let mini = app.otherElements["mini-player"]
    let open = app.buttons["Open now playing"]
    let toggle = app.buttons["mini-toggle"]
    let song = try XCTUnwrap(open.value as? String)
    let wide = mini.frame
    let next = app.buttons["Next track"]
    let trailingInset = wide.maxX - next.frame.maxX
    XCTAssertEqual(toggle.frame.maxX, next.frame.minX, accuracy: 1)
    XCTAssertGreaterThanOrEqual(next.frame.width, 44)
    func checkInsets(_ player: CGRect, docked: Bool) {
      let group = app.browseTabs.frame
      let corner = picker.frame
      let gap = corner.minX - group.maxX
      let search = app.browseTabButtons["Search"].frame
      let library = app.browseTabButtons["Library"].frame
      XCTAssertEqual(search.midX - home.frame.midX, library.midX - search.midX, accuracy: 1)
      XCTAssertEqual(gap, 10, accuracy: 1)
      XCTAssertEqual(group.midY, corner.midY, accuracy: 1)
      XCTAssertEqual(group.height, 54, accuracy: 1)
      if docked {
        XCTAssertEqual(group.minX - player.maxX, gap, accuracy: 1)
      } else {
        XCTAssertEqual(group.minX, player.minX, accuracy: 1)
        XCTAssertEqual(corner.maxX, player.maxX, accuracy: 1)
        XCTAssertEqual(group.minY - player.maxY, gap, accuracy: 1)
      }
    }
    checkInsets(wide, docked: false)
    let fullTabWidth = home.frame.width
    func drag(_ control: XCUIElement, x: CGFloat = 0, y: CGFloat, speed: XCUIGestureVelocity = .slow) {
      let start = control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)),
        withVelocity: speed, thenHoldForDuration: 0.3)
    }
    func checkDock(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
      XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 4), file: file, line: line)
      XCTAssertEqual(toggle.label, label, file: file, line: line)
      XCTAssertEqual(open.value as? String, song, file: file, line: line)
      XCTAssertFalse(next.exists && next.isHittable, "Next accepted input while docked", file: file, line: line)
      XCTAssertFalse(app.buttons["player-toggle"].exists, "Full player opened while docking", file: file, line: line)
      XCTAssertEqual(mini.frame.midY, picker.frame.midY, accuracy: 1, file: file, line: line)
      XCTAssertTrue(open.frame.intersection(toggle.frame).isEmpty)
      XCTAssertLessThan(mini.frame.maxX, picker.frame.minX)
      XCTAssertTrue(toggle.isHittable)
    }
    func checkTouchTargets() {
      for control in [open, toggle, picker] {
        XCTAssertTrue(control.isHittable)
        XCTAssertGreaterThanOrEqual(control.frame.height, 44)
        XCTAssertGreaterThanOrEqual(control.frame.width, 44)
      }
    }
    func tapCoverAndReturn(to frame: CGRect) {
      let cover = open.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
      cover.withOffset(CGVector(dx: 22, dy: 0)).tap()
      let play = app.buttons["player-toggle"]
      XCTAssertTrue(play.waitForExistence(timeout: 5))
      XCTAssertEqual(play.label, "Play")
      if frame == wide { repeatFixtureSong(app) }
      app.buttons["close-player"].tap()
      XCTAssertTrue(open.wait(for: \.isHittable, toEqual: true, timeout: 4))
      XCTAssertEqual(mini.frame, frame)
      XCTAssertEqual(open.value as? String, song)
      XCTAssertEqual(toggle.label, "Play")
    }
    capture("split-expanded", app: app)
    tapCoverAndReturn(to: wide)
    drag(open, y: 16)
    drag(open, x: 58, y: 4)
    XCTAssertEqual(mini.frame, wide)
    XCTAssertEqual(toggle.label, "Play")
    let slow = XCUIGestureVelocity(rawValue: 46)
    drag(open, y: 78, speed: slow)
    checkDock("Play")
    checkTouchTargets()
    XCTAssertLessThan(home.frame.width, fullTabWidth)
    let dock = mini.frame
    XCTAssertEqual(dock.maxX - toggle.frame.maxX, trailingInset, accuracy: 1)
    checkInsets(dock, docked: true)
    let tabs = home.frame.union(app.browseTabButtons["Library"].frame)
    XCTAssertEqual(dock.minX, wide.minX, accuracy: 1)
    XCTAssertGreaterThanOrEqual(tabs.minX - dock.maxX, 5)
    XCTAssertGreaterThanOrEqual(picker.frame.minX - tabs.maxX, 5)
    for name in ["Home", "Search", "Library"] {
      let frame = app.browseTabButtons[name].frame
      XCTAssertGreaterThanOrEqual(frame.width, 44, name)
      XCTAssertGreaterThanOrEqual(frame.height, 44, name)
    }
    capture("split-docked", app: app)
    open.press(forDuration: 0.34)
    let hide = app.buttons["player-action-eye.slash"]
    XCTAssertTrue(hide.waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["player-action-music.note"].isHittable)
    XCTAssertTrue(app.buttons["player-action-forward.end"].isHittable)
    capture("player-menu-docked", app: app)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.28)).tap()
    XCTAssertTrue(hide.waitForNonExistence(timeout: 3))
    checkDock("Play")
    picker.mediaButtonCenter.tap()
    XCTAssertTrue(app.buttons["collection-books"].waitForExistence(timeout: 4))
    checkDock("Play")
    XCTAssertEqual(mini.frame, dock)
    capture("corner-menu", app: app)
    let photos = app.buttons["collection-photos"]
    let point = photos.frame
    XCTAssertLessThan(point.maxY, picker.frame.minY)
    XCTAssertTrue(app.buttons["collection-music"].isSelected)
    XCTAssertTrue(home.isSelected)
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 3))
    checkDock("Pause")
    XCTAssertTrue(picker.isSelected)
    picker.mediaButtonCenter.tap()
    XCTAssertTrue(photos.waitForNonExistence(timeout: 4))
    XCTAssertTrue(home.isSelected)
    XCTAssertEqual(toggle.label, "Pause")
    drag(toggle, y: -54)
    checkDock("Pause")
    toggle.tap()
    checkDock("Play")
    let corner = picker.mediaButtonCenter
    let destination = corner.withOffset(CGVector(dx: point.midX - picker.frame.midX, dy: point.midY - picker.frame.midY))
    corner.press(forDuration: 0.38, thenDragTo: corner.withOffset(CGVector(dx: -274, dy: -145)),
      withVelocity: .slow, thenHoldForDuration: 0.12)
    XCTAssertTrue(photos.waitForNonExistence(timeout: 3))
    XCTAssertEqual(mini.frame, dock)
    XCTAssertTrue(home.isSelected)
    checkDock("Play")
    corner.press(forDuration: 0.38, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.12)
    XCTAssertTrue(hasValue("Photos", in: picker))
    checkDock("Play")
    XCTAssertEqual(mini.frame, dock)
    corner.press(forDuration: 0.45)
    let books = app.buttons["collection-books"]
    XCTAssertTrue(books.wait(for: \.isHittable, toEqual: true, timeout: 3))
    books.tap()
    XCTAssertTrue(hasValue("Books", in: picker))
    checkDock("Play")
    XCTAssertEqual(mini.frame, dock)
    app.browseTabButtons["Library"].tap()
    checkDock("Play")
    picker.mediaButtonCenter.tap()
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    checkDock("Play")
    tapCoverAndReturn(to: dock)
    checkDock("Play")
    drag(open, y: -78, speed: slow)
    XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(open.value as? String, song)
    XCTAssertEqual(mini.frame, wide)
    XCTAssertFalse(app.buttons["player-toggle"].exists)
    toggle.tap()
    drag(toggle, y: 58)
    checkDock("Pause")
    toggle.tap()
    drag(open, y: -78, speed: slow)
    XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(toggle.label, "Play")
    drag(open, y: 78)
    checkDock("Play")
    drag(open, y: -78)
    XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(toggle.frame.maxX, next.frame.minX, accuracy: 1)
    XCTAssertEqual(mini.frame.maxX - next.frame.maxX, trailingInset, accuracy: 1)
    next.tap()
    let advanced = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value BEGINSWITH %@", "A place to return,"), object: open)
    let outcome = await XCTWaiter.fulfillment(of: [advanced], timeout: 5)
    XCTAssertEqual(outcome, .completed)
    let title = app.staticTexts["mini-title"]
    XCTAssertTrue(title.wait(for: \.label, toEqual: "A place to return", timeout: 5))
    open.tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 4))
  }

  @MainActor func testMovieStartsAndReturnsToMusic() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    openCollection("Movies", app: app)
    let movie = app.buttons["media-item-tide"]
    XCTAssertTrue(movie.waitForExistence(timeout: 4))
    capture("movies-shelf", app: app)
    movie.tap()
    let play = app.buttons["media-play"]
    XCTAssertTrue(play.waitForExistence(timeout: 4))
    XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
    XCTAssertTrue(app.buttons["media-picker"].isHittable)
    XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 8))
    XCTAssertGreaterThanOrEqual(play.frame.height, 44)
    XCTAssertTrue(app.staticTexts["About"].exists)
    capture("movie-detail", app: app)
    XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 5))
    play.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["media-player"].firstMatch.waitForExistence(timeout: 15),
      "Movie did not open. Play control visible \(play.exists)")
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    capture("movie-playing", app: app)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
      .press(
        forDuration: 0.05,
        thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)),
        withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(play.waitForExistence(timeout: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(movie.waitForExistence(timeout: 4))
    openCollection("Music", app: app)
    XCTAssertTrue(app.buttons["home-customize"].waitForExistence(timeout: 4))
  }

  @MainActor func testNativeHomePullRefreshesEachCollectionOnce() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--single-library", "--appearance-dark")
    for (title, marker) in [
      ("Music", "music-discovery"), ("Photos", "photo-year-picker"),
      ("Movies", "media-all-newest"), ("Books", "book-continue"),
    ] {
      if title != "Music" { openCollection(title, app: app) }
      let header = app.buttons["home-customize"].firstMatch
      XCTAssertTrue(header.wait(for: \.isHittable, toEqual: true, timeout: 12))
      let item = app.descendants(matching: .any)[marker].firstMatch
      XCTAssertTrue(item.appears(within: 12), title)
      let home = app.scrollViews["home-scroll"].firstMatch
      let value = try XCTUnwrap(home.value as? String, title)
      XCTAssertTrue(value.hasPrefix("Revision "), title)
      let before = try XCTUnwrap(Int(value.dropFirst("Revision ".count)), title)
      let y = item.frame.minY
      let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
        CGVector(dx: app.frame.width * 0.43, dy: header.frame.maxY + 21))
      let distance = min(app.frame.height * 0.5, app.frame.height - header.frame.maxY - 65)
      start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
        withVelocity: XCUIGestureVelocity(rawValue: 350), thenHoldForDuration: 0.2)
      XCTAssertTrue(hasValue("Revision \(before + 1)", in: home), title)
      XCTAssertEqual(item.frame.minY, y, accuracy: 2, title)
    }
  }

  @MainActor func testHomeShelvesStayWithTheirCollectionAndPhotosOpenFromTheTimeline() throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let editor = app.buttons["home-customize"]
    let done = app.buttons["Done"]
    XCTAssertTrue(waitForButton(editor, in: app, timeout: 10))
    XCTAssertTrue(app.buttons["music-discovery"].appears(within: 8))
    capture("home-music", app: app)
    openCollection("Photos", app: app)
    let picker = app.descendants(matching: .any)["photo-year-picker"].firstMatch
    XCTAssertTrue(picker.appears(within: 6))
    XCTAssertEqual(picker.value as? String, "2025")
    let folders = app.buttons["photo-show-folders"]
    XCTAssertLessThan(picker.frame.maxY, folders.frame.midY)
    capture("home-photos", app: app)
    let startYear = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.35))
    let middleYear = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.35))
    startYear.press(forDuration: 0.08, thenDragTo: middleYear, withVelocity: .slow, thenHoldForDuration: 0)
    XCTAssertTrue(hasValue("2023", in: picker))
    XCTAssertTrue(app.buttons["media-item-sunrise"].firstMatch.appears(within: 5))
    capture("photo-year-scrub", app: app)
    picker.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.35)).tap()
    XCTAssertTrue(hasValue("1998", in: picker))
    let print = app.buttons["media-item-print"].firstMatch
    XCTAssertTrue(waitForButton(print, in: app, timeout: 5))
    XCTAssertLessThanOrEqual(print.frame.maxY, picker.frame.minY + 1)
    print.tap()
    let close = app.buttons["photo-close"]
    XCTAssertTrue(waitForButton(close, in: app, timeout: 5))
    close.tap()
    XCTAssertTrue(hasValue("1998", in: picker))
    tapControl(editor)
    tapControl(app.buttons["Move Library shortcuts"])
    tapControl(app.buttons["Move earlier"])
    tapControl(app.buttons["Hide Favorites"])
    tapControl(done)
    XCTAssertTrue(waitForButton(folders, in: app, timeout: 5))
    XCTAssertLessThan(folders.frame.maxY, picker.frame.minY)
    XCTAssertFalse(app.buttons["photo-favorites"].exists)
    openCollection("Movies", app: app)
    XCTAssertTrue(app.buttons["media-all-newest"].appears(within: 6))
    capture("home-movies", app: app)
    tapControl(editor)
    XCTAssertTrue(app.buttons["Hide Favorites"].appears(within: 5))
    XCTAssertFalse(app.buttons["Move Photo timeline"].exists)
    tapControl(done)
    openCollection("Books", app: app)
    XCTAssertTrue(app.buttons["book-continue"].appears(within: 8))
    capture("home-books", app: app)
    openCollection("Photos", app: app)
    XCTAssertTrue(waitForButton(folders, in: app, timeout: 6))
    XCTAssertLessThan(folders.frame.maxY, picker.frame.minY)
    tapControl(editor)
    XCTAssertTrue(app.buttons["Show Favorites"].appears(within: 5))
    tapControl(app.buttons["Restore default layout"])
    tapControl(done)
    XCTAssertTrue(waitForButton(folders, in: app, timeout: 5))
    XCTAssertLessThan(picker.frame.maxY, folders.frame.midY)
    XCTAssertTrue(app.buttons["photo-favorites"].appears(within: 5))
  }

  @MainActor func testPhotoHomeDragsPinnedFolders() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Photos", app: app)
    tapControl(app.buttons["photo-show-folders"])
    XCTAssertTrue(app.buttons["photo-tab-Folders"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    let trips = app.buttons["media-folder-trips"]
    let paper = app.buttons["media-folder-paper"]
    let edit = app.buttons["photo-reorder-pins"]
    for folder in [paper, trips] {
      XCTAssertTrue(waitForButton(folder, in: app, timeout: 5))
      folder.press(forDuration: 0.85)
      let pin = app.buttons["Pin to Home"]
      tapControl(pin)
      XCTAssertTrue(pin.waitForNonExistence(timeout: 5))
    }
    XCTAssertTrue(edit.appears(within: 5))
    let home = app.browseTabButtons["Home"]
    tapControl(home)
    let shelf = app.buttons["See all pinned folders"]
    XCTAssertTrue(shelf.appears(within: 5))
    XCTAssertTrue(trips.appears(within: 5))
    if trips.frame.maxY > app.browseTabs.frame.minY {
      dragBrowsePage(app, points: -180)
    }
    XCTAssertTrue(waitForButton(trips, in: app, timeout: 5))
    XCTAssertTrue(waitForButton(paper, in: app, timeout: 5))
    let firstSlot = trips.frame
    let secondSlot = paper.frame
    XCTAssertFalse(firstSlot.intersects(secondSlot))
    let leading: CGFloat = firstSlot.midX < secondSlot.midX ? 0.2 : 0.8
    capture("photo-pins-before-drag", app: app)
    let start = paper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
    let end = trips.coordinate(withNormalizedOffset: CGVector(dx: leading, dy: 0.4))
    start.press(forDuration: 0.4, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    XCTAssertTrue(paper.wait(for: \.frame, toEqual: firstSlot, timeout: 5))
    XCTAssertEqual(trips.frame.midX, secondSlot.midX, accuracy: 1)
    capture("photo-pins-after-drag", app: app)

    tapControl(shelf)
    tapControl(edit)
    let later = app.buttons["photo-pin-later-paper"]
    let earlier = app.buttons["photo-pin-earlier-trips"]
    XCTAssertTrue(later.appears(within: 5))
    XCTAssertTrue(earlier.appears(within: 5))
    XCTAssertLessThan(later.frame.maxY, earlier.frame.minY)
    capture("photo-pins-library-order", app: app)
    tapControl(earlier)
    XCTAssertTrue(earlier.wait(for: \.isEnabled, toEqual: false, timeout: 5))
    tapControl(home)
    XCTAssertTrue(shelf.appears(within: 5))
    XCTAssertEqual(trips.frame.midX, firstSlot.midX, accuracy: 1)
    XCTAssertEqual(paper.frame.midX, secondSlot.midX, accuracy: 1)
    trips.press(forDuration: 0.85)
    tapControl(app.buttons["Unpin folder"])
    XCTAssertTrue(trips.waitForNonExistence(timeout: 5))
    tapControl(paper)
    XCTAssertTrue(app.buttons["photo-pin-paper"].appears(within: 5))
  }

  @MainActor func testPhotoDashboardPinsFoldersAndOffersAnExplicitImport() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Photos", app: app)
    let add = app.buttons["photo-add"]
    XCTAssertTrue(add.waitForExistence(timeout: 6))
    let customize = app.buttons["home-customize"]
    assertOppositeSettings(customize, in: app)
    XCTAssertTrue(add.isHittable)
    XCTAssertGreaterThanOrEqual(add.frame.width, 44)
    XCTAssertGreaterThanOrEqual(add.frame.height, 44)
    XCTAssertEqual(add.frame.midY, customize.frame.midY, accuracy: 2)
    XCTAssertTrue((0...12).contains(customize.frame.minX - add.frame.maxX))
    XCTAssertEqual(add.value as? String, "Default photo library")

    let folders = app.buttons["photo-show-folders"]
    XCTAssertTrue(folders.waitForExistence(timeout: 5))
    folders.tap()
    let trips = app.buttons["media-folder-trips"]
    let coast = app.buttons["media-folder-shore"]
    XCTAssertTrue(trips.waitForExistence(timeout: 4))
    assertOppositeSettings(add, in: app)
    XCTAssertEqual(add.value as? String, "Default photo library")
    trips.tap()
    XCTAssertTrue(coast.waitForExistence(timeout: 4))
    coast.tap()
    let pin = app.buttons["photo-pin-shore"]
    XCTAssertTrue(pin.waitForExistence(timeout: 4))
    XCTAssertTrue(add.waitForExistence(timeout: 4))
    XCTAssertTrue(add.isHittable)
    XCTAssertEqual(add.value as? String, "Coast")
    pin.tap()
    XCTAssertTrue(hasValue("Pinned", in: pin))
    returnToPhotoFolders(in: app, coast: coast, trips: trips)
    app.buttons["photo-tab-Years"].tap()
    let year = app.buttons["media-year-1998"]
    XCTAssertTrue(year.waitForExistence(timeout: 5))
    year.tap()
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-item-sea"].exists)
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(coast.waitForExistence(timeout: 5))
    coast.tap()
    XCTAssertTrue(pin.waitForExistence(timeout: 4))
    XCTAssertTrue(hasValue("Pinned", in: pin))
    pin.tap()
    XCTAssertTrue(hasValue("Not pinned", in: pin))
    edgeBack(app, from: app.navigationBars["Coast"], returningTo: folders)
    app.buttons["photo-show-all"].tap()
    XCTAssertTrue(app.buttons["media-item-sea"].waitForExistence(timeout: 5))
    let search = app.browseTabButtons["Search"]
    search.tap()
    let field = app.textFields["global-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    XCTAssertFalse(add.exists)
    try await enterText("print\n", into: field, in: app, expecting: "print")
    let prints = app.buttons["media-folder-paper"]
    XCTAssertTrue(prints.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-folder-trips"].exists)
    assertSearchKeyboardDismissed(app)
    prints.tap()
    let folderPin = app.buttons["photo-pin-paper"]
    XCTAssertTrue(folderPin.waitForExistence(timeout: 4))
    XCTAssertTrue(search.isSelected)
    search.tap()
    XCTAssertTrue(folderPin.waitForNonExistence(timeout: 4))
    XCTAssertTrue(prints.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(field.value as? String, "print")
    assertSearchKeyboardDismissed(app)
    search.tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    XCTAssertEqual(field.value as? String, "print")
  }

  @MainActor func testPhotoSearchShowsContainingFolderAndReturns() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Photos", app: app)
    let field = showSearchField(app)
    try await enterText("r\n", into: field, in: app, expecting: "r", verticalOffset: 0)
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(app.buttons["media-folder-roll-1"].appears(within: 5))
    let scan = app.buttons["media-item-print"]
    let sea = app.buttons["media-item-sea"]
    app.scrollViews["media-results"].swipeUp(velocity: .fast)
    XCTAssertTrue(waitForButton(scan, in: app, timeout: 5))
    let bottom = app.browseTabs.frame.minY
    if sea.frame.maxY > bottom {
      app.scrollViews["media-results"].swipeUp()
    }
    guard waitForButton(sea, in: app, timeout: 5) else {
      return XCTFail("Photo did not clear the tab bar. Photo \(sea.frame), tabs \(app.browseTabs.frame)")
    }
    XCTAssertLessThanOrEqual(sea.frame.maxY, bottom + 1)
    let before = scan.frame
    capture("photo-search-results", app: app)
    scan.press(forDuration: 0.85)
    let show = app.buttons["Show in folder"]
    XCTAssertTrue(show.appears(within: 4))
    capture("photo-search-menu", app: app, screen: true)
    show.tap()
    let coast = app.navigationBars["Coast"]
    XCTAssertTrue(app.buttons["photo-pin-scan-coast"].appears(within: 5))
    XCTAssertTrue(waitForButton(scan, in: app, timeout: 5))
    XCTAssertFalse(sea.exists)
    XCTAssertTrue(app.browseTabButtons["Search"].isSelected)
    capture("photo-search-scans-coast", app: app)
    edgeBack(app, leaving: coast, returningTo: sea)
    XCTAssertEqual(field.value as? String, "r")
    XCTAssertTrue(waitForButton(scan, in: app, timeout: 5))
    XCTAssertEqual(scan.frame.midY, before.midY, accuracy: 2)
    assertSearchKeyboardDismissed(app)
    capture("photo-search-return", app: app)
    let search = app.textFields["global-search-field"]
    let frame = search.frame
    let restingTabY = app.browseTabs.frame.minY
    let window = app.frame
    XCTAssertTrue(window.contains(frame))
    XCTAssertFalse(frame.isEmpty)
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: frame.midX - window.minX, dy: frame.midY - window.minY)
    ).tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    XCTAssertEqual(search.value as? String, "r")
    dismissSearchKeyboard(app)
    capture("photo-search-refocused", app: app)
    XCTAssertEqual(search.value as? String, "r")
    XCTAssertEqual(app.browseTabs.frame.minY, restingTabY, accuracy: 2)
    XCTAssertEqual(scan.frame.midY, before.midY, accuracy: 2)

    tapControl(sea, "Photo \(sea.frame) after keyboard dismissal. Tabs \(app.browseTabs.frame)")
    tapControl(app.buttons["photo-info"])
    XCTAssertTrue(show.appears(within: 4))
    capture("photo-search-information", app: app)
    tapControl(show)
    XCTAssertTrue(app.buttons["photo-pin-shore"].appears(within: 5))
    XCTAssertTrue(app.buttons["media-item-light"].appears(within: 5))
    XCTAssertFalse(scan.exists)
    XCTAssertFalse(app.buttons["photo-close"].exists)
    app.browseTabButtons["Search"].tap()
    XCTAssertTrue(coast.waitForNonExistence(timeout: 5))
    XCTAssertTrue(waitForButton(scan, in: app, timeout: 5))
    XCTAssertEqual(scan.frame.midY, before.midY, accuracy: 2)
    XCTAssertEqual(field.value as? String, "r")
    assertSearchKeyboardDismissed(app)
  }

  @MainActor func testPhotoFolderReturnsToFavoritesAndLibraryOnTheirOwnTabs() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Photos", app: app)
    let home = app.browseTabButtons["Home"]
    let library = app.browseTabButtons["Library"]
    tapControl(app.buttons["photo-favorites"])
    let favorites = app.navigationBars["Favorites"]
    let light = app.buttons["media-item-light"]
    let sea = app.buttons["media-item-sea"]
    let show = app.buttons["Show in folder"]
    let coast = app.navigationBars["Coast"]
    XCTAssertTrue(favorites.waitForExistence(timeout: 5))
    tapControl(light)
    tapControl(app.buttons["photo-info"])
    tapControl(show)
    XCTAssertTrue(app.buttons["photo-pin-shore"].appears(within: 5))
    XCTAssertTrue(home.isSelected)
    XCTAssertTrue(sea.appears(within: 5))
    XCTAssertFalse(app.buttons["photo-close"].exists)
    capture("photo-favorites-coast", app: app)
    edgeBack(app, leaving: coast, returningTo: light)
    XCTAssertTrue(favorites.exists)
    XCTAssertFalse(sea.exists)

    tapControl(library)
    let all = app.buttons["photo-tab-All"]
    XCTAssertTrue(waitForButton(sea, in: app, timeout: 5))
    sea.press(forDuration: 0.85)
    tapControl(show)
    XCTAssertTrue(app.buttons["photo-pin-shore"].appears(within: 5))
    XCTAssertTrue(library.isSelected)
    edgeBack(app, leaving: coast, returningTo: all)
    XCTAssertTrue(app.buttons["media-item-print"].appears(within: 5))
    tapControl(home)
    XCTAssertTrue(favorites.waitForExistence(timeout: 5))
    XCTAssertTrue(light.appears(within: 5))
    XCTAssertFalse(sea.exists)
  }

  @MainActor private func returnToPhotoFolders(
    in app: XCUIApplication, coast: XCUIElement, trips: XCUIElement
  ) {
    edgeBack(app, from: app.navigationBars["Coast"], returningTo: coast)
    XCTAssertTrue(hasValue("Trips", in: app.buttons["photo-add"]))
    edgeBack(app, from: app.navigationBars["Trips"], returningTo: trips)
    XCTAssertTrue(app.buttons["photo-tab-Folders"].isSelected)
  }

  @MainActor private func assertOppositeSettings(
    _ action: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let account = app.buttons["Accounts"]
    XCTAssertTrue(action.isHittable, file: file, line: line)
    XCTAssertTrue(account.isHittable, file: file, line: line)
    let button = action.frame
    let profile = account.frame
    XCTAssertLessThanOrEqual(profile.maxX, button.minX + 2, file: file, line: line)
    XCTAssertEqual(button.midY, profile.midY, accuracy: 2, file: file, line: line)
    XCTAssertLessThanOrEqual(profile.minX - app.frame.minX, 24, file: file, line: line)
    XCTAssertLessThanOrEqual(app.frame.maxX - button.maxX, 24, file: file, line: line)
  }

  @MainActor func testPhotoPagingAndFolderNavigation() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    let mini = app.buttons["Open now playing"].firstMatch
    let song = try XCTUnwrap(mini.value as? String)
    openCollection("Photos", app: app)
    let all = app.buttons["photo-show-all"]
    XCTAssertTrue(all.waitForExistence(timeout: 6))
    all.tap()
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 5))
    let toolbar = app.buttons["Accounts"].frame
    let photo = app.buttons["media-item-sea"]
    XCTAssertTrue(photo.waitForExistence(timeout: 5))
    assertLibraryToolbar(in: app, actions: ["media-favorites", "media-options", "media-layout"],
      trailing: "photo-add", above: app.buttons["photo-tab-All"])
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let screen = app.frame
    for name in ["All", "Folders", "Years"] {
      let tab = app.buttons["photo-tab-" + name]
      let bounds = tab.frame
      XCTAssertTrue(tab.isHittable && screen.contains(bounds))
      XCTAssertEqual(tab.isSelected, name == "All")
      let samples = try stride(from: bounds.minX + 6, to: bounds.maxX - 6, by: 2).map {
        try screenColor(image, screen: screen, xOffset: $0, y: bounds.midY)[1]
      }
      XCTAssertGreaterThan(samples.max() ?? 0, 75, "Missing visible text for " + name)
      XCTAssertGreaterThan((samples.max() ?? 0) - (samples.min() ?? 0), 40, "Unreadable " + name)
    }
    XCTAssertTrue(mini.isHittable)
    let morning = app.buttons["media-item-sunrise"]
    XCTAssertTrue(morning.isHittable)
    let target = morning.frame
    let play = app.buttons["mini-toggle"].frame
    let coveredPlayPosition = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: play.midX - screen.minX, dy: play.midY - screen.minY))
    capture("photo-grid", app: app)
    photo.tap()
    XCTAssertTrue(app.staticTexts["Breakwater"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Share photo"].waitForExistence(timeout: 4))
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: false, timeout: 3))
    XCTAssertEqual(app.buttons["photo-thumb-sea"].frame.midX, screen.midX, accuracy: 2)
    for control in [app.buttons["media-picker"], app.buttons["mini-toggle"], photo] {
      XCTAssertFalse(control.exists && control.isHittable)
    }
    let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    func swipeToClose() {
      middle.press(
        forDuration: 0.06, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.94)),
        withVelocity: .fast, thenHoldForDuration: 0)
    }
    middle.press(
      forDuration: 0.06, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 38)),
      withVelocity: .slow, thenHoldForDuration: 0.25)
    XCTAssertTrue(app.buttons["Share photo"].isHittable)
    middle.press(
      forDuration: 0.06, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -180)),
      withVelocity: .fast, thenHoldForDuration: 0)
    let camera = app.staticTexts["Meridian X2"]
    XCTAssertTrue(camera.waitForExistence(timeout: 4))
    capture("photo-details", app: app)
    let dimensions = app.descendants(matching: .any)["Dimensions"].firstMatch
    XCTAssertEqual(dimensions.value as? String, "800 × 120 pixels")
    swipeToClose()
    XCTAssertTrue(camera.waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.buttons["photo-info"].isHittable)
    middle.doubleTap()
    middle.press(
      forDuration: 0.06, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 190)),
      withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(app.buttons["Share photo"].isHittable)
    middle.doubleTap()
    middle.tap()
    XCTAssertTrue(app.buttons["Share photo"].waitForNonExistence(timeout: 5))
    app.swipeLeft()
    coveredPlayPosition.tap()
    XCTAssertTrue(app.staticTexts["Print study"].waitForExistence(timeout: 5))
    let selected = app.buttons["photo-thumb-print"]
    XCTAssertTrue(selected.wait(for: \.isSelected, toEqual: true, timeout: 4))
    selected.press(
      forDuration: 0.15, thenDragTo: app.buttons["photo-thumb-sea"],
      withVelocity: XCUIGestureVelocity(rawValue: 100), thenHoldForDuration: 0.16)
    XCTAssertTrue(app.staticTexts["Last light"].waitForExistence(timeout: 4))
    let current = app.buttons["photo-thumb-light"]
    XCTAssertTrue(current.waitForExistence(timeout: 5))
    XCTAssertTrue(current.isSelected)
    XCTAssertEqual(current.frame.midX, screen.midX, accuracy: 2)
    let focused = app.scrollViews["photo-image-light"]
    XCTAssertEqual(focused.frame.midX, screen.midX, accuracy: 2)
    capture("photo-focus", app: app)
    app.buttons["photo-info"].tap()
    XCTAssertTrue(app.staticTexts["Northstar 5"].waitForExistence(timeout: 4))
    app.buttons["Hide information"].tap()
    let next = app.buttons["photo-thumb-sunrise"]
    XCTAssertGreaterThanOrEqual(next.frame.height, 44)
    next.tap()
    XCTAssertTrue(app.staticTexts["Morning"].waitForExistence(timeout: 5))
    XCTAssertTrue(next.isSelected)
    XCTAssertEqual(next.frame.midX, screen.midX, accuracy: 2)
    XCTAssertEqual(app.scrollViews["photo-image-sunrise"].frame.midX, screen.midX, accuracy: 2)
    XCTAssertTrue(app.buttons["Share photo"].waitForExistence(timeout: 5))
    middle.tap()
    XCTAssertTrue(app.buttons["Share photo"].waitForNonExistence(timeout: 5))
    swipeToClose()
    XCTAssertTrue(photo.waitForExistence(timeout: 4))
    XCTAssertTrue(mini.waitForExistence(timeout: 4))
    XCTAssertTrue(morning.isHittable)
    XCTAssertEqual(morning.frame.midX, target.midX, accuracy: 2)
    XCTAssertEqual(morning.frame.midY, target.midY, accuracy: 2)
    XCTAssertEqual(mini.value as? String, song)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertFalse(app.buttons["media-library"].exists)
    chooseMediaLayout("List", in: app)
    let row = photo.frame
    photo.tap()
    XCTAssertTrue(app.staticTexts["Breakwater"].waitForExistence(timeout: 4))
    swipeToClose()
    XCTAssertTrue(photo.waitForExistence(timeout: 4))
    XCTAssertTrue(photo.isHittable)
    XCTAssertEqual(photo.frame.midY, row.midY, accuracy: 2)
    XCTAssertEqual(app.buttons["media-layout"].value as? String, "List")
    app.buttons["photo-tab-Folders"].tap()
    let trips = app.buttons["media-folder-trips"]
    XCTAssertTrue(trips.waitForExistence(timeout: 5))
    trips.tap()
    let coast = app.buttons["media-folder-shore"]
    XCTAssertTrue(coast.waitForExistence(timeout: 4))
    coast.tap()
    XCTAssertTrue(coast.waitForNonExistence(timeout: 4))
    XCTAssertTrue(photo.waitForExistence(timeout: 4))
    let folderBack = app.navigationBars["Coast"].buttons["BackButton"]
    let add = app.buttons["photo-add"]
    capture("photo-folder-before-viewer", app: app)
    XCTAssertTrue(waitForButton(folderBack, in: app, timeout: 4))
    let beforeY = folderBack.frame.midY
    XCTAssertTrue((toolbar.minY...toolbar.maxY).contains(beforeY))
    XCTAssertTrue(add.isHittable)
    XCTAssertTrue(mini.waitForExistence(timeout: 4))
    photo.tap()
    XCTAssertTrue(app.buttons["Share photo"].waitForExistence(timeout: 5))
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: false, timeout: 3))
    let back = app.buttons["photo-close"]
    XCTAssertTrue(back.isHittable)
    XCTAssertLessThan(back.frame.midX, screen.midX)
    back.tap()
    XCTAssertTrue(app.navigationBars["Coast"].waitForExistence(timeout: 4))
    XCTAssertTrue(back.waitForNonExistence(timeout: 4))
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(photo.isHittable)
    capture("photo-folder-after-viewer", app: app)
    XCTAssertEqual(folderBack.frame.midY, beforeY, accuracy: 1)
    XCTAssertTrue(folderBack.isHittable && add.isHittable)
    returnToPhotoFolders(in: app, coast: coast, trips: trips)
    let scans = app.buttons["media-folder-scans"]
    XCTAssertTrue(scans.waitForExistence(timeout: 3))
    scans.tap()
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 4))
    XCTAssertFalse(photo.exists)
    app.browseTabButtons["Home"].tap()
  }

  @MainActor func testReadingActionWhileBooksLoadAtAccessibilitySize() throws {
    continueAfterFailure = false
    let app = makeApp()
    defer { app.terminate() }
    app.launchArguments = heldHomeArguments + ["--large-text", "--appearance-dark"]
    app.launch()
    openCollection("Books", app: app)
    let loading = app.descendants(matching: .any).matching(identifier: "book-feature-loading").firstMatch
    XCTAssertTrue(loading.waitForExistence(timeout: 8))
    let audio = app.descendants(matching: .any).matching(identifier: "book-audio-loading").firstMatch
    let baselineRow = try visibleFrame(audio, timeout: 5)
    XCTAssertFalse(app.buttons["book-continue"].exists)
    XCTAssertFalse(app.buttons["book-read"].exists)
    capture("book-large-loading", app: app)
    releaseListing(in: app)
    let read = app.buttons["book-continue"]
    let play = app.buttons["book-continue-audio"]
    let readFrame = try visibleFrame(read, timeout: 8)
    let playFrame = try visibleFrame(play, timeout: 8)
    XCTAssertFalse(loading.exists)
    capture("book-large-populated", app: app)
    XCTContext.runActivity(named: "Books geometry cold=\(baselineRow), read=\(readFrame), play=\(playFrame)") { _ in }
    XCTAssertGreaterThanOrEqual(readFrame.height, 44)
    XCTAssertEqual(baselineRow.midY, playFrame.midY, accuracy: 1)
  }

  @MainActor func testBooksHomeReservesTheReaderAndAudioRow() throws {
    continueAfterFailure = false
    let app = makeApp()
    defer { app.terminate() }
    app.launchArguments = heldHomeArguments + ["--single-library"]
    app.launch()
    openCollection("Books", app: app)
    let loading = app.descendants(matching: .any).matching(identifier: "book-feature-loading").firstMatch
    let feature = try visibleFrame(loading, timeout: 6)
    let audio = try visibleFrame(
      app.descendants(matching: .any).matching(identifier: "book-audio-loading").firstMatch, timeout: 6)
    let shelf = try visibleFrame(
      app.descendants(matching: .any).matching(identifier: "book-home-loading").firstMatch, timeout: 6)
    XCTAssertFalse(app.buttons["book-continue"].exists)
    capture("book-home-loading", app: app)
    releaseListing(in: app)
    let read = app.buttons["book-continue"]
    let play = app.buttons["book-continue-audio"]
    let cover = try visibleFrame(app.buttons["media-item-coast"].firstMatch, timeout: 8)
    XCTAssertEqual(cover.midY, feature.midY, accuracy: 1)
    XCTAssertEqual(try visibleFrame(play, timeout: 6).midY, audio.midY, accuracy: 1)
    let recordings = app.buttons["media-all-recordings"]
    XCTAssertEqual(try visibleFrame(recordings, timeout: 6).minY, shelf.minY, accuracy: 1)
    XCTAssertGreaterThanOrEqual(read.frame.height, 44)
    XCTAssertGreaterThanOrEqual(play.frame.height, 44)
    capture("book-home-populated", app: app)
    openCollection("Music", app: app)
    openCollection("Books", app: app)
    XCTAssertEqual(try visibleFrame(play, timeout: 5).midY, audio.midY, accuracy: 1)
    XCTAssertEqual(try visibleFrame(recordings, timeout: 5).minY, shelf.minY, accuracy: 1)
    XCTAssertFalse(loading.exists)
  }

  @MainActor func testBooksMediaPickerTabsAndSeparateIndexes() throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    let picker = app.buttons["media-picker"]
    XCTAssertTrue(picker.waitForExistence(timeout: 8))
    let homeY = picker.frame.midY
    let overview = app.browseTabButtons["Home"]
    XCTAssertEqual(overview.label, "Music overview")
    capture("switch-music", app: app)
    openCollection("Books", app: app)
    XCTAssertTrue(overview.wait(for: \.label, toEqual: "Books overview", timeout: 4))
    capture("switch-books", app: app)
    openCollection("Music", app: app)
    XCTAssertEqual(picker.frame.midY, homeY, accuracy: 1)
    capture("switch-back", app: app)
    openCollection("Books", app: app)
    app.browseTabButtons["Library"].tap()
    let tab = app.buttons["book-tab-All"]
    XCTAssertTrue(tab.waitForExistence(timeout: 6))
    assertLibraryToolbar(in: app, actions: ["media-favorites", "media-options", "media-layout"],
      trailing: "book-downloads", above: tab)
    let strip = app.descendants(matching: .any).matching(identifier: "book-category-tabs").firstMatch
    XCTAssertGreaterThanOrEqual(strip.frame.width, app.frame.width - 48)
    let frame = tab.frame
    capture("books-library", app: app)
    dragBrowsePage(app, points: -170)
    XCTAssertEqual(tab.frame.midY, frame.midY, accuracy: 1)
    XCTAssertEqual(picker.frame.midY, homeY, accuracy: 1)
    capture("books-library-scrolled", app: app)
    let scrolled = try XCTUnwrap(app.screenshot().image.cgImage)
    let tools = app.buttons["Accounts"]
    let y = tools.frame.midY
    let colors = try [0.215, 0.245, 0.755, 0.785].map {
      try screenColor(scrolled, screen: app.frame, xOffset: app.frame.width * $0, y: y)
    }
    let variation = (0..<3).map { channel in
      let values = colors.map { $0[channel] }
      return (values.max() ?? 0) - (values.min() ?? 0)
    }
    XCTAssertGreaterThan(variation.max() ?? 0, 36, "Scrolled covers should stay visible between the top controls")
    let start = tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 170)),
      withVelocity: .slow, thenHoldForDuration: 0.55)
    capture("books-after-pull", app: app)
    XCTAssertEqual(frame.midY, tab.frame.midY, accuracy: 1)
    openCollection("Music", app: app)
    capture("switch-back-library", app: app)
    let albums = app.buttons["music-category-Albums"]
    XCTAssertTrue(albums.waitForExistence(timeout: 5))
    XCTAssertEqual(albums.frame.midY, frame.midY, accuracy: 1)
    XCTAssertEqual(albums.frame.height, frame.height, accuracy: 1)
    XCTAssertEqual(picker.frame.midY, homeY, accuracy: 1)
    openCollection("Books", app: app)
    let years = app.buttons["book-tab-Years"]
    let genres = app.buttons["book-tab-Genres"]
    revealBookTab(years, in: app)
    let year = app.buttons["media-year-2024"]
    let travel = app.buttons["media-genre-Travel"]
    XCTAssertTrue(year.waitForExistence(timeout: 5))
    XCTAssertFalse(travel.exists)
    XCTAssertFalse(app.buttons["Authors"].exists)
    capture("books-years", app: app)
    revealBookTab(genres, in: app)
    XCTAssertTrue(travel.waitForExistence(timeout: 5))
    XCTAssertFalse(year.exists)
    XCTAssertFalse(app.buttons["Authors"].exists)
    capture("books-genres", app: app)
    travel.tap()
    XCTAssertTrue(app.buttons["media-item-coast"].waitForExistence(timeout: 6))
    XCTAssertTrue(tab.isSelected)
    XCTAssertFalse(app.buttons["media-item-fieldwork"].exists)
    capture("books-filtered", app: app)
  }

  @MainActor func testPDFReaderFollowsPageNavigation() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--paused-album")
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(waitForButton(toggle, in: app, timeout: 10))
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    XCTAssertTrue(app.staticTexts["mini-title"].wait(for: \.label, toEqual: "First light", timeout: 5))
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"]
    XCTAssertTrue(book.waitForExistence(timeout: 4))
    let resume = app.buttons["book-continue"]
    XCTAssertTrue(resume.wait(for: \.label, toEqual: "Read", timeout: 5))
    XCTAssertTrue(app.buttons["book-continue-audio"].waitForExistence(timeout: 6))
    capture("book-shelf", app: app)
    book.tap()
    let read = app.buttons["book-read"]
    XCTAssertTrue(read.waitForExistence(timeout: 6))
    let author = app.buttons["A. Rowan"].firstMatch
    XCTAssertTrue(author.isHittable)
    XCTAssertGreaterThanOrEqual(author.frame.height, 44)
    XCTAssertGreaterThanOrEqual(author.frame.width, 44)
    XCTAssertGreaterThanOrEqual(read.frame.height, 44)
    capture("book-detail", app: app)
    read.tap()
    let position = app.staticTexts["book-position"]
    XCTAssertTrue(position.waitForExistence(timeout: 6))
    XCTAssertEqual(position.label, "1 of 3")
    let page = app.sliders["Page"]
    XCTAssertTrue(page.waitForExistence(timeout: 5), "Page scrubber missing from the PDF")
    XCTAssertTrue(page.isHittable)
    let last = page.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
    let middle = page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    last.press(forDuration: 0.7, thenDragTo: middle)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 4))
    app.buttons["book-info"].tap()
    let finish = app.buttons["book-mark-finished"]
    XCTAssertTrue(finish.waitForExistence(timeout: 5))
    XCTAssertFalse(finish.isSelected, "Previewing the last page must not finish a book")
    app.buttons["close-book-information"].tap()
    XCTAssertTrue(page.wait(for: \.isHittable, toEqual: true, timeout: 5))
    page.adjust(toNormalizedSliderPosition: 1)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 4))
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    capture("book-reader", app: app)
    app.buttons["book-info"].tap()
    let close = app.buttons["close-book-information"]
    XCTAssertTrue(close.waitForExistence(timeout: 4))
    XCTAssertTrue(app.staticTexts["Pages"].exists)
    capture("book-information", app: app)
    close.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "3 of 3", timeout: 4))
    let finished = app.buttons["book-mark-finished"]
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: true, timeout: 5))
    finished.tap()
    XCTAssertTrue(finished.wait(for: \.isSelected, toEqual: false, timeout: 5))
    app.buttons["book-pages"].tap()
    let second = app.buttons["book-page-2"]
    XCTAssertTrue(second.waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["book-page-3"].isSelected)
    capture("book-overview", app: app)
    tapControl(app.buttons["book-pages-Search"])
    let field = app.searchFields.firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    field.tap()
    field.typeText("water")
    XCTAssertTrue(app.buttons["book-page-1"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(second.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["book-page-3"].exists)
    capture("book-match", app: app)
    second.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(read.waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["Page 2 of 3 - 67%"].waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(book.waitForExistence(timeout: 6), "Back did not return to Books")
    XCTAssertTrue(app.buttons["mini-toggle"].waitForExistence(timeout: 4))
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    let shelf = app.buttons["media-all-local"]
    XCTAssertTrue(shelf.waitForExistence(timeout: 6))
    XCTAssertEqual(shelf.label, "See all continue reading")
    XCTAssertEqual(book.value as? String, "A. Rowan, Page 2 of 3 - 67%")
    capture("book-continue", app: app)
    XCTAssertTrue(resume.wait(for: \.label, toEqual: "Resume", timeout: 5))
    resume.tap()
    XCTAssertTrue(position.wait(for: \.label, toEqual: "2 of 3", timeout: 6))
    page.adjust(toNormalizedSliderPosition: 0)
    XCTAssertTrue(position.wait(for: \.label, toEqual: "1 of 3", timeout: 4))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    XCTAssertTrue(shelf.waitForNonExistence(timeout: 6))
    XCTAssertEqual(book.value as? String, "A. Rowan")
  }

  @MainActor func testReadingListsAndFavorites() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Books", app: app)
    let coast = app.buttons["media-item-coast"].firstMatch
    XCTAssertTrue(coast.waitForExistence(timeout: 6))
    revealInBrowse(coast, app: app)
    coast.tap()
    let wanted = app.buttons["book-list-wanted"]
    XCTAssertTrue(wanted.waitForExistence(timeout: 5))
    wanted.tap()
    XCTAssertTrue(wanted.wait(for: \.isSelected, toEqual: true, timeout: 5))
    let favorite = app.buttons["media-favorite"]
    favorite.tap()
    XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'media-favorite' AND value == 'Favorite'")).firstMatch.waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    let all = app.buttons["media-all-wanted"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    revealInBrowse(all, app: app)
    all.tap()
    XCTAssertTrue(app.browseTabButtons["Library"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(app.buttons["book-tab-Want to read"].isSelected)
    XCTAssertTrue(coast.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["media-item-sound"].exists)
    capture("books-wanted", app: app)
    app.buttons["media-favorites"].tap()
    let first = app.buttons["book-tab-All"]
    revealBookTab(first, in: app)
    XCTAssertTrue(coast.waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["media-item-sound"].exists)
    capture("books-library", app: app)
  }

  @MainActor func testBookProgressAtLargeTypeAfterImmediateBack() {
    continueAfterFailure = false
    let app = launchFixture("--large-text", "--appearance-dark", transportArgument)
    openCollection("Books", app: app)
    let book = app.buttons["media-item-coast"]
    XCTAssertTrue(book.waitForExistence(timeout: 6))
    revealInBrowse(book, app: app)
    book.tap()
    let read = app.buttons["book-read"]
    XCTAssertTrue(read.waitForExistence(timeout: 6))
    revealInBrowse(read, app: app)
    read.tap()
    let slider = app.sliders["Page"]
    XCTAssertTrue(slider.waitForExistence(timeout: 6))
    slider.adjust(toNormalizedSliderPosition: 1)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(read.waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.buttons["media-all-finished"].waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["media-all-local"].exists)
    capture("book-finished-large", app: app)
  }

  @MainActor func testAudiobookPauseSkipAndResume() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    openCollection("Books", app: app)
    let recording = app.buttons["media-item-sound"]
    XCTAssertTrue(recording.waitForExistence(timeout: 4))
    recording.tap()
    let listen = app.buttons["media-play"]
    XCTAssertTrue(listen.waitForExistence(timeout: 4))
    XCTAssertEqual(listen.label, "Resume at 0:06")
    XCTAssertGreaterThanOrEqual(listen.frame.height, 44)
    XCTAssertGreaterThanOrEqual(app.buttons["Narrated by K. Avery"].firstMatch.frame.height, 44)
    capture("audiobook-resume", app: app)
    listen.tap()
    XCTAssertTrue(
      app.descendants(matching: .any)["media-player"].firstMatch.waitForExistence(timeout: 8))
    let pause = app.buttons["book-toggle"]
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Pause", timeout: 10), "Audio did not start")
    pause.tap()
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Play", timeout: 6), "Audio did not pause")
    let elapsed = app.staticTexts["book-elapsed"]
    XCTAssertGreaterThanOrEqual(elapsed.label, "0:06")
    app.buttons["media-close"].tap()
    let restart = app.buttons["media-restart"]
    XCTAssertTrue(restart.waitForExistence(timeout: 4))
    XCTAssertTrue(listen.label.hasPrefix("Resume at "))
    restart.tap()
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Pause", timeout: 10))
    pause.tap()
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Play", timeout: 6))
    XCTAssertLessThan(elapsed.label, "0:06")
    app.buttons["book-forward"].tap()
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:18", timeout: 3))
    XCTAssertEqual(pause.label, "Play")
    app.buttons["book-back"].tap()
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:03", timeout: 3))
    app.buttons["book-back"].tap()
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:00", timeout: 3))
    pause.tap()
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Pause", timeout: 6), "Audio did not resume")
    capture("audiobook-playing", app: app)
    app.buttons["media-close"].tap()
    XCTAssertTrue(listen.waitForExistence(timeout: 3))
  }

  @MainActor private func chooseMediaLayout(
    _ choice: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let picker = app.buttons["media-picker"]
    let control = app.buttons["media-layout"]
    XCTAssertTrue(
      waitForButton(picker, in: app, timeout: 5),
      "Library root unavailable before choosing \(choice)", file: file, line: line)
    tapVisible(control, in: app, file: file, line: line)
    let option = app.buttons[choice].firstMatch
    XCTAssertTrue(
      option.waitForExistence(timeout: 6),
      "Missing \(choice) from \(control.value as? String ?? "unknown") in \(control.frame), window \(app.frame)",
      file: file, line: line)
    option.tap()
    XCTAssertEqual(control.value as? String, choice, file: file, line: line)
  }

  @MainActor func testMediaRootsKeepActiveTabSearchAndLayoutAcrossSwitches() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Movies", app: app)
    let title = app.buttons["media-item-tide"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons.matching(identifier: "media-item-tide").count, 1)
    app.browseTabButtons["Library"].tap()
    chooseMediaLayout("Poster wall", in: app)
    XCTAssertTrue(title.waitForExistence(timeout: 4))
    capture("poster-wall", app: app)
    openCollection("Photos", app: app)
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    chooseMediaLayout("Contact sheet", in: app)
    XCTAssertTrue(app.buttons["media-item-light"].waitForExistence(timeout: 4))
    capture("contact-sheet", app: app)
    let sheet = app.scrollViews["media-results"]
    let mode = app.buttons["media-layout"]
    let cover = app.buttons["media-item-light"]
    let width = cover.frame.width
    sheet.pinch(withScale: 1.7, velocity: 2)
    XCTAssertTrue(hasValue("Grid", in: mode))
    XCTAssertGreaterThan(cover.frame.width, width)
    capture("photo-covers", app: app)
    cover.pinch(withScale: 0.55, velocity: -2)
    XCTAssertTrue(hasValue("Contact sheet", in: mode))
    XCTAssertEqual(cover.frame.width, width, accuracy: 1)
    openCollection("Movies", app: app)
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    XCTAssertEqual(app.buttons["media-layout"].value as? String, "Poster wall")
    app.browseTabButtons["Search"].tap()
    let field = app.textFields["global-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    try await enterText("Tide\n", into: field, in: app, expecting: "Tide")
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-item-alps"].exists)
    capture("film-search", app: app)
    openCollection("Books", app: app)
    XCTAssertTrue(app.browseTabButtons["Search"].isSelected)
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    XCTAssertNotEqual(field.value as? String, "Tide")
    XCTAssertFalse(title.exists)
    try await enterText("shores\n", into: field, in: app, expecting: "shores")
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(app.buttons["media-item-coast"].waitForExistence(timeout: 4))
    openCollection("Movies", app: app)
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "Tide")
    title.tap()
    XCTAssertTrue(app.buttons["media-play"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
    XCTAssertTrue(app.buttons["media-picker"].isHittable)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "Tide")
    XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
    field.tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true, timeout: 6))
    openCollection("Music", app: app)
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(app.browseTabButtons["Search"].isSelected)
    XCTAssertFalse(title.exists)
  }

  @MainActor func testMediaFiltersAndSortResetWithoutChangingLayout() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Movies", app: app)
    app.browseTabButtons["Library"].tap()
    chooseMediaLayout("List", in: app)
    let favorite = app.buttons["media-favorites"]
    let options = app.buttons["media-options"]
    let layout = app.buttons["media-layout"]
    let reset = app.buttons["library-reset"]
    let excluded = app.buttons["media-item-tide"]
    XCTAssertTrue(excluded.waitForExistence(timeout: 5))
    let favoriteFrame = favorite.frame
    let optionsFrame = options.frame
    XCTAssertEqual(favoriteFrame.midY, optionsFrame.midY, accuracy: 2)
    XCTAssertEqual(optionsFrame.midY, layout.frame.midY, accuracy: 2)
    XCTAssertGreaterThanOrEqual(favoriteFrame.width, 44)
    XCTAssertFalse(reset.exists)
    favorite.tap()
    XCTAssertTrue(favorite.isSelected)
    XCTAssertTrue(excluded.waitForNonExistence(timeout: 5))
    XCTAssertFalse(reset.exists)
    options.tap()
    let genre = app.buttons["media-filter-genre"]
    XCTAssertTrue(genre.waitForExistence(timeout: 5))
    assertFilterDrawer(app, closeID: "close-media-sheet", first: "media-filter-year")
    let playback = app.buttons["media-filter-playback"]
    XCTAssertTrue(waitForButton(playback, in: app, timeout: 4))
    XCTAssertEqual(playback.value as? String, "Any")
    XCTAssertEqual(playback.frame.height, genre.frame.height, accuracy: 1)
    capture("movie-filter-options", app: app)
    genre.tap()
    let drama = app.buttons["media-filter-genre-Drama"]
    XCTAssertTrue(drama.waitForExistence(timeout: 6))
    drama.tap()
    let order = app.buttons["media-sort-released"]
    XCTAssertTrue(order.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(genre.value as? String, "Drama")
    order.tap()
    XCTAssertTrue(app.buttons["media-sort-summary"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["media-genre-filter"].exists)
    XCTAssertTrue(app.buttons["media-item-alps"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-item-island"].exists)
    capture("movie-filtered-list", app: app)
    reset.tap()
    XCTAssertTrue(excluded.waitForExistence(timeout: 5))
    XCTAssertFalse(favorite.isSelected)
    XCTAssertFalse(app.buttons["media-sort-summary"].exists)
    XCTAssertFalse(app.buttons["media-genre-filter"].exists)
    XCTAssertFalse(reset.exists)
    XCTAssertEqual(layout.value as? String, "List")

    options.tap()
    XCTAssertTrue(waitForButton(playback, in: app, timeout: 4))
    playback.tap()
    let unplayed = app.buttons["media-filter-playback-Unplayed"]
    XCTAssertTrue(waitForButton(unplayed, in: app, timeout: 4))
    XCTAssertTrue(app.buttons["media-filter-playback-Any"].isSelected)
    unplayed.tap()
    XCTAssertTrue(waitForButton(playback, in: app, timeout: 4))
    XCTAssertTrue(hasValue("Unplayed", in: playback))
    let clear = app.navigationBars.buttons["library-reset"]
    XCTAssertTrue(waitForButton(clear, in: app, timeout: 4))
    clear.tap()
    XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(options.value as? String, "Title A–Z")
    XCTAssertFalse(app.buttons["media-playback-filter"].exists)
    XCTAssertEqual(layout.value as? String, "List")
  }

  @MainActor func testMediaOverviewNarrowsLibraryAndChangesFavorite() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    openCollection("Movies", app: app)
    app.browseTabButtons["Library"].tap()
    chooseMediaLayout("Years and genres", in: app)
    let year = app.buttons["media-year-1996"]
    XCTAssertTrue(year.waitForExistence(timeout: 5))
    capture("movie-overview", app: app)
    year.tap()
    let result = app.buttons["media-item-alps"]
    XCTAssertTrue(result.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-item-tide"].exists)
    result.tap()
    let favorite = app.buttons["media-favorite"]
    XCTAssertTrue(favorite.waitForExistence(timeout: 5))
    XCTAssertTrue(favorite.wait(for: \.label, toEqual: "Remove from favorites", timeout: 3))
    let watched = app.buttons["media-watched"]
    XCTAssertTrue(watched.wait(for: \.label, toEqual: "Mark unwatched", timeout: 3))
    watched.tap()
    XCTAssertTrue(watched.wait(for: \.label, toEqual: "Mark watched", timeout: 4))
    favorite.tap()
    XCTAssertTrue(favorite.wait(for: \.label, toEqual: "Add to favorites", timeout: 4))
    edgeBack(app, leaving: favorite, returningTo: result)
    edgeBack(app, leaving: result, from: app.navigationBars["1996"], returningTo: year)
    chooseMediaLayout("List", in: app)
    capture("movie-list", app: app)
    result.tap()
    XCTAssertTrue(app.buttons["media-play"].waitForExistence(timeout: 4))
    app.browseTabButtons["Home"].tap()
    let all = app.buttons["media-all-newest"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    all.tap()
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    XCTAssertTrue(app.buttons["media-item-tide"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-play"].exists)
    app.browseTabButtons["Search"].tap()
    let genre = app.buttons["media-genre-Drama"]
    XCTAssertTrue(genre.waitForExistence(timeout: 4))
    genre.tap()
    XCTAssertTrue(result.waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["media-item-sand"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.buttons["media-item-tide"].exists)
  }
}
