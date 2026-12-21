import UIKit
import XCTest

extension JukeboxUITests {
  private var heldLibraryArguments: [String] {
    ["--fixture", "--muted", transportArgument, "--hold-library"]
  }

  @MainActor private func releaseListing(_ loading: XCUIElement) {
    loading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).doubleTap()
  }

  @MainActor func testLibraryLoadingReservesSongRowsAndLargeArtistGrid() throws {
    let app = makeApp()
    defer { app.terminate() }
    let library = app.tabBars.buttons["Library"]
    let loading = app.descendants(matching: .any).matching(identifier: "music-loading").firstMatch
    for large in [false, true] {
      app.launchArguments = heldLibraryArguments + (large ? ["--large-text", "--appearance-dark"] : [])
      app.launch()
      XCTAssertTrue(library.waitForExistence(timeout: 8))
      library.tap()
      XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 12))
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
      releaseListing(loading)
      let first = app.buttons[large ? "artist-fixture-artist-0" : "song-fixture-track-0"]
      XCTAssertTrue(first.waitForExistence(timeout: 10))
      capture("library-populated-" + name, app: app, screen: true)
      let button = first.frame
      XCTAssertEqual(visibleContent.minY, button.minY, accuracy: 1)
      if large {
        let columns = max(1, Int((visibleContent.width / max(1, button.width)).rounded()))
        let next = app.buttons["artist-fixture-artist-\(columns)"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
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

  @MainActor func testDownloadRemovalConfirmsAbovePlayerAndCancelsSafely() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--download-library")
    defer { app.terminate() }
    func tap(_ title: String) {
      let button = app.buttons[title].firstMatch
      XCTAssertTrue(button.wait(for: \.isHittable, toEqual: true, timeout: 8), title)
      button.tap()
    }
    openDownloadFixtureAlbum(in: app)
    tap("song-actions-fixture-track-0")
    tap("Download song")
    app.tabBars.buttons["Library"].tap()
    tap("music-downloads")
    let row = app.buttons["download-group-fixture-track-0"]
    let player = app.buttons["Open now playing"]
    XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 8))
    row.tap()
    tap("mini-toggle")
    XCTAssertTrue(player.waitForExistence(timeout: 5))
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
    XCTAssertTrue(app.staticTexts["No downloads yet"].waitForExistence(timeout: 5))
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
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    field.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
    let previous = field.value as? String ?? ""
    field.typeText(
      String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + value)
    XCTAssertEqual(field.value as? String, value)
  }
  @MainActor private func showYearChoices(_ app: XCUIApplication) {
    app.buttons["browse-release-years"].tap()
    let all = app.buttons["browse-years-all"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    XCTAssertTrue(all.isHittable)
  }

  @MainActor func testLibraryHubHeaderMenusAndIndependentScopes() throws {
    continueAfterFailure = false
    let app = makeApp()
    let run = UUID().uuidString
    app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + run]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    let tabs = app.tabBars.firstMatch
    XCTAssertEqual(tabs.buttons.count, 3)
    XCTAssertLessThan(tabs.buttons["Home"].frame.midX, tabs.buttons["Search"].frame.midX)
    XCTAssertLessThan(tabs.buttons["Search"].frame.midX, tabs.buttons["Library"].frame.midX)
    let media = app.buttons["media-picker"]
    let library = app.buttons["music-library-picker"]
    let account = app.buttons["Accounts"]
    for control in [media, library, account] {
      XCTAssertTrue(control.isHittable)
      XCTAssertGreaterThanOrEqual(control.frame.height + 1e-9, 44)
    }
    let titleFont = UIFont.preferredFont(
      forTextStyle: .title3,
      compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
    let titleWidth = ("Music" as NSString).size(
      withAttributes: [.font: UIFont.systemFont(ofSize: titleFont.pointSize, weight: .semibold)]
    ).width
    XCTAssertGreaterThanOrEqual(
      media.frame.width + 1e-6, titleWidth + 6,
      "The selector must fit the rendered Music label and spacing, not just its AX value")
    capture("library-hub-visible-title", app: app)
    XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "music-library-picker").count, 1)
    XCTAssertEqual(library.frame.midY, account.frame.midY, accuracy: 2)
    XCTAssertLessThanOrEqual(library.frame.maxX, account.frame.minX + 2)
    XCTAssertLessThanOrEqual(
      media.frame.minX - app.frame.minX, 24, "The media title stays at the leading edge")
    XCTAssertLessThanOrEqual(
      app.frame.maxX - account.frame.maxX, 24, "Library/account stay at the trailing edge")
    XCTAssertEqual(
      app.buttons.matching(
        NSPredicate(
          format: "label == %@ AND identifier != %@", "Music library", "music-library-picker")
      ).count, 0)
    media.tap()
    let selectedMusic = app.buttons["Music"]
    XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
    XCTAssertTrue(selectedMusic.isSelected)
    XCTAssertFalse(app.buttons["Done"].exists, "Menus have no Done footer")
    for title in ["Movies", "Photos", "Books", "Games"] {
      XCTAssertTrue(app.buttons[title].isEnabled)
    }
    selectedMusic.tap()
    XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
    library.tap()
    XCTAssertTrue(app.buttons["Music"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Music"].isSelected)
    XCTAssertFalse(app.buttons["Done"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
    XCTAssertTrue(app.buttons["Music"].waitForNonExistence(timeout: 3))
    XCTAssertFalse(app.buttons["Play album"].exists, "Outside dismissal does not activate a card")
    account.tap()
    XCTAssertTrue(app.buttons["Connection details"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.buttons["Done"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
    XCTAssertTrue(app.buttons["Connection details"].waitForNonExistence(timeout: 3))
    tabs.buttons["Library"].tap()
    XCTAssertTrue(app.buttons["music-category-Albums"].isSelected)
    XCTAssertEqual(app.buttons.matching(identifier: "music-sort-filter").count, 1)
    XCTAssertEqual(app.buttons.matching(identifier: "music-layout").count, 1)
    selectMusicLibrary("Live recordings", in: app)
    openSearch(app)
    let field = app.textFields["global-search-field"].firstMatch
    field.typeText("Mira Sol")
    XCTAssertFalse(app.buttons["search-done"].exists)
    let searchLibraryBeforeMenu = try XCTUnwrap(library.value as? String)
    media.tap()
    XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
    XCTAssertTrue(selectedMusic.isSelected)
    XCTAssertFalse(app.buttons["Done"].exists)
    selectedMusic.tap()
    XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(field.isHittable)
    XCTAssertEqual(field.value as? String, "Mira Sol")
    XCTAssertEqual(library.value as? String, searchLibraryBeforeMenu)
    selectMusicLibrary("Music", in: app)
    XCTAssertEqual(field.value as? String, "Mira Sol")
    dismissSearchKeyboard(app)
    XCTAssertTrue(tabs.buttons["Library"].isHittable)
    tabs.buttons["Library"].tap()
    XCTAssertTrue(tabs.buttons["Library"].isSelected)
    XCTAssertEqual(library.value as? String, "Live recordings")
    tabs.buttons["Search"].tap()
    XCTAssertEqual(library.value as? String, "Music")
    XCTAssertEqual(field.value as? String, "Mira Sol")
    assertSearchKeyboardDismissed(app)
    capture("library-hub-header-menus", app: app)
  }
  @MainActor func testVisibleLibraryTabsCompactHomeAndSingleRoot() throws {
    let app = launchFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.navigationBars.staticTexts["Dashboard"].exists)
    let heading = app.buttons["home-heading-discover"]
    let defaultHeadingHeight = heading.frame.height
    XCTAssertEqual(defaultHeadingHeight, 44, accuracy: 1)
    let library = app.buttons["music-library-picker"]
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "music-library-picker").firstMatch.exists
    )
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertGreaterThanOrEqual(library.frame.height, 44)
    loadPausedFixtureAlbum(app)
    let currentTitle = app.staticTexts["mini-title"].label
    capture("home-compact", app: app)
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertTrue(heading.waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["home-heading-favorites"].waitForExistence(timeout: 3))
    XCTAssertTrue(heading.isHittable)
    XCTAssertFalse(app.staticTexts["Recently added"].exists)
    capture("home-live-root", app: app)
    openSearch(app)
    XCTAssertTrue(app.textFields["global-search-field"].firstMatch.waitForExistence(timeout: 3))
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertFalse(app.navigationBars.staticTexts["Search music"].exists)
    dismissSearchKeyboard(app)
    app.tabBars.buttons["Home"].tap()
    selectMusicLibrary("Music", in: app)
    selectMusicLibrary("Live recordings", in: app)
    selectMusicLibrary("Music", in: app)
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    app.tabBars.buttons["Library"].tap()
    XCTAssertEqual(app.buttons["media-picker"].value as? String, "Music")
    let albums = app.buttons["music-category-Albums"]
    let songs = app.buttons["music-category-Songs"]
    XCTAssertTrue(albums.isSelected)
    XCTAssertGreaterThanOrEqual(songs.frame.height, 44)
    let before = songs.frame
    let fullyVisible = before.maxX < app.buttons["music-favorites"].frame.minX
    songs.tap()
    XCTAssertTrue(songs.isSelected)
    if fullyVisible { XCTAssertEqual(songs.frame.midX, before.midX, accuracy: 1) }
    XCTAssertFalse(albums.isSelected)
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    albums.tap()
    XCTAssertTrue(albums.isSelected)
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", "--single-library"]
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["music-library-picker"].exists)
    capture("home-single-root", app: app)
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--single-library", "--large-text", "--appearance-dark",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    XCTAssertGreaterThanOrEqual(heading.frame.height, defaultHeadingHeight)
    XCTAssertLessThanOrEqual(heading.frame.maxY, app.scrollViews["home-rail-discover"].frame.minY)
    capture("home-accessibility-growth", app: app)
    app.tabBars.buttons["Library"].tap()
    let categoryStrip = app.descendants(matching: .any).matching(
      identifier: "music-category-tabs"
    ).firstMatch
    XCTAssertTrue(categoryStrip.waitForExistence(timeout: 3))
    let largeSongs = app.buttons["music-category-Songs"]
    if !largeSongs.isHittable { categoryStrip.swipeLeft() }
    XCTAssertTrue(largeSongs.isHittable)
    XCTAssertGreaterThanOrEqual(largeSongs.frame.height, 44)
    largeSongs.tap()
    XCTAssertTrue(largeSongs.isSelected)
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    capture("music-categories-accessibility", app: app)
  }

  @MainActor private func openUnfilteredSearch(_ app: XCUIApplication) {
    openSearch(app)
    let allResults = app.buttons["search-filter-All"]
    XCTAssertTrue(allResults.waitForExistence(timeout: 5))
    XCTAssertTrue(allResults.isSelected)
  }

  @MainActor func testMusicBrowseLayoutsSortFilterAndRetention() throws {
    continueAfterFailure = false
    let app = launchFixture()
    loadPausedFixtureAlbum(app)
    let mini = app.buttons["mini-toggle"]
    let playing = app.staticTexts["mini-title"].label
    let music = app.tabBars.buttons["Library"]
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    let layout = app.buttons["music-layout"]
    let filters = app.buttons["music-sort-filter"]
    let category = app.buttons["music-category-Albums"]
    XCTAssertEqual(layout.frame.midY, filters.frame.midY, accuracy: 2)
    XCTAssertEqual(filters.frame.midY, category.frame.midY, accuracy: 2)
    XCTAssertGreaterThanOrEqual(filters.frame.height, 44)
    let collection = app.collectionViews["music-collection"]
    XCTAssertLessThan(collection.frame.minY, category.frame.minY)
    XCTAssertGreaterThan(collection.frame.maxY, music.frame.minY)
    XCTAssertGreaterThanOrEqual(
      app.buttons["Open The quiet hours"].frame.minY, filters.frame.maxY - 1)
    capture("music-browse-album-grid", app: app, screen: true)
    chooseBrowseLayout(app, "List")
    XCTAssertGreaterThanOrEqual(app.buttons["Open The quiet hours"].frame.height, 44)
    capture("music-browse-album-list", app: app, screen: true)
    chooseBrowseLayout(app, "Grid")
    XCTAssertFalse(app.buttons["browse-layout-Compact"].exists)
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(app.buttons["browse-sort-album"].exists)
    XCTAssertFalse(app.buttons["browse-years-all"].exists)
    XCTAssertFalse(app.buttons["browse-favorites-only"].exists)
    capture("music-browse-sort-filter-sheet", app: app, screen: true)
    app.buttons["browse-sort-year"].tap()
    let summary = app.buttons["music-sort-summary"]
    XCTAssertTrue(summary.waitForExistence(timeout: 5))
    XCTAssertEqual(summary.value as? String, "Newest year")
    XCTAssertFalse(filters.isSelected)
    let heart = app.buttons["music-favorites"]
    XCTAssertEqual(heart.frame.midY, filters.frame.midY, accuracy: 2)
    XCTAssertGreaterThanOrEqual(heart.frame.height, 44)
    heart.tap()
    XCTAssertTrue(heart.isSelected)
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    app.tabBars.buttons["Home"].tap()
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    heart.tap()
    XCTAssertEqual(summary.value as? String, "Newest year", "Removing a filter keeps the order")
    summary.tap()
    XCTAssertTrue(app.buttons["browse-sort-year"].isSelected)
    app.buttons["browse-sort-title"].tap()
    XCTAssertTrue(summary.waitForNonExistence(timeout: 4))
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertEqual(mini.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, playing)
    app.buttons["music-category-Artists"].tap()
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].waitForExistence(timeout: 5))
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
    XCTAssertTrue(artist.waitForExistence(timeout: 5))
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "North Window")
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    chooseBrowseLayout(app, "List")
    XCTAssertTrue(heart.isSelected)
    heart.tap()
    XCTAssertFalse(heart.isSelected)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.buttons["music-category-Artists"].isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    app.buttons["music-category-Songs"].tap()
    XCTAssertTrue(app.buttons["song-fixture-track-0"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    chooseBrowseLayout(app, "Grid")
    XCTAssertGreaterThanOrEqual(app.buttons["song-fixture-track-0"].frame.height, 44)
    capture("music-browse-song-grid", app: app, screen: true)
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(app.buttons["browse-sort-year"].exists)
    app.buttons["browse-sort-album"].tap()
    XCTAssertEqual(summary.value as? String, "Album A–Z")
    heart.tap()
    XCTAssertTrue(app.buttons["song-fixture-album-1-track-0"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["song-fixture-track-0"].exists)
    openUnfilteredSearch(app)
    dismissSearchKeyboard(app)
    music.tap()
    XCTAssertTrue(app.buttons["music-category-Songs"].isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    XCTAssertEqual(app.buttons["music-library-picker"].value as? String, "Music")
    XCTAssertEqual(app.staticTexts["mini-title"].label, playing)
    XCTAssertEqual(mini.label, "Play")
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--single-library", "--appearance-dark", "--large-text",
    ]
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    XCTAssertTrue(heart.isSelected)
    heart.tap()
    XCTAssertFalse(heart.isSelected)
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["music-library-picker"].exists)
    let categoryStrip = app.descendants(matching: .any).matching(identifier: "music-category-tabs")
      .firstMatch
    XCTAssertTrue(categoryStrip.isHittable)
    let artistCategory = app.buttons["music-category-Artists"]
    if !artistCategory.isHittable { categoryStrip.swipeLeft() }
    XCTAssertGreaterThanOrEqual(artistCategory.frame.height, 44)
    XCTAssertEqual(artistCategory.frame.midY, app.buttons["music-layout"].frame.midY, accuracy: 2)
    artistCategory.tap()
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].waitForExistence(timeout: 5))
    let albumCategory = app.buttons["music-category-Albums"]
    if !albumCategory.isHittable { categoryStrip.swipeRight() }
    albumCategory.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    capture("music-browse-grid-dark-large", app: app, screen: true)
    chooseBrowseLayout(app, "List")
    XCTAssertGreaterThanOrEqual(app.buttons["Open The quiet hours"].frame.height, 44)
    capture("music-browse-dark-large", app: app, screen: true)
    app.terminate()
    app.launchArguments = heldLibraryArguments
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    app.buttons["music-category-Artists"].tap()
    let loading = app.descendants(matching: .any).matching(identifier: "music-loading").firstMatch
    XCTAssertTrue(loading.waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Loading artists…"].exists)
    capture("music-browse-reserved-skeleton", app: app, screen: true)
    releaseListing(loading)
    XCTAssertTrue(app.buttons["artist-fixture-artist-0"].waitForExistence(timeout: 8))
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", "--catalog-error"]
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 5))
    XCTAssertGreaterThanOrEqual(app.buttons["Retry"].firstMatch.frame.height, 44)
    capture("music-browse-retry", app: app, screen: true)
  }
  @MainActor func testReleaseYearsSharedRangeAllAndArtistExclusion() throws {
    continueAfterFailure = false
    let app = launchFixture()
    let music = app.tabBars.buttons["Library"]
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    let heart = app.buttons["music-favorites"]
    if heart.isSelected { heart.tap() }
    app.buttons["music-sort-filter"].tap()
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
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].exists)
    app.buttons["music-sort-filter"].tap()
    showYearChoices(app)
    if !decade.isHittable { sheet.swipeUp() }
    decade.tap()
    XCTAssertTrue(decade.isSelected)
    XCTAssertTrue(year.waitForExistence(timeout: 4))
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
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertFalse(
      app.buttons["Open After the last train"].exists, "Numeric ranges exclude undated")
    XCTAssertFalse(app.buttons["Open A field guide to distant weather"].exists)
    app.buttons["music-category-Artists"].tap()
    let artist = app.buttons["artist-fixture-artist-0"]
    XCTAssertTrue(artist.waitForExistence(timeout: 5))
    app.buttons["music-sort-filter"].tap()
    XCTAssertFalse(
      app.descendants(matching: .any).matching(identifier: "browse-release-years").firstMatch.exists
    )
    XCTAssertFalse(decade.exists)
    app.buttons["close-browse-sheet"].tap()
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    app.buttons["music-sort-filter"].tap()
    showYearChoices(app)
    XCTAssertEqual(caption.label, "1998")
    app.buttons["close-browse-sheet"].tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.buttons["music-category-Songs"].tap()
    XCTAssertTrue(app.buttons["song-fixture-track-0"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["song-fixture-album-1-track-0"].exists)
    app.terminate()
    app.launchArguments = [
      "--fixture", "--muted", "--appearance-dark", "--large-text", "--fixture-rtl",
    ]
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    app.buttons["music-sort-filter"].tap()
    showYearChoices(app)
    XCTAssertEqual(caption.label, "1998")
    XCTAssertTrue(sheet.frame.contains(all.frame))
    XCTAssertFalse(all.isSelected)
    let latest = app.buttons["browse-years-decade-2020"]
    XCTAssertGreaterThan(all.frame.midX, latest.frame.midX)
    XCTAssertGreaterThanOrEqual(latest.frame.height, 44)
    capture("music-release-years-dark-large-rtl", app: app, screen: true)
    all.tap()
    XCTAssertTrue(all.isSelected)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    openUnfilteredSearch(app)
    XCTAssertTrue(app.staticTexts["Search your music"].exists)
    dismissSearchKeyboard(app)
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", "--single-library"]
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    showYearChoices(app)
    all.tap()
    XCTAssertTrue(app.buttons["browse-years-decade-1700"].exists)
    XCTAssertTrue(app.buttons["browse-years-decade-2020"].exists)
    XCTAssertFalse(app.buttons["browse-years-decade-1800"].exists)
    app.buttons["browse-years-from"].tap()
    replaceYear(app, id: "year-editor-from", value: "0")
    XCTAssertFalse(app.buttons["year-editor-done"].isEnabled)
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
    XCTAssertTrue(widen.waitForExistence(timeout: 5))
    widen.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    app.buttons["music-sort-filter"].tap()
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
    XCTAssertTrue(app.buttons["Open Soft geometry · Volume 16"].waitForExistence(timeout: 5))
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
    XCTAssertTrue(order.waitForExistence(timeout: 5))
    heart.tap()
    XCTAssertTrue(heart.isSelected)
    reset.tap()
    XCTAssertTrue(chip.waitForNonExistence(timeout: 4))
    XCTAssertFalse(reset.exists)
    XCTAssertFalse(order.exists)
    XCTAssertFalse(heart.isSelected)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
  }
}
