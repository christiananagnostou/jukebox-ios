import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func assertLibraryToolbar(
    in app: XCUIApplication, actions: [String], trailing: String, above category: XCUIElement,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let frames = (["Accounts"] + actions + [trailing]).map { id in
      let control = app.buttons[id]
      XCTAssertTrue(control.isHittable, file: file, line: line)
      return control.frame
    }
    let toolbar = frames.reduce(CGRect.null) { $0.union($1) }
    let group = frames.dropFirst().dropLast().reduce(CGRect.null) { $0.union($1) }
    for (left, right) in zip(frames, frames.dropFirst()) {
      XCTAssertEqual(right.midY, frames[0].midY, accuracy: 2, file: file, line: line)
      XCTAssertLessThanOrEqual(left.maxX, right.minX + 1, file: file, line: line)
    }
    XCTAssertEqual(group.midX, toolbar.midX, accuracy: 3, file: file, line: line)
    XCTAssertGreaterThanOrEqual(category.frame.minY, toolbar.maxY - 1, file: file, line: line)
  }

  @MainActor func testLibraryLoadingReservesSongRowsAndLargeArtistGrid() throws {
    let app = makeApp()
    defer { app.terminate() }
    let library = app.browseTabButtons["Library"]
    let loading = app.descendants(matching: .any).matching(identifier: "music-loading").firstMatch
    for large in [false, true] {
      app.launchArguments = heldLibraryArguments + (large ? ["--large-text", "--appearance-dark"] : [])
      app.launch()
      XCTAssertTrue(library.appears(within: 8))
      library.tap()
      XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 12))
      chooseBrowseLayout(app, large ? "Grid" : "List")
      let name = large ? "Artists" : "Songs"
      let category = app.buttons["music-category-" + name]
      if !category.isHittable {
        app.descendants(matching: .any).matching(identifier: "music-category-tabs").firstMatch
          .swipeLeft()
      }
      category.tap()
      let visibleContent = try visibleFrame(loading, timeout: 4)
      capture("library-loading-" + name, app: app, screen: true)
      releaseListing(in: app)
      let first = app.buttons[large ? "artist-fixture-artist-0" : "song-fixture-track-0"]
      XCTAssertTrue(first.appears(within: 10))
      capture("library-populated-" + name, app: app, screen: true)
      let button = first.frame
      XCTAssertEqual(visibleContent.minY, button.minY, accuracy: 1)
      if large {
        let columns = max(1, Int((visibleContent.width / max(1, button.width)).rounded()))
        let next = app.buttons["artist-fixture-artist-\(columns)"]
        XCTAssertTrue(next.appears(within: 5))
        let secondRow = next.frame
        XCTAssertEqual(button.minX, secondRow.minX, accuracy: 1)
        XCTAssertEqual(button.width, secondRow.width, accuracy: 1)
        let rowStep = secondRow.minY - button.minY
        XCTAssertGreaterThan(rowStep, button.height)
        let lastRow = CGFloat((9 - 1) / columns)
        let lastCardBottom = button.maxY + lastRow * rowStep
        XCTAssertEqual(visibleContent.maxY, lastCardBottom, accuracy: 1)
      } else {
        XCTAssertEqual(visibleContent.maxY, button.maxY + 5 * button.height, accuracy: 1)
      }
      app.terminate()
    }
  }

  @MainActor func testDownloadRemovalConfirmsAbovePlayerAndCancelsSafely() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--download-library")
    func tap(_ title: String) { tapControl(app.buttons[title].firstMatch, title) }
    openDownloadFixtureAlbum(in: app)
    tap("song-actions-fixture-track-0")
    tap("Download for offline")
    app.browseTabButtons["Library"].tap()
    tap("music-downloads")
    let row = app.buttons["download-group-fixture-track-0"]
    let player = app.buttons["Open now playing"]
    XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 8))
    row.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 8))
    let target = try visibleFrame(toggle, timeout: 5)
    let window = app.frame
    XCTAssertTrue(window.contains(target) && target.width >= 44 && target.height >= 44)
    XCTAssertTrue(toggle.isEnabled)
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: target.midX - window.minX, dy: target.midY - window.minY)
    ).tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 3))
    XCTAssertTrue(player.appears(within: 5))
    let playerTop = player.frame.minY
    let alert = app.alerts.firstMatch
    let remove = alert.buttons["Remove"]
    func confirmPresentation(_ name: String) {
      tap("Remove download")
      let ready = remove.wait(for: \.isHittable, toEqual: true, timeout: 5)
      capture(name, app: app, screen: true)
      XCTAssertTrue(ready)
      XCTAssertTrue(alert.buttons["Cancel"].isHittable)
      XCTAssertLessThan(remove.frame.maxY, playerTop)
      XCTAssertEqual(alert.frame.midY, app.frame.midY, accuracy: app.frame.height * 0.1)
    }
    row.press(forDuration: 0.8)
    confirmPresentation("remove-download-after-long-press")
    alert.buttons["Cancel"].tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(
      app.buttons["mini-toggle"].label, "Play", "Cancelling must leave playback paused")
    row.swipeLeft()
    capture("download-swipe-actions", app: app, screen: true)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play", "Swiping must leave playback paused")
    confirmPresentation("remove-download-after-swipe")
    remove.tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["No downloads yet"].appears(within: 5))
    XCTAssertTrue(player.exists)
  }

  @MainActor func chooseBrowseLayout(_ app: XCUIApplication, _ value: String) {
    let trigger = app.buttons["music-layout"]
    XCTAssertTrue(trigger.isHittable)
    let height = (trigger.frame.height * 1_000_000).rounded() / 1_000_000
    XCTAssertGreaterThanOrEqual(height, 44)
    if trigger.value as? String != value {
      trigger.tap()
      app.buttons[value].tap()
    }
    XCTAssertEqual(trigger.value as? String, value)
    XCTAssertFalse(
      app.buttons["close-browse-sheet"].exists, "Changing layout preserves the Library surface")
  }
  @MainActor private func replaceYear(_ app: XCUIApplication, id: String, value: String) {
    let field = app.textFields[id]
    XCTAssertTrue(field.appears(within: 3))
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
    let previous = field.value as? String ?? ""
    field.typeText(
      String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + value)
    XCTAssertEqual(field.value as? String, value)
  }
  @MainActor private func showYearChoices(_ app: XCUIApplication) {
    app.buttons["music-sort-filter"].tap()
    app.buttons["browse-release-years"].tap()
    let all = app.buttons["browse-years-all"]
    XCTAssertTrue(all.appears(within: 5))
    XCTAssertTrue(all.isHittable)
  }

  @MainActor func testLibraryHubHeaderMenusAndIndependentScopes() throws {
    let app = launchPlaybackFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    let tabs = app.browseTabButtons
    XCTAssertEqual(tabs.count, 3)
    XCTAssertFalse(tabs["Collections"].exists)
    XCTAssertLessThan(tabs["Home"].frame.midX, tabs["Search"].frame.midX)
    XCTAssertLessThan(tabs["Search"].frame.midX, tabs["Library"].frame.midX)
    let media = app.buttons["media-picker"]
    let account = app.buttons["Accounts"]
    for control in [media, account] {
      XCTAssertTrue(control.isHittable)
      XCTAssertGreaterThanOrEqual(control.frame.height + 1e-9, 44)
    }
    capture("library-hub-split-bar", app: app)
    XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "music-library-picker").count, 0)
    XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
    XCTAssertEqual(media.frame.midY, tabs["Library"].frame.midY, accuracy: 2)
    XCTAssertGreaterThan(media.frame.minX, tabs["Library"].frame.maxX)
    XCTAssertLessThanOrEqual(account.frame.minX - app.frame.minX, 24)
    XCTAssertFalse(app.buttons["Music library"].exists)
    media.mediaButtonCenter.tap()
    let movies = app.buttons["collection-movies"]
    XCTAssertTrue(movies.appears(within: 3))
    XCTAssertTrue(media.isSelected)
    let music = app.buttons["collection-music"]
    XCTAssertTrue(music.isSelected)
    let musicFrame = music.frame
    for title in ["movies", "photos", "books"] {
      XCTAssertTrue(app.buttons["collection-" + title].isHittable)
    }
    let current = app.buttons["Music"]
    let live = app.buttons["Live recordings"]
    func checkLibraries() {
      XCTAssertTrue(live.wait(for: \.isHittable, toEqual: true, timeout: 3))
      XCTAssertTrue(current.isSelected)
      XCTAssertFalse(live.isSelected)
      XCTAssertTrue(movies.waitForNonExistence(timeout: 3))
      XCTAssertFalse(app.buttons["Done"].exists)
    }
    music.tap()
    checkLibraries()
    capture("music-library-menu", app: app)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
    XCTAssertTrue(live.waitForNonExistence(timeout: 3))
    XCTAssertTrue(media.wait(for: \.isSelected, toEqual: false, timeout: 3))
    let start = media.mediaButtonCenter
    let target = start.withOffset(CGVector(
      dx: musicFrame.midX - media.frame.midX, dy: musicFrame.midY - media.frame.midY))
    start.press(forDuration: 0.4, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.12)
    checkLibraries()
    current.tap()
    XCTAssertTrue(live.waitForNonExistence(timeout: 3))
    XCTAssertFalse(app.buttons["Play album"].exists, "Outside dismissal does not activate a card")
    account.tap()
    XCTAssertTrue(app.buttons["Connection details"].appears(within: 3))
    closeSettings(in: app)
    XCTAssertTrue(app.buttons["Connection details"].waitForNonExistence(timeout: 3))
    tabs["Library"].tap()
    XCTAssertTrue(app.buttons["music-category-Albums"].isSelected)
    XCTAssertEqual(app.buttons.matching(identifier: "music-sort-filter").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "music-layout").count, 1)
    selectMusicLibrary("Live recordings", in: app)
    openSearch(app)
    let field = app.textFields["global-search-field"].firstMatch
    field.typeText("Mira Sol")
    XCTAssertFalse(app.buttons["search-done"].exists)
    let searchLibraryBeforeMenu = try XCTUnwrap(media.value as? String)
    media.mediaButtonCenter.tap()
    XCTAssertTrue(movies.appears(within: 3))
    XCTAssertTrue(media.isSelected)
    XCTAssertFalse(app.buttons["Done"].exists)
    media.mediaButtonCenter.tap()
    XCTAssertTrue(movies.waitForNonExistence(timeout: 3))
    XCTAssertTrue(field.appears(within: 3))
    XCTAssertTrue(field.isHittable)
    XCTAssertEqual(field.value as? String, "Mira Sol")
    XCTAssertEqual(media.value as? String, searchLibraryBeforeMenu)
    selectMusicLibrary("Music", in: app)
    XCTAssertEqual(field.value as? String, "Mira Sol")
    dismissSearchKeyboard(app)
    XCTAssertTrue(tabs["Library"].isHittable)
    tabs["Library"].tap()
    XCTAssertTrue(tabs["Library"].isSelected)
    XCTAssertEqual(media.value as? String, "Live recordings")
    tabs["Search"].tap()
    XCTAssertEqual(media.value as? String, "Music")
    XCTAssertEqual(field.value as? String, "Mira Sol")
    assertSearchKeyboardDismissed(app)
    capture("library-hub-header-menus", app: app)
  }
  @MainActor func testVisibleLibraryTabsCompactHomeAndSingleRoot() throws {
    let app = launchFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    XCTAssertFalse(app.navigationBars.staticTexts["Dashboard"].exists)
    let heading = app.buttons["home-heading-discover"]
    let defaultHeadingHeight = heading.frame.height
    XCTAssertEqual(defaultHeadingHeight, 44, accuracy: 1)
    let library = app.buttons["media-picker"]
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "media-picker").firstMatch.exists
    )
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertGreaterThanOrEqual(library.frame.height, 44)
    loadPausedFixtureAlbum(app)
    let currentTitle = app.staticTexts["mini-title"].label
    capture("home-compact", app: app)
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertTrue(app.buttons["Open After the last train"].appears(within: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertTrue(app.buttons["home-heading-favorites"].appears(within: 3))
    revealInBrowse(heading, app: app)
    XCTAssertFalse(app.staticTexts["Recently added"].exists)
    capture("home-live-root", app: app)
    openSearch(app)
    XCTAssertTrue(app.textFields["global-search-field"].firstMatch.appears(within: 3))
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertFalse(app.navigationBars.staticTexts["Search music"].exists)
    dismissSearchKeyboard(app)
    app.browseTabButtons["Home"].tap()
    selectMusicLibrary("Music", in: app)
    selectMusicLibrary("Live recordings", in: app)
    selectMusicLibrary("Music", in: app)
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    app.browseTabButtons["Library"].tap()
    XCTAssertEqual(app.buttons["media-picker"].value as? String, "Music")
    let albums = app.buttons["music-category-Albums"]
    let songs = app.buttons["music-category-Songs"]
    XCTAssertTrue(albums.isSelected)
    XCTAssertGreaterThanOrEqual(songs.frame.height, 44)
    let before = songs.frame
    let strip = app.descendants(matching: .any).matching(identifier: "music-category-tabs").firstMatch
    let fullyVisible = strip.frame.intersection(app.frame).contains(before)
    songs.tap()
    XCTAssertTrue(songs.isSelected)
    if fullyVisible { XCTAssertEqual(songs.frame.midX, before.midX, accuracy: 1) }
    XCTAssertFalse(albums.isSelected)
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.appears(within: 5))
    albums.tap()
    XCTAssertTrue(albums.isSelected)
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", "--single-library"]
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    XCTAssertFalse(app.buttons["music-library-picker"].exists)
    library.mediaButtonCenter.tap()
    XCTAssertTrue(app.buttons["collection-movies"].appears(within: 3))
    XCTAssertFalse(app.buttons["Music library"].exists)
    app.buttons["collection-music"].tap()
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: false, timeout: 3))
    XCTAssertFalse(app.buttons["Live recordings"].exists)
    capture("home-single-root", app: app)
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--single-library", "--large-text", "--appearance-dark",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    XCTAssertGreaterThanOrEqual(heading.frame.height, defaultHeadingHeight)
    XCTAssertLessThanOrEqual(heading.frame.maxY, app.scrollViews["home-rail-discover"].frame.minY)
    capture("home-accessibility-growth", app: app)
    app.browseTabButtons["Library"].tap()
    let largeSongs = app.buttons["music-category-Songs"]
    selectLibraryTab(largeSongs, in: app, strip: "music-category-tabs")
    XCTAssertGreaterThanOrEqual(largeSongs.frame.height, 44)
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.appears(within: 5))
    capture("music-categories-accessibility", app: app)
  }

  @MainActor private func openUnfilteredSearch(_ app: XCUIApplication) async throws {
    try await tapSettledField(showSearchField(app), in: app, verticalOffset: 0)
    XCTAssertTrue(app.waitForKeyboard(visible: true), "Fresh search did not present its keyboard")
    let allResults = app.buttons["search-filter-All"]
    XCTAssertTrue(allResults.appears(within: 5))
    XCTAssertTrue(allResults.isSelected)
  }

  @MainActor func assertFilterDrawer(_ app: XCUIApplication, closeID: String, first: String) {
    let done = app.buttons[closeID]
    let row = app.buttons[first]
    XCTAssertTrue(done.appears(within: 5))
    XCTAssertTrue(row.appears(within: 5))
    XCTAssertEqual(done.label, "Done")
    XCTAssertEqual(row.label, "Release year")
    XCTAssertEqual(row.value as? String, "All years")
    XCTAssertTrue(waitForButton(done, in: app, timeout: 5))
    XCTAssertGreaterThanOrEqual(row.frame.minY, done.frame.maxY - 1)
    XCTAssertGreaterThanOrEqual(row.frame.height, 44)
  }

  @MainActor func testReleaseYearsKeepSelectionAboveLoadingGrid() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--single-library", "--hold-years")
    app.browseTabButtons["Library"].tap()
    tapControl(app.buttons["music-sort-filter"])
    tapControl(app.buttons["browse-release-years"])
    let status = app.descendants(matching: .any).matching(identifier: "loading-release-years").firstMatch
    let grid = try visibleFrame(status, timeout: 5)
    let caption = app.staticTexts["browse-years-caption"]
    let reserved = try visibleFrame(caption, timeout: 4)
    XCTAssertFalse(app.buttons["browse-years-all"].exists)
    capture("release-year-loading", app: app, screen: true)
    releaseListing(in: app)
    let first = app.buttons["browse-years-all"]
    XCTAssertTrue(waitForButton(first, in: app, timeout: 5))
    XCTAssertEqual(caption.frame, reserved)
    XCTAssertEqual(first.frame.minY, grid.minY, accuracy: 1)
    XCTAssertFalse(status.exists)
    capture("release-year-ready", app: app, screen: true)
    backToDrawerRow("browse-release-years", in: app)
    tapControl(app.buttons["browse-release-years"])
    XCTAssertTrue(waitForButton(first, in: app, timeout: 5))
    XCTAssertFalse(status.exists)
    XCTAssertEqual(caption.frame, reserved)
  }

  @MainActor func testFilterDrawerFitsExpandsAndReturns() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Requires an edge-attached sheet")
    continueAfterFailure = false
    let app = launchFixture("--single-library")
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.appears(within: 8))
    library.tap()
    let filters = app.buttons["music-sort-filter"]
    XCTAssertTrue(waitForButton(filters, in: app, timeout: 5))
    filters.tap()
    let done = app.buttons["close-browse-sheet"]
    let last = app.buttons["browse-sort-recentlyAdded"]
    let screen = app.frame
    func waitForHeader(_ range: ClosedRange<CGFloat>) {
      let matches = NSPredicate { _, _ in
        MainActor.assumeIsolated {
          guard let frame = try? done.snapshot().frame, !frame.isEmpty else { return false }
          return range.contains(frame.midY)
        }
      }
      if !matches.evaluate(with: nil) {
        wait(for: [XCTNSPredicateExpectation(predicate: matches, object: nil)], timeout: 5)
      }
    }
    func dragHeader(to y: CGFloat) {
      let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
      let start = top.withOffset(CGVector(dx: 0, dy: done.frame.midY - screen.minY))
      let end = top.withOffset(CGVector(dx: 0, dy: y - screen.minY))
      start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0.25)
    }
    func checkYears(at height: CGFloat, captureName: String) {
      tapControl(app.buttons["browse-release-years"])
      XCTAssertTrue(waitForButton(app.buttons["browse-years-all"], in: app, timeout: 5))
      XCTAssertEqual(done.frame.midY, height, accuracy: 2, "Opening Release year moved the drawer")
      capture(captureName, app: app, screen: true)
      backToDrawerRow("browse-release-years", in: app)
      XCTAssertTrue(waitForButton(last, in: app, timeout: 5))
      XCTAssertEqual(done.frame.midY, height, accuracy: 2, "Back moved the drawer")
    }
    XCTAssertTrue(waitForButton(last, in: app, timeout: 5))
    let fitted = done.frame.midY
    XCTAssertGreaterThan(fitted, screen.minY + screen.height * 0.25)
    XCTAssertLessThan(screen.maxY - last.frame.maxY, 100)
    capture("music-filters-fitted", app: app, screen: true)
    checkYears(at: fitted, captureName: "music-filters-years-fitted")
    dragHeader(to: screen.minY + screen.height * 0.1)
    waitForHeader(screen.minY...(screen.minY + screen.height * 0.2))
    XCTAssertTrue(last.isHittable)
    capture("music-filters-expanded", app: app, screen: true)
    checkYears(at: done.frame.midY, captureName: "music-filters-years-expanded")
    dragHeader(to: fitted)
    waitForHeader((fitted - 2)...(fitted + 2))
    XCTAssertTrue(last.isHittable)
    done.tap()
    XCTAssertTrue(done.waitForNonExistence(timeout: 4))
  }

  @MainActor func testMusicBrowseLayoutsSortFilterAndRetention() async throws {
    continueAfterFailure = false
    let app = launchFixture()
    loadPausedFixtureAlbum(app)
    let mini = app.buttons["mini-toggle"]
    let playing = app.staticTexts["mini-title"].label
    let music = app.browseTabButtons["Library"]
    music.tap()
    chooseBrowseLayout(app, "Grid")
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    let filters = app.buttons["music-sort-filter"]
    let category = app.buttons["music-category-Albums"]
    let tools = ["music-favorites", "music-sort-filter", "music-layout"]
    assertLibraryToolbar(in: app, actions: tools, trailing: "music-downloads", above: category)
    let categoryStrip = app.descendants(matching: .any).matching(identifier: "music-category-tabs")
      .firstMatch
    XCTAssertGreaterThanOrEqual(filters.frame.height, 44)
    let collection = app.collectionViews["music-collection"]
    XCTAssertGreaterThanOrEqual(categoryStrip.frame.width, collection.frame.width - 48)
    XCTAssertLessThan(collection.frame.minY, category.frame.minY)
    XCTAssertGreaterThan(collection.frame.maxY, music.frame.minY)
    XCTAssertGreaterThanOrEqual(
      app.buttons["Open The quiet hours"].frame.minY, category.frame.maxY - 1)
    capture("music-browse-album-grid", app: app, screen: true)
    chooseBrowseLayout(app, "List")
    XCTAssertGreaterThanOrEqual(app.buttons["Open The quiet hours"].frame.height, 44)
    capture("music-browse-album-list", app: app, screen: true)
    chooseBrowseLayout(app, "Grid")
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(app.buttons["browse-sort-album"].exists)
    XCTAssertFalse(app.buttons["browse-years-all"].exists)
    XCTAssertFalse(app.buttons["browse-favorites-only"].exists)
    assertFilterDrawer(app, closeID: "close-browse-sheet", first: "browse-release-years")
    capture("music-browse-sort-filter-sheet", app: app, screen: true)
    app.buttons["browse-sort-year"].tap()
    let summary = app.buttons["music-sort-summary"]
    XCTAssertTrue(summary.appears(within: 5))
    XCTAssertEqual(summary.value as? String, "Newest year")
    XCTAssertFalse(filters.isSelected)
    let heart = app.buttons["music-favorites"]
    XCTAssertEqual(heart.frame.midY, filters.frame.midY, accuracy: 2)
    XCTAssertGreaterThanOrEqual(heart.frame.height, 44)
    heart.tap()
    XCTAssertTrue(heart.isSelected)
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].appears(within: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    app.browseTabButtons["Home"].tap()
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    heart.tap()
    XCTAssertEqual(summary.value as? String, "Newest year", "Removing a filter keeps the order")
    summary.tap()
    XCTAssertTrue(app.buttons["browse-sort-year"].isSelected)
    app.buttons["browse-sort-title"].tap()
    XCTAssertTrue(summary.waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    XCTAssertEqual(mini.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, playing)
    app.buttons["music-category-Artists"].tap()
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].appears(within: 5))
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    chooseBrowseLayout(app, "Grid")
    capture("music-browse-artist-grid", app: app, screen: true)
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(app.buttons["browse-sort-year"].exists)
    XCTAssertFalse(app.buttons["browse-sort-artist"].exists)
    XCTAssertTrue(app.buttons["browse-sort-title"].exists)
    app.buttons["close-browse-sheet"].tap()
    heart.tap()
    let artist = app.buttons["artist-fixture-artist-0"]
    XCTAssertTrue(artist.appears(within: 5))
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "North Window")
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    chooseBrowseLayout(app, "List")
    XCTAssertTrue(heart.isSelected)
    heart.tap()
    XCTAssertFalse(heart.isSelected)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.buttons["music-category-Artists"].isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    let songs = app.buttons["music-category-Songs"]
    tapControl(songs)
    XCTAssertTrue(songs.wait(for: \.isSelected, toEqual: true, timeout: 5))
    tapControl(filters)
    tapControl(app.buttons["browse-sort-title"])
    XCTAssertTrue(summary.waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.buttons["song-fixture-track-0"].appears(within: 5))
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    chooseBrowseLayout(app, "Grid")
    XCTAssertGreaterThanOrEqual(app.buttons["song-fixture-track-0"].frame.height, 44)
    capture("music-browse-song-grid", app: app, screen: true)
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(app.buttons["browse-sort-year"].exists)
    app.buttons["browse-sort-album"].tap()
    XCTAssertEqual(summary.value as? String, "Album A–Z")
    heart.tap()
    XCTAssertTrue(app.buttons["song-fixture-album-1-track-0"].appears(within: 5))
    XCTAssertFalse(app.buttons["song-fixture-track-0"].exists)
    try await openUnfilteredSearch(app)
    dismissSearchKeyboard(app)
    music.tap()
    XCTAssertTrue(app.buttons["music-category-Songs"].isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    XCTAssertEqual(app.buttons["media-picker"].value as? String, "Music")
    XCTAssertEqual(app.staticTexts["mini-title"].label, playing)
    XCTAssertEqual(mini.label, "Play")
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--single-library", "--appearance-dark", "--large-text",
    ]
    app.launch()
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    XCTAssertTrue(heart.isSelected)
    heart.tap()
    XCTAssertFalse(heart.isSelected)
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    XCTAssertTrue(app.buttons["media-picker"].exists)
    XCTAssertTrue(categoryStrip.isHittable)
    let artistCategory = app.buttons["music-category-Artists"]
    if !artistCategory.isHittable { categoryStrip.swipeLeft() }
    XCTAssertGreaterThanOrEqual(artistCategory.frame.height, 44)
    assertLibraryToolbar(in: app, actions: tools, trailing: "music-downloads", above: artistCategory)
    artistCategory.tap()
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].appears(within: 5))
    let albumCategory = app.buttons["music-category-Albums"]
    if !albumCategory.isHittable { categoryStrip.swipeRight() }
    albumCategory.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    capture("music-browse-grid-dark-large", app: app, screen: true)
    chooseBrowseLayout(app, "List")
    XCTAssertGreaterThanOrEqual(app.buttons["Open The quiet hours"].frame.height, 44)
    capture("music-browse-dark-large", app: app, screen: true)
    app.terminate()
    app.launchArguments = heldLibraryArguments
    app.launch()
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    app.buttons["music-category-Artists"].tap()
    let loading = app.descendants(matching: .any).matching(identifier: "music-loading").firstMatch
    XCTAssertTrue(loading.appears(within: 5))
    XCTAssertFalse(app.staticTexts["Loading artists…"].exists)
    capture("music-browse-reserved-skeleton", app: app, screen: true)
    releaseListing(in: app)
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].appears(within: 8))
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", transportArgument, "--catalog-error"]
    app.launch()
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    XCTAssertTrue(app.buttons["Retry"].firstMatch.appears(within: 5))
    XCTAssertGreaterThanOrEqual(app.buttons["Retry"].firstMatch.frame.height, 44)
    capture("music-browse-retry", app: app, screen: true)
  }
  @MainActor func testReleaseYearsSharedRangeAllAndArtistExclusion() async throws {
    continueAfterFailure = false
    let app = launchFixture()
    let music = app.browseTabButtons["Library"]
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    let heart = app.buttons["music-favorites"]
    if heart.isSelected { heart.tap() }
    showYearChoices(app)
    let sheet = app.scrollViews["music-year-sheet"]
    let all = app.buttons["browse-years-all"]
    all.tap()
    XCTAssertTrue(all.isSelected)
    let decade = app.buttons["browse-years-decade-1990"]
    let year = app.buttons["browse-years-1998"]
    let caption = app.staticTexts["browse-years-caption"]
    XCTAssertGreaterThanOrEqual(all.frame.height, 44)
    XCTAssertGreaterThanOrEqual(decade.frame.height, 44)
    XCTAssertTrue(decade.exists)
    XCTAssertFalse(year.exists)
    capture("music-release-years-all", app: app, screen: true)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].appears(within: 5))
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].exists)
    showYearChoices(app)
    if !decade.isHittable { sheet.swipeUp() }
    decade.tap()
    XCTAssertTrue(decade.isSelected)
    XCTAssertTrue(year.appears(within: 4))
    XCTAssertEqual(caption.label, "1990s")
    if !year.isHittable { sheet.swipeUp() }
    year.tap()
    XCTAssertTrue(year.isSelected)
    XCTAssertEqual(caption.label, "1998")
    XCTAssertFalse(all.isSelected)
    XCTAssertFalse(app.buttons["browse-years-1997"].exists)
    capture("music-release-years-range", app: app, screen: true)
    app.buttons["close-browse-sheet"].tap()
    let chip = app.buttons["music-year-filter"]
    XCTAssertEqual(chip.value as? String, "1998")
    XCTAssertGreaterThanOrEqual(app.buttons["music-year-filter-clear"].frame.width, 44)
    heart.tap()
    XCTAssertEqual(chip.value as? String, "1998", "Favorites must preserve the year")
    heart.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    XCTAssertFalse(
      app.buttons["Open After the last train"].exists, "Numeric ranges exclude undated")
    XCTAssertFalse(app.buttons["Open A field guide to distant weather"].exists)
    app.buttons["music-category-Artists"].tap()
    let artist = app.buttons["artist-fixture-artist-0"]
    XCTAssertTrue(artist.appears(within: 5))
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(
      app.descendants(matching: .any).matching(identifier: "browse-release-years").firstMatch.exists
    )
    XCTAssertFalse(decade.exists)
    app.buttons["close-browse-sheet"].tap()
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    showYearChoices(app)
    XCTAssertEqual(caption.label, "1998")
    app.buttons["close-browse-sheet"].tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "Timeline")
    XCTAssertTrue(app.collectionViews["music-timeline"].appears(within: 5))
    app.buttons["music-category-Songs"].tap()
    XCTAssertTrue(app.buttons["song-fixture-track-0"].appears(within: 5))
    XCTAssertFalse(app.buttons["song-fixture-album-1-track-0"].exists)
    chip.tap()
    XCTAssertTrue(app.staticTexts["music-year-count"].wait(for: \.label, toEqual: "24 songs", timeout: 5))
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--appearance-dark", "--large-text", "--fixture-rtl",
    ]
    app.launch()
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    showYearChoices(app)
    XCTAssertEqual(caption.label, "1998")
    let allFrame = all.frame
    XCTAssertTrue(sheet.frame.contains(allFrame))
    XCTAssertFalse(all.isSelected)
    let latest = app.buttons["browse-years-decade-2020"].frame
    XCTAssertGreaterThan(allFrame.midX, latest.midX)
    XCTAssertGreaterThanOrEqual(latest.height, 44)
    capture("music-release-years-dark-large-rtl", app: app, screen: true)
    all.tap()
    XCTAssertTrue(all.isSelected)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].appears(within: 5))
    try await openUnfilteredSearch(app)
    XCTAssertTrue(app.staticTexts["Search your music"].exists)
    dismissSearchKeyboard(app)
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", "--single-library"]
    app.launch()
    XCTAssertTrue(music.appears(within: 8))
    music.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    showYearChoices(app)
    all.tap()
    XCTAssertTrue(app.buttons["browse-years-decade-1700"].exists)
    XCTAssertTrue(app.buttons["browse-years-decade-2020"].exists)
    XCTAssertFalse(app.buttons["browse-years-decade-1800"].exists)
    app.buttons["browse-years-from"].tap()
    XCTAssertTrue(app.waitForKeyboard(visible: true, timeout: 5))
    replaceYear(app, id: "year-editor-from", value: "0")
    XCTAssertFalse(app.buttons["year-editor-done"].isEnabled)
    let hide = app.buttons["year-editor-keyboard"]
    XCTAssertTrue(hide.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertGreaterThanOrEqual(hide.frame.height, 44)
    let keyboardFrame = try XCTUnwrap(app.keyboardFrame)
    XCTAssertLessThanOrEqual(hide.frame.maxY, keyboardFrame.minY + 1)
    capture("music-release-years-keyboard", app: app, screen: true)
    hide.tap()
    XCTAssertTrue(app.waitForKeyboard(visible: false, timeout: 5))
    app.buttons["year-editor-cancel"].tap()
    XCTAssertTrue(all.isSelected, "Invalid and cancelled local drafts cannot change accepted All")
    app.buttons["browse-years-from"].tap()
    replaceYear(app, id: "year-editor-from", value: "1970")
    replaceYear(app, id: "year-editor-to", value: "1980")
    XCTAssertTrue(app.buttons["year-editor-done"].isEnabled)
    app.buttons["year-editor-done"].tap()
    XCTAssertEqual(app.staticTexts["browse-years-caption"].label, "1970–1980")
    XCTAssertFalse(all.isSelected)
    app.buttons["close-browse-sheet"].tap()
    let widen = app.buttons["music-widen-results"]
    XCTAssertTrue(widen.appears(within: 5))
    widen.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open After the last train"].appears(within: 5))
    showYearChoices(app)
    let earliest = app.buttons["browse-years-decade-1700"]
    if !earliest.isHittable { sheet.swipeUp() }
    earliest.tap()
    XCTAssertEqual(caption.label, "1700s")
    let exact = app.buttons["browse-years-1700"]
    if !exact.isHittable { sheet.swipeUp() }
    exact.tap()
    XCTAssertEqual(caption.label, "1700")
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open Soft geometry · Volume 16"].appears(within: 5))
    chip.tap()
    XCTAssertEqual(caption.label, "1700")
    capture("music-release-years-wide-exact", app: app, screen: true)
    app.buttons["close-browse-sheet"].tap()
    let reset = app.buttons["library-reset"]
    XCTAssertTrue(reset.isHittable)
    XCTAssertGreaterThanOrEqual(reset.frame.width, 44)
    app.buttons["music-sort-filter"].tap()
    app.buttons["browse-sort-year"].tap()
    let order = app.buttons["music-sort-summary"]
    XCTAssertTrue(order.appears(within: 5))
    heart.tap()
    XCTAssertTrue(heart.isSelected)
    reset.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 4))
    XCTAssertFalse(reset.exists)
    XCTAssertFalse(order.exists)
    XCTAssertFalse(heart.isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertTrue(app.buttons["Open After the last train"].appears(within: 5))
  }
}
