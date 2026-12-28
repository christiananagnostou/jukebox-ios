import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func openCollection(
    _ title: String, app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let picker = app.buttons["media-picker"]
    XCTAssertTrue(
      waitForButton(picker, in: app, timeout: 20),
      "Media picker unavailable before choosing \(title), app state \(app.state.rawValue)",
      file: file, line: line)
    picker.tap()
    let choice = app.buttons[title]
    XCTAssertTrue(choice.waitForExistence(timeout: 3))
    if title == "Books", app.tabBars.buttons["Search"].isSelected {
      capture("media-menu", app: app)
    }
    choice.tap()
    let active = app.buttons.matching(
      NSPredicate(
        format: "identifier == 'media-picker' AND value == %@", title)
    ).firstMatch
    XCTAssertTrue(active.waitForExistence(timeout: 6))
    XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
  }

  @MainActor func revealBookTab(
    _ tab: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    selectLibraryTab(tab, in: app, strip: "book-category-tabs", file: file, line: line)
  }

  @MainActor func testDismissAndRestoreMiniPlayerAcrossMedia() throws {
    let app = launchPlaybackFixture()
    loadPausedFixtureAlbum(app)
    openCollection("Movies", app: app)
    let mini = app.buttons["Open now playing"].firstMatch
    XCTAssertTrue(mini.waitForExistence(timeout: 6))
    let song = try XCTUnwrap(mini.value as? String)
    let home = app.tabBars.buttons["Home"]
    let library = app.tabBars.buttons["Library"]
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
        swipe(72, speed: .fast, hold: 0)
      } else {
        swipe(59, speed: .slow, hold: 0.1)
      }
      XCTAssertTrue(mini.waitForNonExistence(timeout: 4))
      XCTAssertTrue(toggle.waitForNonExistence(timeout: 4))
      checkTabs()
      if !playing { capture("media-after-player-gesture", app: app) }
      let picker = app.buttons["media-picker"]
      XCTAssertTrue(picker.isHittable)
      picker.tap()
      XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 3))
      let restore = app.buttons["Show player"]
      XCTAssertTrue(restore.waitForExistence(timeout: 5))
      if !playing { capture("media-menu-hidden-player", app: app) }
      restore.tap()
      XCTAssertTrue(mini.waitForExistence(timeout: 4))
      XCTAssertEqual(toggle.label, "Play")
      XCTAssertEqual(mini.value as? String, song)
      XCTAssertEqual(mini.frame.midY, initialY, accuracy: 1)
      checkTabs()
    }
    mini.tap()
    XCTAssertTrue(app.navigationBars["Now playing"].waitForExistence(timeout: 4))
  }

  @MainActor func testMiniPlayerParksOnEitherSideAndKeepsItsSong() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    openCollection("Photos", app: app)
    let all = app.buttons["photo-show-all"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    all.tap()
    XCTAssertTrue(app.buttons["media-item-sea"].waitForExistence(timeout: 5))
    let mini = app.otherElements["mini-player"]
    let open = app.buttons["Open now playing"]
    let expand = app.buttons["Expand player"]
    let toggle = app.buttons["mini-toggle"]
    let song = try XCTUnwrap(open.value as? String)
    let wide = mini.frame
    let home = app.tabBars.buttons["Home"]
    let tabX = home.frame.midX
    func slide(_ distance: CGFloat) {
      let start = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      start.press(
        forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)),
        withVelocity: .fast, thenHoldForDuration: 0)
    }
    capture("mini-expanded", app: app)
    for left in [true, false] {
      slide(left ? -115 : 115)
      XCTAssertTrue(expand.waitForExistence(timeout: 4))
      XCTAssertEqual(expand.value as? String, song)
      let compact = mini.frame
      XCTAssertEqual(compact.width, 106, accuracy: 1, "Cover \(expand.frame), Play \(toggle.frame)")
      XCTAssertEqual(compact.height, wide.height, accuracy: 1)
      XCTAssertEqual(left ? compact.minX : compact.maxX, left ? wide.minX : wide.maxX, accuracy: 1)
      XCTAssertEqual(home.frame.midX, tabX, accuracy: 1)
      for button in [expand, toggle] {
        XCTAssertTrue(button.isHittable)
        let frame = button.frame
        XCTAssertTrue(compact.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertGreaterThanOrEqual(frame.width, 44)
      }
      capture(left ? "mini-left" : "mini-right", app: app)
      if left {
        home.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertEqual(mini.frame.minX, wide.minX, accuracy: 1)
        XCTAssertEqual(expand.value as? String, song)
        slide(110)
      } else {
        expand.tap()
      }
      XCTAssertTrue(open.waitForExistence(timeout: 4))
      XCTAssertEqual(open.value as? String, song)
      XCTAssertEqual(toggle.label, "Play")
      XCTAssertEqual(mini.frame.width, wide.width, accuracy: 1)
    }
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
    XCTAssertFalse(app.buttons["media-picker"].exists)
    XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 8))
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

  @MainActor func testPhotoDashboardPinsFoldersAndOffersAnExplicitImport() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Photos", app: app)
    let add = app.buttons["photo-add"]
    XCTAssertTrue(add.waitForExistence(timeout: 6))
    assertBeforeAccounts(add, in: app)
    XCTAssertEqual(add.value as? String, "Default photo library")

    let folders = app.buttons["photo-show-folders"]
    XCTAssertTrue(folders.waitForExistence(timeout: 5))
    folders.tap()
    let trips = app.buttons["media-folder-trips"]
    let coast = app.buttons["media-folder-shore"]
    XCTAssertTrue(trips.waitForExistence(timeout: 4))
    assertBeforeAccounts(add, in: app)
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
    app.tabBars.buttons["Home"].tap()
    XCTAssertTrue(coast.waitForExistence(timeout: 5))
    coast.tap()
    XCTAssertTrue(pin.waitForExistence(timeout: 4))
    XCTAssertTrue(hasValue("Pinned", in: pin))
    pin.tap()
    XCTAssertTrue(hasValue("Not pinned", in: pin))
    edgeBack(app, returningTo: folders)
    app.buttons["photo-show-all"].tap()
    XCTAssertTrue(app.buttons["media-item-sea"].waitForExistence(timeout: 5))
    app.tabBars.buttons["Search"].tap()
    let field = app.textFields["global-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    XCTAssertFalse(add.exists)
    try await enterText("print\n", into: field, in: app, expecting: "print")
    XCTAssertTrue(app.buttons["media-folder-paper"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-folder-trips"].exists)
  }

  @MainActor private func returnToPhotoFolders(
    in app: XCUIApplication, coast: XCUIElement, trips: XCUIElement
  ) {
    edgeBack(app, returningTo: coast)
    let parent = app.navigationBars["Trips"]
    XCTAssertTrue(app.navigationBars["Coast"].waitForNonExistence(timeout: 4))
    XCTAssertTrue(parent.waitForExistence(timeout: 4))
    XCTAssertTrue(hasValue("Trips", in: app.buttons["photo-add"]))
    edgeBack(app, returningTo: trips)
    XCTAssertTrue(parent.waitForNonExistence(timeout: 4))
  }

  @MainActor private func assertBeforeAccounts(
    _ action: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let account = app.buttons["Accounts"]
    XCTAssertTrue(action.isHittable, file: file, line: line)
    XCTAssertTrue(account.isHittable, file: file, line: line)
    let button = action.frame
    let profile = account.frame
    XCTAssertLessThanOrEqual(button.maxX, profile.minX + 2, file: file, line: line)
    XCTAssertEqual(button.midY, profile.midY, accuracy: 2, file: file, line: line)
    XCTAssertLessThanOrEqual(app.frame.maxX - profile.maxX, 24, file: file, line: line)
  }

  @MainActor func testPhotoPagingAndGamesFolderChoice() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    let mini = app.buttons["Open now playing"].firstMatch
    let song = try XCTUnwrap(mini.value as? String)
    openCollection("Photos", app: app)
    let all = app.buttons["photo-show-all"]
    XCTAssertTrue(all.waitForExistence(timeout: 6))
    all.tap()
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 5))
    let photo = app.buttons["media-item-sea"]
    XCTAssertTrue(photo.waitForExistence(timeout: 5))
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let screen = app.frame
    for name in ["All", "Folders", "Years"] {
      let tab = app.buttons["photo-tab-" + name]
      let bounds = tab.frame
      XCTAssertTrue(tab.isHittable && screen.contains(bounds))
      let samples = try stride(from: bounds.minX + 6, to: bounds.maxX - 6, by: 2).map {
        try screenColor(image, screen: screen, xOffset: $0, y: bounds.midY)[1]
      }
      XCTAssertGreaterThan(samples.max() ?? 0, 75, "Missing visible text for " + name)
    }
    XCTAssertTrue(mini.isHittable)
    let morning = app.buttons["media-item-sunrise"]
    XCTAssertTrue(morning.isHittable)
    let target = morning.frame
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
    middle.tap()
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
    returnToPhotoFolders(in: app, coast: coast, trips: trips)
    let scans = app.buttons["media-folder-scans"]
    XCTAssertTrue(scans.waitForExistence(timeout: 3))
    scans.tap()
    XCTAssertTrue(app.buttons["media-item-print"].waitForExistence(timeout: 4))
    XCTAssertFalse(photo.exists)
    app.tabBars.buttons["Home"].tap()
    openCollection("Games", app: app)
    XCTAssertTrue(app.buttons["games-choose"].waitForExistence(timeout: 5))
    let options = app.buttons["Collection options"]
    XCTAssertFalse(options.exists)
    XCTAssertFalse(app.buttons["photo-add"].exists)
    capture("games-folder", app: app)
    app.buttons["games-sample"].tap()
    let folder = app.buttons["Console"].firstMatch
    XCTAssertTrue(folder.waitForExistence(timeout: 5))
    assertBeforeAccounts(options, in: app)
    options.tap()
    let forget = app.buttons["Forget folder"]
    XCTAssertTrue(forget.waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Import catalog"].isHittable)
    XCTAssertTrue(app.buttons["Choose folder"].isHittable)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
    XCTAssertTrue(forget.waitForNonExistence(timeout: 3))
    folder.tap()
    let game = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Cloud Relay"))
      .firstMatch
    XCTAssertTrue(game.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-picker"].exists)
    XCTAssertFalse(options.exists)
    capture("games-shelf", app: app)
    game.tap()
    let close = app.buttons["game-close"]
    XCTAssertTrue(close.waitForExistence(timeout: 4))
    XCTAssertTrue(
      app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "M3U")).firstMatch.exists)
    capture("games-file", app: app)
    close.tap()
    XCTAssertTrue(game.waitForExistence(timeout: 4))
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
    capture("switch-music", app: app)
    openCollection("Books", app: app)
    capture("switch-books", app: app)
    openCollection("Music", app: app)
    XCTAssertEqual(picker.frame.midY, homeY, accuracy: 1)
    capture("switch-back", app: app)
    openCollection("Books", app: app)
    app.tabBars.buttons["Library"].tap()
    let tab = app.buttons["book-tab-All"]
    XCTAssertTrue(tab.waitForExistence(timeout: 6))
    let frame = tab.frame
    capture("books-library", app: app)
    dragBrowsePage(app, points: -170)
    XCTAssertEqual(tab.frame.midY, frame.midY, accuracy: 1)
    XCTAssertEqual(picker.frame.midY, homeY, accuracy: 1)
    capture("books-library-scrolled", app: app)
    let scrolled = try XCTUnwrap(app.screenshot().image.cgImage)
    let backdrop = try screenColor(
      scrolled, screen: app.frame, xOffset: frame.maxX - app.frame.minX - 4, y: frame.midY)
    XCTAssertTrue(backdrop.allSatisfy { $0 < 120 }, "Cover art must fade under the category labels")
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
    XCTAssertTrue(app.tabBars.buttons["Library"].wait(for: \.isSelected, toEqual: true, timeout: 5))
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
    app.tabBars.buttons["Library"].tap()
    chooseMediaLayout("Poster wall", in: app)
    XCTAssertTrue(title.waitForExistence(timeout: 4))
    capture("poster-wall", app: app)
    openCollection("Photos", app: app)
    XCTAssertTrue(app.tabBars.buttons["Library"].isSelected)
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
    XCTAssertTrue(app.tabBars.buttons["Library"].isSelected)
    XCTAssertEqual(app.buttons["media-layout"].value as? String, "Poster wall")
    app.tabBars.buttons["Search"].tap()
    let field = app.textFields["global-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    try await enterText("Tide\n", into: field, in: app, expecting: "Tide")
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-item-alps"].exists)
    capture("film-search", app: app)
    openCollection("Books", app: app)
    XCTAssertTrue(app.tabBars.buttons["Search"].isSelected)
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
    XCTAssertFalse(app.buttons["media-picker"].exists)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "Tide")
    XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
    field.tap()
    XCTAssertTrue(searchKeyboard(app, wait: true).waitForExistence(timeout: 3))
    openCollection("Music", app: app)
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(app.tabBars.buttons["Search"].isSelected)
    XCTAssertFalse(title.exists)
  }

  @MainActor func testMediaFiltersAndSortResetWithoutChangingLayout() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Movies", app: app)
    app.tabBars.buttons["Library"].tap()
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
    capture("movie-filter-options", app: app)
    genre.tap()
    let drama = app.buttons["media-filter-genre-Drama"]
    XCTAssertTrue(drama.waitForExistence(timeout: 6))
    drama.tap()
    let order = app.buttons["media-sort-released"]
    XCTAssertTrue(order.wait(for: \.isHittable, toEqual: true, timeout: 5))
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
  }

  @MainActor func testMediaOverviewNarrowsLibraryAndChangesFavorite() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    openCollection("Movies", app: app)
    app.tabBars.buttons["Library"].tap()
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
    edgeBack(app, leaving: result, returningTo: year)
    chooseMediaLayout("List", in: app)
    capture("movie-list", app: app)
    result.tap()
    XCTAssertTrue(app.buttons["media-play"].waitForExistence(timeout: 4))
    app.tabBars.buttons["Home"].tap()
    let all = app.buttons["media-all-newest"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    all.tap()
    XCTAssertTrue(app.tabBars.buttons["Library"].isSelected)
    XCTAssertTrue(app.buttons["media-item-tide"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["media-play"].exists)
    app.tabBars.buttons["Search"].tap()
    let genre = app.buttons["media-genre-Drama"]
    XCTAssertTrue(genre.waitForExistence(timeout: 4))
    genre.tap()
    XCTAssertTrue(result.waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["media-item-sand"].waitForExistence(timeout: 4))
    XCTAssertFalse(app.buttons["media-item-tide"].exists)
  }

  @MainActor func testGameCollectionHasSeparateSearchAndFormatViews() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Games", app: app)
    let sample = app.buttons["games-sample"]
    XCTAssertTrue(sample.waitForExistence(timeout: 4))
    sample.tap()
    let folder = app.buttons["Console"].firstMatch
    XCTAssertTrue(folder.waitForExistence(timeout: 5))
    capture("games-home", app: app)
    app.tabBars.buttons["Search"].tap()
    let field = app.textFields["global-search-field"]
    XCTAssertTrue(field.waitForExistence(timeout: 4))
    let originalWidth = field.frame.width
    try await enterText("cloud", into: field, in: app, expecting: "cloud")
    field.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
    XCTAssertEqual(field.frame.width, originalWidth, accuracy: 1)
    let game = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Cloud Relay"))
      .firstMatch
    XCTAssertFalse(game.exists)
    let recursive = app.switches["Include subfolders"].firstMatch
    XCTAssertTrue(recursive.waitForExistence(timeout: 4))
    XCTAssertEqual(recursive.value as? String, "0")
    let control = recursive.switches.firstMatch
    XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let thumb = control.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: 0.5))
    let on = control.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.5))
    thumb.press(forDuration: 0.15, thenDragTo: on, withVelocity: .slow, thenHoldForDuration: 0.1)
    XCTAssertTrue(hasValue("1", in: recursive))
    XCTAssertTrue(game.waitForExistence(timeout: 5))
    game.tap()
    let close = app.buttons["game-close"]
    XCTAssertTrue(close.waitForExistence(timeout: 5))
    close.tap()
    app.tabBars.buttons["Library"].tap()
    chooseMediaLayout("Formats", in: app)
    let format = app.buttons["games-format-M3U"]
    XCTAssertTrue(format.waitForExistence(timeout: 4))
    format.tap()
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Drift Circuit"))
        .firstMatch.waitForExistence(timeout: 4))
    XCTAssertFalse(game.exists)
    let chip = app.buttons["games-format-filter"]
    XCTAssertTrue(chip.waitForExistence(timeout: 4))
    app.buttons["library-reset"].tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 4))
    XCTAssertEqual(app.buttons["media-layout"].value as? String, "List")
    app.tabBars.buttons["Search"].tap()
    XCTAssertTrue(game.waitForExistence(timeout: 5))
    XCTAssertEqual(field.value as? String, "cloud")
    let surface = app.otherElements["music-search-surface"].firstMatch
    XCTAssertTrue(surface.waitForExistence(timeout: 5))
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForNonExistence(timeout: 4))
    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5)).tap()
    XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
    capture("games-search-focused", app: app)
    app.buttons["Clear search"].tap()
    XCTAssertTrue(app.buttons["Clear search"].waitForNonExistence(timeout: 3))
    let value = field.value as? String
    XCTAssertTrue((value ?? "").isEmpty || value == field.placeholderValue)
    XCTAssertEqual(field.frame.width, originalWidth, accuracy: 1)
    XCTAssertTrue(folder.waitForExistence(timeout: 4))
    capture("games-search-cleared", app: app)
    XCTAssertTrue(keyboard.exists)
  }
}
