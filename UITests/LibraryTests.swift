import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func chooseBrowseLayout(_ app: XCUIApplication, _ value: String) {
    let trigger = app.buttons["music-layout"]
    XCTAssertTrue(trigger.isHittable)
    let height = (trigger.frame.height * 1_000_000).rounded() / 1_000_000
    XCTAssertGreaterThanOrEqual(height, 44)
    if trigger.value as? String != value {
      let menu = trigger.label == "Library view"
      trigger.tap()
      if menu { app.buttons[value].tap() }
    }
    XCTAssertEqual(trigger.value as? String, value)
    XCTAssertFalse(
      app.scrollViews["music-browse-sheet"].exists, "Changing layout preserves the Library surface")
  }
  @MainActor private func replaceYear(_ app: XCUIApplication, id: String, value: String) {
    let field = app.textFields[id]
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    field.tap()
    let previous = field.value as? String ?? ""
    field.typeText(
      String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count) + value)
    XCTAssertEqual(field.value as? String, value)
  }
  @MainActor private func showYearRail(_ app: XCUIApplication) {
    let sheet = app.scrollViews["music-browse-sheet"]
    let all = app.buttons["browse-years-all"]
    for _ in 0..<3 {
      if all.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    XCTAssertTrue(all.isHittable)
  }

  @MainActor func testLibraryHubHeaderMenusAndIndependentScopes() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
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
    let selectedMusic = app.buttons["media-Music"]
    XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
    XCTAssertTrue(selectedMusic.isSelected)
    XCTAssertFalse(app.buttons["Done"].exists, "Menus have no Done footer")
    for title in ["Movies", "Photos", "Books", "Games"] {
      XCTAssertTrue(app.buttons["media-" + title].isEnabled)
    }
    selectedMusic.tap()
    XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
    library.tap()
    XCTAssertTrue(app.buttons["music-library-fixture-music"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["music-library-fixture-music"].isSelected)
    XCTAssertFalse(app.buttons["Done"].exists)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
    XCTAssertTrue(app.buttons["music-library-fixture-music"].waitForNonExistence(timeout: 3))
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
    selectMusicLibrary(app, id: "fixture-concerts")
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
    selectMusicLibrary(app, id: "fixture-music")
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
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.navigationBars.staticTexts["Dashboard"].exists)
    let heading = app.staticTexts["Discover"]
    let defaultHeadingHeight = heading.frame.height
    XCTAssertLessThanOrEqual(defaultHeadingHeight, 24)
    let library = app.buttons["music-library-picker"]
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "music-library-picker").firstMatch.exists
    )
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertGreaterThanOrEqual(library.frame.height, 44)
    app.buttons["Play The quiet hours"].tap()
    XCTAssertTrue(app.buttons["mini-toggle"].waitForExistence(timeout: 5))
    if app.buttons["mini-toggle"].label == "Pause" { app.buttons["mini-toggle"].tap() }
    let currentTitle = app.staticTexts["mini-title"].label
    capture("home-compact", app: app)
    selectMusicLibrary(app, id: "fixture-concerts")
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    for title in ["Discover", "Favorites"] {
      XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 3))
    }
    XCTAssertTrue(app.staticTexts["Discover"].isHittable)
    XCTAssertFalse(app.staticTexts["Recently added"].exists)
    capture("home-live-root", app: app)
    openSearch(app)
    XCTAssertTrue(app.textFields["global-search-field"].firstMatch.waitForExistence(timeout: 3))
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertFalse(app.navigationBars.staticTexts["Search music"].exists)
    dismissSearchKeyboard(app)
    app.tabBars.buttons["Home"].tap()
    selectMusicLibrary(app, id: "fixture-music")
    selectMusicLibrary(app, id: "fixture-concerts")
    selectMusicLibrary(app, id: "fixture-music")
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
    songs.tap()
    XCTAssertTrue(songs.isSelected)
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
    XCTAssertGreaterThan(app.staticTexts["Discover"].frame.height, defaultHeadingHeight * 1.5)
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

  @MainActor func testMusicBrowseLayoutsSortFilterAndRetention() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    XCTAssertTrue(app.buttons["Play The quiet hours"].waitForExistence(timeout: 8))
    app.buttons["Play The quiet hours"].tap()
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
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
    app.buttons["browse-sort-year"].tap()
    XCTAssertTrue(app.buttons["browse-sort-year"].isSelected)
    app.buttons["browse-favorites-only"].tap()
    XCTAssertTrue(app.buttons["browse-favorites-only"].isSelected)
    capture("music-browse-sort-filter-sheet", app: app, screen: true)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    app.tabBars.buttons["Home"].tap()
    music.tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    app.buttons["music-sort-filter"].tap()
    let reset = app.buttons["browse-options-reset"]
    let options = app.scrollViews["music-browse-sheet"]
    for _ in 0..<3 {
      if reset.isHittable { break }
      options.swipeUp()
    }
    XCTAssertTrue(reset.isHittable)
    reset.tap()
    app.buttons["close-browse-sheet"].tap()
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
    app.buttons["browse-favorites-only"].tap()
    app.buttons["close-browse-sheet"].tap()
    let artist = app.buttons["artist-fixture-artist-0"]
    XCTAssertTrue(artist.waitForExistence(timeout: 5))
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "North Window")
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "Grid")
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    XCTAssertTrue(app.buttons["browse-favorites-only"].isSelected)
    app.buttons["browse-favorites-all"].tap()
    app.buttons["close-browse-sheet"].tap()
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
    app.buttons["browse-favorites-only"].tap()
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["song-fixture-album-1-track-0"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["song-fixture-track-0"].exists)
    app.tabBars.buttons["Search"].tap()
    XCTAssertTrue(app.buttons["search-filter-All"].isSelected)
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
    app.buttons["music-sort-filter"].tap()
    XCTAssertTrue(app.buttons["browse-favorites-only"].isSelected)
    app.buttons["browse-favorites-all"].tap()
    app.buttons["close-browse-sheet"].tap()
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
    app.launchArguments = ["--fixture", "--muted", "--slow-catalog"]
    app.launch()
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    app.buttons["music-category-Artists"].tap()
    XCTAssertTrue(
      app.descendants(matching: .any).matching(identifier: "music-loading").firstMatch
        .waitForExistence(timeout: 3))
    XCTAssertFalse(app.staticTexts["Loading artists…"].exists)
    capture("music-browse-reserved-skeleton", app: app, screen: true)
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
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    let music = app.tabBars.buttons["Library"]
    XCTAssertTrue(music.waitForExistence(timeout: 8))
    music.tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    app.buttons["browse-sort-title"].tap()
    app.buttons["browse-favorites-all"].tap()
    let sheet = app.scrollViews["music-browse-sheet"]
    let all = app.buttons["browse-years-all"]
    for _ in 0..<3 {
      if all.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    XCTAssertTrue(all.isHittable)
    all.tap()
    XCTAssertTrue(all.isSelected)
    let lower = app.descendants(matching: .any).matching(identifier: "browse-years-lower")
      .firstMatch
    let upper = app.descendants(matching: .any).matching(identifier: "browse-years-upper")
      .firstMatch
    XCTAssertTrue(lower.waitForExistence(timeout: 5))
    XCTAssertEqual(lower.value as? String, "1951")
    XCTAssertEqual(upper.value as? String, "2025")
    XCTAssertGreaterThanOrEqual(lower.frame.height, 44)
    XCTAssertGreaterThanOrEqual(upper.frame.width, 44)
    XCTAssertGreaterThanOrEqual(all.frame.height, 44)
    XCTAssertEqual(all.frame.midY, lower.frame.midY, accuracy: 2)
    XCTAssertEqual(lower.frame.midY, upper.frame.midY, accuracy: 2)
    XCTAssertLessThan(all.frame.midX, lower.frame.midX)
    XCTAssertLessThan(lower.frame.midX, upper.frame.midX)
    let feedback = app.switches["browse-selection-feedback"]
    for _ in 0..<2 {
      if feedback.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertEqual(feedback.value as? String, "1")
    feedback.tap()
    XCTAssertEqual(feedback.value as? String, "0")
    capture("music-release-years-all", app: app, screen: true)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].exists)
    app.buttons["music-sort-filter"].tap()
    for _ in 0..<3 {
      if lower.isHittable && upper.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(lower.isHittable && upper.isHittable)
    let origin = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let railWidth = upper.frame.midX - lower.frame.midX
    let shift = railWidth * 47 / 74
    origin.press(forDuration: 0.1, thenDragTo: origin.withOffset(CGVector(dx: shift, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "2025")
    XCTAssertFalse(all.isSelected)
    XCTAssertEqual(app.staticTexts["browse-years-caption"].label, "1998–2025")
    let upperStart = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    upperStart.press(
      forDuration: 0.1, thenDragTo: upperStart.withOffset(CGVector(dx: -railWidth * 26 / 74, dy: 0))
    )
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "1999")
    let inwardUpper = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    inwardUpper.press(
      forDuration: 0.1, thenDragTo: inwardUpper.withOffset(CGVector(dx: -railWidth / 74, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "1998")
    let earlier = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    earlier.press(
      forDuration: 0.1, thenDragTo: earlier.withOffset(CGVector(dx: -railWidth * 47 / 74, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1951")
    XCTAssertEqual(upper.value as? String, "1998")
    let recollapse = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    recollapse.press(
      forDuration: 0.1, thenDragTo: recollapse.withOffset(CGVector(dx: railWidth * 46 / 74, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1997")
    XCTAssertEqual(upper.value as? String, "1998")
    let inwardLower = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    inwardLower.press(
      forDuration: 0.1, thenDragTo: inwardLower.withOffset(CGVector(dx: railWidth / 74, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "1998")
    let later = upper.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    later.press(
      forDuration: 0.1, thenDragTo: later.withOffset(CGVector(dx: railWidth * 27 / 74, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "2025")
    capture("music-release-years-range", app: app, screen: true)
    for _ in 0..<3 {
      if app.buttons["browse-favorites-only"].isHittable { break }
      sheet.swipeDown()
    }
    XCTAssertTrue(app.buttons["browse-favorites-only"].isHittable)
    app.buttons["browse-favorites-only"].tap()
    XCTAssertEqual(lower.value as? String, "1998", "Favorites must not shrink library bounds")
    XCTAssertEqual(upper.value as? String, "2025")
    app.buttons["browse-favorites-all"].tap()
    app.buttons["close-browse-sheet"].tap()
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
    XCTAssertFalse(lower.exists)
    app.buttons["close-browse-sheet"].tap()
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    revealInBrowse(app.buttons["artist-all-albums"], app: app)
    app.buttons["artist-all-albums"].tap()
    app.buttons["music-sort-filter"].tap()
    for _ in 0..<3 {
      if lower.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(lower.waitForExistence(timeout: 5))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "2025")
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
    for _ in 0..<3 {
      if lower.isHittable && upper.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(lower.waitForExistence(timeout: 5))
    XCTAssertEqual(lower.value as? String, "1998")
    XCTAssertEqual(upper.value as? String, "2025")
    XCTAssertFalse(all.isSelected)
    XCTAssertEqual(feedback.value as? String, "0")
    XCTAssertTrue(sheet.frame.contains(all.frame))
    XCTAssertTrue(sheet.frame.contains(lower.frame))
    XCTAssertTrue(sheet.frame.contains(upper.frame))
    XCTAssertEqual(all.frame.midY, lower.frame.midY, accuracy: 2)
    XCTAssertEqual(lower.frame.midY, upper.frame.midY, accuracy: 2)
    XCTAssertGreaterThan(all.frame.midX, lower.frame.midX)
    XCTAssertGreaterThan(
      lower.frame.midX, upper.frame.midX, "The actual RTL rail must be mirrored within bounds")
    all.tap()
    XCTAssertEqual(lower.value as? String, "1951")
    XCTAssertEqual(upper.value as? String, "2025")
    let rtlOrigin = lower.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let rtlShift = (upper.frame.midX - lower.frame.midX) * 47 / 74
    XCTAssertLessThan(rtlShift, 0)
    rtlOrigin.press(
      forDuration: 0.1, thenDragTo: rtlOrigin.withOffset(CGVector(dx: rtlShift, dy: 0)))
    XCTAssertEqual(lower.value as? String, "1998", "Physical left increases the lower year in RTL")
    XCTAssertEqual(upper.value as? String, "2025")
    XCTAssertFalse(all.isSelected)
    capture("music-release-years-dark-large-rtl", app: app, screen: true)
    all.tap()
    XCTAssertTrue(all.isSelected)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    app.tabBars.buttons["Search"].tap()
    XCTAssertTrue(app.buttons["search-filter-All"].isSelected)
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
    showYearRail(app)
    all.tap()
    XCTAssertEqual(lower.value as? String, "1700")
    XCTAssertEqual(upper.value as? String, "2026")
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
    XCTAssertTrue(app.staticTexts["No albums yet"].waitForExistence(timeout: 5))
    app.buttons["music-sort-filter"].tap()
    showYearRail(app)
    app.buttons["browse-years-to"].tap()
    XCTAssertTrue(app.buttons["year-editor-keyboard"].waitForExistence(timeout: 3))
    app.buttons["year-editor-keyboard"].tap()
    app.buttons["year-editor-decade"].tap()
    XCTAssertFalse(app.buttons["1800–1809"].exists, "No invented empty-decade choices")
    XCTAssertTrue(app.buttons["2020–2029"].exists)
    app.buttons["1700–1709"].tap()
    app.buttons["year-editor-done"].tap()
    XCTAssertEqual(app.staticTexts["browse-years-caption"].label, "1700–1709")
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open Soft geometry · Volume 16"].waitForExistence(timeout: 5))
    app.buttons["music-sort-filter"].tap()
    showYearRail(app)
    XCTAssertEqual(feedback.value as? String, "0")
    for _ in 0..<2 {
      if feedback.isHittable { break }
      sheet.swipeUp()
    }
    feedback.tap()
    XCTAssertEqual(feedback.value as? String, "1")
    capture("music-release-years-wide-exact", app: app, screen: true)
    all.tap()
    XCTAssertTrue(all.isSelected)
    app.buttons["close-browse-sheet"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
  }
}
