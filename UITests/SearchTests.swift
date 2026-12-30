import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor private func assertSearchToolbar(
    _ surface: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let account = app.buttons["Accounts"].frame
    let downloads = app.buttons["music-downloads"].frame
    let bounds = surface.frame
    XCTAssertEqual(bounds.midY, account.midY, accuracy: 2, file: file, line: line)
    XCTAssertEqual(bounds.midY, downloads.midY, accuracy: 2, file: file, line: line)
    XCTAssertGreaterThanOrEqual(bounds.minX, account.maxX - 1, file: file, line: line)
    XCTAssertLessThanOrEqual(bounds.maxX, downloads.minX + 1, file: file, line: line)
    let all = app.buttons["search-filter-All"]
    XCTAssertTrue(all.isHittable, file: file, line: line)
    XCTAssertGreaterThanOrEqual(all.frame.minY, bounds.maxY - 1, file: file, line: line)
  }

  @MainActor func searchKeyboard(_ app: XCUIApplication, wait: Bool = false) -> XCUIElement {
    let system = app.keyboards.firstMatch
    if system.exists { return system }
    let switchKey = app.buttons["Next keyboard"].firstMatch
    if !switchKey.exists {
      if !wait || system.waitForExistence(timeout: 3) { return system }
    }
    let top = app.frame.minY
    return app.otherElements.containing(.button, identifier: "Next keyboard").allElementsBoundByIndex
      .filter { $0.frame.minY > top }.min { $0.frame.minY < $1.frame.minY } ?? system
  }
  @MainActor func dismissSearchKeyboard(
    _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    if searchKeyboard(app).exists {
      app.textFields["global-search-field"].firstMatch.typeText("\n")
    }
    assertSearchKeyboardDismissed(app, file: file, line: line)
  }
  @MainActor func assertSearchKeyboardDismissed(
    _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let switchKey = app.buttons["Next keyboard"].firstMatch
    let keyboard = app.keyboards.firstMatch
    let dismissed = NSPredicate { _, _ in
      MainActor.assumeIsolated { !keyboard.exists && !switchKey.exists }
    }
    if dismissed.evaluate(with: nil) { return }
    let gone = XCTNSPredicateExpectation(predicate: dismissed, object: nil)
    XCTAssertTrue(XCTWaiter.wait(for: [gone], timeout: 6) == .completed,
      "Search keyboard remained visible", file: file, line: line)
  }
  @MainActor func tapVisibleSearchGap(
    _ app: XCUIApplication, anchor: XCUIElement, trailing: Bool = false
  ) {
    let collection = app.scrollViews["music-collection"]
    let keyboard = searchKeyboard(app, wait: true)
    let field = app.textFields["global-search-field"].firstMatch
    let controls = app.otherElements["search-browse-controls"].firstMatch
    func usable(_ rect: CGRect) -> Bool {
      [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite)
        && !rect.isEmpty && !rect.isNull
    }
    guard collection.exists, keyboard.exists, field.exists, controls.exists,
      anchor.exists, anchor.isHittable
    else {
      XCTFail("The current Search viewport, keyboard, input and semantic anchor must exist")
      return
    }
    let appFrame = app.frame
    let collectionFrame = collection.frame
    let keyboardFrame = keyboard.frame
    let fieldFrame = field.frame
    let controlsFrame = controls.frame
    let anchorFrame = anchor.frame
    guard
      [appFrame, collectionFrame, keyboardFrame, fieldFrame, controlsFrame, anchorFrame]
        .allSatisfy(usable)
    else {
      XCTFail("Search gap geometry must be finite and nonempty")
      return
    }
    let intersection = collectionFrame.intersection(appFrame)
    let top = max(intersection.minY, controlsFrame.maxY)
    let bottom = min(intersection.maxY, keyboardFrame.minY)
    let visible = CGRect(
      x: intersection.minX, y: top, width: intersection.width, height: bottom - top)
    let left = trailing ? max(visible.minX, anchorFrame.maxX) : visible.minX
    let gapTop =
      trailing ? max(visible.minY, anchorFrame.minY) : max(visible.minY, anchorFrame.maxY)
    let gapBottom = trailing ? min(visible.maxY, anchorFrame.maxY) : visible.maxY
    let gap = CGRect(x: left, y: gapTop, width: visible.maxX - left, height: gapBottom - gapTop)
    guard usable(visible), visible.intersects(anchorFrame), usable(gap), gap.width > 2,
      gap.height > 2
    else {
      XCTFail("A positive visible nonpressable Search gap must be available")
      return
    }
    let point = CGPoint(x: gap.midX, y: gap.midY)
    let clear = app.buttons["Clear search"]
    guard visible.contains(point), !keyboardFrame.contains(point), !fieldFrame.contains(point),
      !controlsFrame.contains(point), !anchorFrame.contains(point),
      !clear.exists || !clear.frame.contains(point)
    else {
      XCTFail("The blank target must exclude the keyboard, input, clear and known controls")
      return
    }
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: point.x - appFrame.minX, dy: point.y - appFrame.minY)
    ).tap()
  }

  @MainActor func testLibraryAndSearchKeepFirstRowsVisibleAndShowPlaylistCovers() throws {
    let app = launchPlaybackFixture()
    let library = app.browseTabButtons["Library"]
    library.tap()
    let sections = ["Albums", "Artists", "Songs", "Playlists"].map {
      app.buttons["music-category-" + $0]
    }
    let playlists = sections[3]
    XCTAssertTrue(playlists.waitForExistence(timeout: 8))
    for section in sections {
      XCTAssertTrue(section.isHittable)
      XCTAssertGreaterThanOrEqual(section.frame.height, 44)
    }
    for (left, right) in zip(sections, sections.dropFirst()) {
      XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX + 1)
    }
    let filter = app.buttons["music-sort-filter"]
    XCTAssertTrue(filter.exists)
    let collection = app.collectionViews["music-collection"]
    for layout in ["Grid", "List"] {
      chooseBrowseLayout(app, layout)
      for category in ["Albums", "Artists", "Songs"] {
        let tab = app.buttons["music-category-" + category]
        if !tab.isSelected { tab.tap() }
        let predicate: NSPredicate
        switch category {
        case "Albums": predicate = NSPredicate(format: "label BEGINSWITH %@", "Open ")
        case "Artists": predicate = NSPredicate(format: "identifier BEGINSWITH %@", "artist-")
        default: predicate = songPlayButton
        }
        let first = collection.buttons.matching(predicate).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), category + " " + layout)
        XCTAssertTrue(first.isHittable)
        XCTAssertLessThan(
          collection.frame.minY, playlists.frame.midY,
          "The scroll view must extend beneath Library controls: "
            + String(describing: collection.frame))
        XCTAssertGreaterThanOrEqual(first.frame.minY, playlists.frame.maxY - 1)
      }
    }
    capture("library-categories-at-rest", app: app, screen: true)
    let searchTab = app.browseTabButtons["Search"]
    searchTab.tap()
    let searchControls = app.descendants(matching: .any)["search-browse-controls"].firstMatch
    let results = app.scrollViews["music-collection"]
    XCTAssertTrue(results.waitForExistence(timeout: 5))
    XCTAssertTrue(searchControls.exists)
    assertSearchToolbar(app.otherElements["music-search-surface"].firstMatch, in: app)
    XCTAssertTrue(app.buttons["search-filter-All"].isSelected)
    XCTAssertEqual(results.frame.minY, app.frame.minY, accuracy: 1)
    XCTAssertEqual(results.frame.maxY, app.frame.maxY, accuracy: 1)
    XCTAssertGreaterThanOrEqual(
      app.staticTexts["Search your music"].frame.minY, searchControls.frame.maxY - 1)
    try assertContinuousBrowseCanvas(app, controls: searchControls, viewport: results)
    library.tap()
    chooseBrowseLayout(app, "Grid")
    playlists.tap()
    XCTAssertTrue(playlists.isSelected)
    XCTAssertFalse(filter.exists)
    XCTAssertTrue(library.isSelected)
    let morning = app.descendants(matching: .any)["playlist-fixture-playlist-morning"].firstMatch
    XCTAssertTrue(morning.waitForExistence(timeout: 5))
    let playlistScroll = app.scrollViews["playlist-collection"]
    XCTAssertLessThan(playlistScroll.frame.minY, playlists.frame.midY)
    XCTAssertGreaterThanOrEqual(morning.frame.minY, playlists.frame.maxY - 1)
    XCTAssertLessThan(morning.frame.minY - playlists.frame.maxY, 40)
    XCTAssertEqual(morning.label, "Morning rotation")
    XCTAssertEqual(morning.value as? String, "3 songs")
    let deadline = Date().addingTimeInterval(6)
    var hasArtwork = showsFixturePlaylistArtwork(morning)
    while !hasArtwork && Date() < deadline { hasArtwork = showsFixturePlaylistArtwork(morning) }
    XCTAssertTrue(hasArtwork, "The playlist card should display its square cover")
    chooseBrowseLayout(app, "List")
    XCTAssertTrue(morning.isHittable)
    XCTAssertGreaterThan(morning.frame.width, morning.frame.height * 2)
  }

  @MainActor func browseRows(_ results: XCUIElement) throws
    -> [(label: String, id: String, frame: CGRect)]
  {
    func rows(in node: any XCUIElementSnapshot) -> [(String, String, CGRect)] {
      if node.elementType == .button,
        node.label.hasPrefix("Open ")
          || node.identifier.hasPrefix("artist-highlight-")
          || node.identifier.hasPrefix("playlist-track-")
          || (node.identifier.hasPrefix("song-") && !node.identifier.hasPrefix("song-actions-"))
      {
        return [(node.label, node.identifier, node.frame)]
      }
      return node.children.flatMap { rows(in: $0) }
    }
    return rows(in: try results.snapshot())
  }

  @MainActor func testSearchGlassReturnsToMixedAndFilteredResults() throws {
    let app = launchPlaybackFixture()
    loadPausedFixtureAlbum(app)
    let miniToggle = app.buttons["mini-toggle"]
    openSearch(app)
    let field = app.textFields["global-search-field"]
    field.typeText("North Window\n")
    assertSearchKeyboardDismissed(app)
    let results = app.scrollViews["music-collection"]
    let controls = app.otherElements["search-browse-controls"].firstMatch
    let mini = app.buttons["Open now playing"]
    let firstArtist = results.buttons["Open artist North Window"]
    XCTAssertTrue(firstArtist.waitForExistence(timeout: 6))
    XCTAssertGreaterThanOrEqual(firstArtist.frame.minY, controls.frame.maxY - 1)
    XCTAssertGreaterThanOrEqual(firstArtist.frame.minX, 15)
    XCTAssertEqual(results.frame.minY, app.frame.minY, accuracy: 1)
    XCTAssertEqual(results.frame.maxY, app.frame.maxY, accuracy: 1)
    for filter in ["All", "Albums"] {
      let tab = app.buttons["search-filter-" + filter]
      if !tab.isSelected { tab.tap() }
      let upper = controls.frame.maxY
      let lower = mini.frame.minY
      let start = results.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
      let end = results.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45))
      var albums: [(label: String, id: String, frame: CGRect)] = []
      for _ in 0..<3 {
        start.press(
          forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        let rows = try browseRows(results)
        albums = rows.filter {
          $0.label.hasPrefix("Open ") && !$0.label.hasPrefix("Open artist ")
            && $0.frame.minY >= upper && $0.frame.maxY <= lower
        }
        if !albums.isEmpty { break }
      }
      let label = try XCTUnwrap(albums.first?.label)
      let selected = results.buttons[label].firstMatch
      XCTAssertTrue(selected.isHittable)
      let before = selected.frame.minY
      let rows = try browseRows(results)
      XCTAssertTrue(rows.contains { $0.frame.minY < upper && $0.frame.maxY > results.frame.minY })
      if filter == "Albums" {
        XCTAssertTrue(rows.contains { $0.frame.maxY > lower && $0.frame.minY < results.frame.maxY })
        capture("search-glass-both-edges", app: app)
      }
      selected.tap()
      let detail = app.staticTexts["album-heading"]
      XCTAssertTrue(detail.waitForExistence(timeout: 5))
      XCTAssertEqual(detail.label, String(label.dropFirst("Open ".count)))
      app.navigationBars.buttons["Back"].firstMatch.tap()
      XCTAssertTrue(selected.waitForExistence(timeout: 4))
      XCTAssertTrue(selected.isHittable)
      XCTAssertTrue(tab.isSelected)
      XCTAssertEqual(field.value as? String, "North Window")
      assertSearchKeyboardDismissed(app)
      let after = selected.frame.minY
      XCTContext.runActivity(named: "Search Back \(filter) before=\(before) after=\(after)") { _ in
      }
      XCTAssertEqual(after, before, accuracy: 3)
    }
    XCTAssertEqual(miniToggle.label, "Play")
  }

  @MainActor func testSearchKeyboardScrollingPerformance() throws {
    let app = launchPlaybackFixture()
    openSearch(app)
    app.buttons["search-filter-Songs"].tap()
    let field = app.textFields["global-search-field"]
    field.tap()
    field.typeText("First light")
    let results = app.scrollViews["music-collection"]
    XCTAssertTrue(results.buttons["song-fixture-track-0"].waitForExistence(timeout: 6))
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 4))
    let controls = app.otherElements["search-browse-controls"].firstMatch
    let top = controls.frame.maxY
    let bottom = keyboard.frame.minY
    XCTAssertGreaterThan(bottom - top, 150)
    let firstSongFrame = results.buttons["song-fixture-track-0"].frame
    let origin = app.coordinate(withNormalizedOffset: .zero)
    let x = app.frame.width * 0.45
    let start = origin.withOffset(CGVector(dx: x, dy: top + (bottom - top) * 0.72))
    let end = origin.withOffset(CGVector(dx: x, dy: top + (bottom - top) * 0.12))
    func deepestVisibleSong() throws -> Int {
      try browseRows(results).compactMap { row -> Int? in
        let prefix = "song-fixture-album-"
        guard row.id.hasPrefix(prefix), row.frame.midY >= top,
          row.frame.midY <= top + (bottom - top) * 0.85
        else { return nil }
        return row.id.dropFirst(prefix.count).split(separator: "-").first.flatMap { Int($0) }
      }.max() ?? 0
    }
    let firstPage = try deepestVisibleSong()
    capture("search-glass-keyboard", app: app, screen: true)
    let options = XCTMeasureOptions()
    options.iterationCount = 4
    options.invocationOptions = [.manuallyStart, .manuallyStop]
    measure(
      metrics: [
        XCTOSSignpostMetric.scrollingAndDecelerationMetric, XCTHitchMetric(application: app),
      ],
      options: options
    ) {
      if !keyboard.exists { field.tap() }
      XCTAssertTrue(keyboard.waitForExistence(timeout: 3))
      startMeasuring()
      start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
      stopMeasuring()
    }
    XCTAssertTrue(keyboard.exists)
    var deepest = try deepestVisibleSong()
    XCTAssertGreaterThan(
      deepest, firstPage, "Measured drags must move results with the keyboard up")
    for _ in 0..<8 {
      if deepest >= 45 { break }
      start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
      XCTAssertTrue(keyboard.exists)
      deepest = max(deepest, try deepestVisibleSong())
    }
    XCTContext.runActivity(named: "Search keyboard top=\(top) bottom=\(bottom) paged=\(deepest)") {
      _ in
    }
    XCTAssertGreaterThanOrEqual(
      deepest, 45, "The search must scroll into the second 40-result page")
    XCTAssertGreaterThanOrEqual(firstSongFrame.minY, top - 1)
    XCTAssertGreaterThanOrEqual(firstSongFrame.minX, 15)
    XCTAssertEqual(field.value as? String, "First light")
  }

  @MainActor func testMusicSearchLinksAndPersistentPlayer() throws {
    let app = launchPlaybackFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    capture("dashboard", app: app)
    let header = app.browseTabButtons["Search"]
    XCTAssertTrue(header.isHittable)
    openSearch(app)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    let songs = app.buttons["search-filter-Songs"]
    let target = try visibleFrame(songs, timeout: 4)
    XCTAssertGreaterThanOrEqual(app.buttons["search-filter-All"].frame.width, 44)
    songs.tap()
    XCTAssertTrue(songs.wait(for: \.isSelected, toEqual: true, timeout: 4))
    XCTAssertTrue(
      app.keyboards.firstMatch.waitForNonExistence(timeout: 8),
      "Selecting Songs left the search keyboard open")
    XCTAssertEqual(songs.frame.width, target.width, accuracy: 0.5)
    XCTAssertEqual(songs.frame.midX, target.midX, accuracy: 0.5)
    let search = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 3))
    tapVisible(search, in: app)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    let song = app.buttons["Play First light"].firstMatch
    var input = ""
    for letter in "Mira Sol" {
      search.typeText(String(letter))
      input.append(letter)
      XCTAssertEqual(search.value as? String, input)
      if input == "Mira" { XCTAssertTrue(song.waitForExistence(timeout: 5)) }
    }
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    let searchSurface = app.otherElements["music-search-surface"].firstMatch
    XCTAssertTrue(searchSurface.exists)
    XCTAssertGreaterThanOrEqual(searchSurface.frame.height + 1e-9, 44)
    capture("search-phone-keyboard", app: app, screen: true)
    search.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    searchSurface.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.1)).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    search.typeText("\n")
    XCTAssertTrue(song.waitForExistence(timeout: 5))
    XCTAssertEqual(song.value as? String, "Mira Sol, A field guide to distant weather")
    capture("music-search", app: app)
    song.tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["Open now playing"].value as? String, "First light, Mira Sol")
    app.buttons["Actions for First light"].firstMatch.tap()
    let albumAction = app.buttons["Go to album"]
    XCTAssertTrue(albumAction.waitForExistence(timeout: 3))
    XCTAssertTrue(albumAction.isHittable)
    albumAction.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    let artist = app.buttons["Mira Sol"].firstMatch
    XCTAssertTrue(artist.waitForExistence(timeout: 3))
    artist.tap()
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].waitForExistence(timeout: 5))
    capture("artist-discography", app: app)
    XCTAssertTrue(app.navigationBars.buttons["Back"].firstMatch.isHittable)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.textFields["global-search-field"].firstMatch.waitForExistence(timeout: 3))
    XCTAssertEqual(app.textFields["global-search-field"].firstMatch.value as? String, "Mira Sol")
    XCTAssertTrue(app.buttons["search-filter-Songs"].isSelected)
    let fieldBounds = search.frame
    app.buttons["Clear search"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Clear search"].waitForNonExistence(timeout: 2))
    XCTAssertEqual(search.frame, fieldBounds)
    search.typeText("Mira")
    XCTAssertEqual(search.value as? String, "Mira")
    app.buttons["Clear search"].tap()
    dismissSearchKeyboard(app)
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 3))
    app.browseTabButtons["Library"].tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Open now playing"].exists)
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].exists)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-more"].waitForExistence(timeout: 3))
    app.buttons["player-more"].tap()
    app.buttons["Go to album"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
  }

  @MainActor func testTabletGlobalSearchAlbumPlayer() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an actual iPad idiom")
    let app = launchFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    let home = app.buttons["Home"].firstMatch
    let searchTab = app.buttons["Search"].firstMatch
    tapControl(app.buttons["Library"].firstMatch)
    XCTAssertTrue(app.buttons["Artists"].waitForExistence(timeout: 3))
    home.tap()
    XCTAssertFalse(app.textFields["global-search-field"].exists)
    let search = app.textFields["global-search-field"].firstMatch
    XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
    let library = app.buttons["media-picker"]
    XCTAssertTrue(library.isHittable)
    XCTAssertEqual(library.label, "Media type")
    XCTAssertGreaterThanOrEqual(library.frame.width, 44)
    XCTAssertGreaterThanOrEqual(library.frame.height, 44)
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertTrue(library.value as? String == "Live recordings")
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
    selectMusicLibrary("Music", in: app)
    XCTAssertTrue(library.value as? String == "Music")
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    capture("tablet-dashboard", app: app)
    searchTab.tap()
    tapControl(search)
    search.typeText("Mira Sol")
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    let searchSurface = app.otherElements["music-search-surface"].firstMatch
    XCTAssertTrue(searchSurface.exists)
    XCTAssertGreaterThanOrEqual(searchSurface.frame.height + 1e-9, 44)
    XCTAssertLessThanOrEqual(search.frame.width, 360)
    assertSearchToolbar(searchSurface, in: app)
    capture("search-tablet-keyboard", app: app, screen: true)
    search.typeText("\n")
    XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    searchSurface.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.1)).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    search.typeText("\n")
    XCTAssertTrue(app.buttons["Songs"].firstMatch.waitForExistence(timeout: 5))
    XCTAssertEqual(app.textFields.matching(identifier: "global-search-field").count, 1)
    app.buttons["Songs"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    capture("tablet-search", app: app)
    app.buttons["Play First light"].firstMatch.tap()
    app.buttons["Actions for First light"].firstMatch.tap()
    app.buttons["Go to album"].tap()
    let reachedAlbum = app.buttons["Play album"].waitForExistence(timeout: 5)
    XCTAssertTrue(reachedAlbum)
    capture("tablet-album", app: app)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    capture("tablet-player", app: app)
    let toggle = app.buttons["player-toggle"]
    if toggle.label == "Pause" { toggle.tap() }
    let current = currentPlayerTitle(app)
    app.buttons["close-player"].tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(searchTab.isSelected)
    XCTAssertEqual(search.value as? String, "Mira Sol")
    XCTAssertTrue(app.buttons["search-filter-Songs"].isSelected)
    app.buttons["Clear search"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    dismissSearchKeyboard(app)
    home.tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }
  @MainActor func testSearchBrowsingFocusAndSelectedEntityRecents() throws {
    let app = launchPlaybackFixture()
    let tabs = app.browseTabButtons
    XCTAssertTrue(tabs["Search"].waitForExistence(timeout: 8))
    let firstStart = ProcessInfo.processInfo.systemUptime
    tabs["Search"].tap()
    let field = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(field.isHittable)
    let firstEntry = ProcessInfo.processInfo.systemUptime - firstStart
    XCTAssertTrue(app.staticTexts["Search your music"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.keyboards.firstMatch.exists, "A tab opens browsing, not forced editing")
    XCTAssertTrue(tabs["Search"].isHittable)
    tabs["Search"].tap()
    XCTAssertTrue(
      app.keyboards.firstMatch.waitForExistence(timeout: 3), "Re-tapping selected Search focuses")
    let focusedTab = tabs["Search"]
    let focusedRetapExposed =
      focusedTab.isHittable && app.frame.contains(focusedTab.frame)
      && !app.keyboards.firstMatch.frame.intersects(focusedTab.frame)
    if focusedRetapExposed { focusedTab.tap() }
    XCTAssertTrue(
      app.keyboards.firstMatch.exists,
      focusedRetapExposed
        ? "A visible focused Search re-tap does not toggle focus off"
        : "The keyboard remains; no covered native tab tap is synthesized")
    let retapCoverage = XCTAttachment(
      string: "focusedSearchRetapExposed=\(focusedRetapExposed)")
    retapCoverage.name = "search-focused-tab-exposure"
    retapCoverage.lifetime = .keepAlways
    add(retapCoverage)
    XCTAssertFalse(app.buttons["search-done"].exists, "Search has no Done control")
    app.staticTexts["Search your music"].tap()
    assertSearchKeyboardDismissed(app)
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    app.buttons["media-picker"].mediaButtonCenter.tap()
    let movies = app.buttons["collection-movies"]
    XCTAssertTrue(movies.waitForExistence(timeout: 3), "First tap opens the corner menu")
    app.buttons["media-picker"].mediaButtonCenter.tap()
    XCTAssertTrue(movies.waitForNonExistence(timeout: 3))
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(field.isHittable)
    XCTAssertEqual(field.placeholderValue, "Search music")
    XCTAssertTrue(app.staticTexts["Search your music"].exists)
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    field.typeText("\n")
    assertSearchKeyboardDismissed(app)
    let surface = app.otherElements["music-search-surface"].firstMatch
    assertSearchToolbar(surface, in: app)
    surface.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    let collection = app.scrollViews["music-collection"]
    tapVisibleSearchGap(app, anchor: app.staticTexts["Songs, albums and artists"])
    assertSearchKeyboardDismissed(app)
    field.tap()
    let typedStart = ProcessInfo.processInfo.systemUptime
    field.typeText("North Window")
    let artist = app.buttons["Open artist North Window"].firstMatch
    XCTAssertTrue(artist.waitForExistence(timeout: 5), "Live results do not require Return")
    let typedResults = ProcessInfo.processInfo.systemUptime - typedStart
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    tapVisibleSearchGap(app, anchor: artist, trailing: true)
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
    XCTAssertTrue(tabs["Search"].isHittable)
    tabs["Search"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    let media = app.buttons["media-picker"]
    let account = app.buttons["Accounts"]
    let headerLibrary = try XCTUnwrap(media.value as? String)
    let downloads = app.buttons["music-downloads"]
    let headerControls = [media, account, downloads]
    for control in headerControls {
      XCTAssertTrue(control.isHittable, "The existing controls remain exposed, not in overflow")
      XCTAssertGreaterThanOrEqual(control.frame.width + 1e-6, 44)
      XCTAssertGreaterThanOrEqual(control.frame.height + 1e-6, 44)
      XCTAssertTrue(app.frame.contains(control.frame))
    }
    XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
    XCTAssertEqual(media.frame.midY, tabs["Search"].frame.midY, accuracy: 2)
    XCTAssertLessThanOrEqual(account.frame.minX - app.frame.minX, 24)
    let headerFrames = headerControls.map(\.frame)
    let fieldBounds = surface.frame
    let leading = fieldBounds.minX - account.frame.maxX
    let trailing = downloads.frame.minX - fieldBounds.maxX
    XCTAssertGreaterThan(max(leading, trailing), 2)
    let x = leading >= trailing ? fieldBounds.minX - leading / 2 : fieldBounds.maxX + trailing / 2
    let headerPoint = CGPoint(x: x, y: account.frame.midY)
    XCTAssertTrue(app.frame.contains(headerPoint))
    XCTAssertFalse(headerFrames.contains { $0.contains(headerPoint) })
    XCTAssertFalse(fieldBounds.contains(headerPoint))
    XCTAssertFalse(field.frame.contains(headerPoint))
    XCTAssertFalse(app.keyboards.firstMatch.frame.contains(headerPoint))
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: headerPoint.x - app.frame.minX, dy: headerPoint.y - app.frame.minY)
    ).tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
    XCTAssertEqual(media.value as? String, headerLibrary)
    XCTAssertTrue(tabs["Search"].isHittable)
    tabs["Search"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    app.buttons["search-filter-Artists"].tap()
    assertSearchKeyboardDismissed(app)
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    let backStart = ProcessInfo.processInfo.systemUptime
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    let backEntry = ProcessInfo.processInfo.systemUptime - backStart
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
    let clear = app.buttons["Clear search"]
    XCTAssertGreaterThanOrEqual(clear.frame.width + 1e-6, 44)
    XCTAssertGreaterThanOrEqual(clear.frame.height + 1e-6, 44)
    clear.tap()
    XCTAssertTrue(app.staticTexts["Recent searches"].waitForExistence(timeout: 5))
    XCTAssertTrue(artist.exists)
    XCTAssertTrue(app.keyboards.firstMatch.exists, "Clear allows continued typing")
    app.buttons["search-filter-Albums"].tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertFalse(artist.exists, "The existing type filter also filters recents")
    app.buttons["search-filter-All"].tap()
    XCTAssertTrue(artist.exists)
    field.tap()
    field.typeText("North Window")
    app.buttons["search-filter-Albums"].tap()
    let album = app.buttons["Open The quiet hours"].firstMatch
    XCTAssertTrue(album.waitForExistence(timeout: 5))
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    album.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5), "First tap opens the row")
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    assertSearchKeyboardDismissed(app)
    clear.tap()
    app.buttons["search-filter-All"].tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(artist.exists)
    XCTAssertTrue(album.exists)
    field.tap()
    field.typeText("First light")
    app.buttons["search-filter-Songs"].tap()
    let song = app.buttons["Play First light"].firstMatch
    XCTAssertTrue(song.waitForExistence(timeout: 5))
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    let menu = app.buttons["Actions for First light"].firstMatch
    let menuSearchLibrary = try XCTUnwrap(app.buttons["media-picker"].value as? String)
    menu.tap()
    XCTAssertTrue(
      app.buttons["Go to album"].waitForExistence(timeout: 3), "The first tap opens the menu")
    app.buttons["Go to album"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(field.isHittable)
    XCTAssertEqual(field.value as? String, "First light")
    XCTAssertTrue(app.buttons["search-filter-Songs"].isSelected)
    XCTAssertEqual(app.buttons["media-picker"].value as? String, menuSearchLibrary)
    assertSearchKeyboardDismissed(app)
    clear.tap()
    app.buttons["search-filter-All"].tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(song.exists)
    let remove = app.buttons["remove-search-recent-fixture-artist-0"]
    XCTAssertTrue(remove.isHittable)
    XCTAssertGreaterThanOrEqual(remove.frame.height + 1e-6, 44)
    XCTAssertGreaterThanOrEqual(remove.frame.width + 1e-6, 44)
    XCTAssertFalse(app.buttons["Open now playing"].exists)
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    remove.tap()
    XCTAssertFalse(artist.exists)
    XCTAssertFalse(app.buttons["Open now playing"].exists, "Remove never invokes a row/play action")
    XCTAssertTrue(app.keyboards.firstMatch.exists, "Remove keeps its own action and editing focus")
    XCTAssertEqual(field.placeholderValue, "Search music")
    XCTAssertTrue(app.staticTexts["Recent searches"].exists)
    dismissSearchKeyboard(app)
    XCTAssertTrue(tabs["Library"].isHittable)
    tabs["Library"].tap()
    XCTAssertTrue(tabs["Library"].isSelected)
    let warmStart = ProcessInfo.processInfo.systemUptime
    XCTAssertTrue(tabs["Search"].isHittable)
    tabs["Search"].tap()
    XCTAssertTrue(tabs["Search"].isSelected)
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(field.isHittable)
    let warmEntry = ProcessInfo.processInfo.systemUptime - warmStart
    assertSearchKeyboardDismissed(app)
    XCTAssertTrue(song.exists)
    XCTAssertTrue(album.exists)
    XCTAssertFalse(artist.exists)
    XCTAssertTrue(tabs["Search"].isHittable)
    tabs["Search"].tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    XCTAssertEqual(field.placeholderValue, "Search music")
    XCTAssertTrue(app.staticTexts["Recent searches"].exists)
    app.buttons["search-filter-Songs"].tap()
    XCTAssertTrue(song.exists)
    XCTAssertFalse(album.exists)
    field.tap()
    field.typeText("North Window")
    XCTAssertTrue(song.waitForExistence(timeout: 5))
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.exists)
    let controlsBottom = app.buttons["search-filter-Songs"].frame.maxY
    let startY = (controlsBottom + keyboard.frame.minY) / 2
    let origin = app.coordinate(withNormalizedOffset: .zero)
    let start = origin.withOffset(CGVector(dx: collection.frame.midX, dy: startY))
    let end = origin.withOffset(CGVector(dx: collection.frame.midX, dy: app.frame.maxY - 28))
    start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
    let timing = XCTAttachment(
      string:
        "firstSearchEntry=\(firstEntry)\nwarmSearchReturn=\(warmEntry)\ndetailBack=\(backEntry)\ntypingThroughResults=\(typedResults)"
    )
    timing.name = "search-interaction-seconds"
    timing.lifetime = .keepAlways
    add(timing)
    capture("search-selected-recents", app: app, screen: true)
  }
  @MainActor func testCenterSearchTabRetainsPathsScopeScrollAndPlayback() throws {
    let app = launchPlaybackFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    let tabs = app.browseTabButtons
    let dashboard = tabs["Home"]
    let searchTab = tabs["Search"]
    let music = tabs["Library"]
    XCTAssertEqual(tabs.count, 3)
    XCTAssertFalse(tabs["Collections"].exists)
    XCTAssertLessThan(dashboard.frame.midX, searchTab.frame.midX)
    XCTAssertLessThan(searchTab.frame.midX, music.frame.midX)
    XCTAssertEqual(searchTab.frame.midX, (dashboard.frame.midX + music.frame.midX) / 2, accuracy: 3)
    XCTAssertGreaterThanOrEqual(searchTab.frame.height, 44)
    app.buttons["Open The quiet hours"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    app.buttons["Play album"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let current = app.staticTexts["mini-title"].label
    searchTab.tap()
    XCTAssertTrue(searchTab.isSelected)
    let field = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(app.staticTexts["Search your music"].exists)
    XCTAssertFalse(app.buttons["Close search"].exists)
    field.tap()
    field.typeText("Marchand\n")
    let songs = app.buttons["search-filter-Songs"]
    tapControl(songs)
    let picker = app.buttons["media-picker"]
    let collectionWidth = picker.frame.width
    func checkSource() {
      XCTAssertTrue(hasValue("Live recordings", in: picker))
      XCTAssertTrue(picker.isHittable)
      XCTAssertEqual(picker.frame.width, collectionWidth, accuracy: 1)
      XCTAssertTrue(picker.frame.intersection(app.buttons["Accounts"].frame).isEmpty)
    }
    selectMusicLibrary("Live recordings", in: app)
    checkSource()
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    let collection = app.scrollViews["music-collection"]
    collection.swipeUp()
    collection.swipeUp()
    XCTAssertLessThan(collection.frame.minY, field.frame.minY)
    XCTAssertGreaterThan(collection.frame.maxY, searchTab.frame.minY)
    let headerBottom = songs.frame.maxY
    let contentBottom = app.buttons["Open now playing"].frame.minY
    let row = try XCTUnwrap(
      collection.buttons.allElementsBoundByIndex.first { element in
        guard element.identifier.hasPrefix("song-fixture-"), element.isHittable,
          element.frame.minY >= headerBottom, element.frame.maxY <= contentBottom
        else { return false }
        let menu = app.buttons[
          "song-actions-" + String(element.identifier.dropFirst("song-".count))]
        return menu.isHittable && menu.frame.minY >= headerBottom
          && menu.frame.maxY <= contentBottom
      })
    let anchor = row.identifier
    let before = row.frame.minY
    capture("search-center-tab-before-leaving", app: app, screen: true)
    music.tap()
    XCTAssertTrue(music.isSelected)
    XCTAssertTrue(app.buttons["Open A field guide to distant weather"].waitForExistence(timeout: 3))
    let firstCover = app.buttons["Open A field guide to distant weather"]
    XCTAssertEqual(picker.value as? String, "Music")
    XCTAssertGreaterThanOrEqual(
      firstCover.frame.minY, app.buttons["music-category-Playlists"].frame.maxY - 1)
    firstCover.tap()
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    dashboard.tap()
    XCTAssertEqual(app.staticTexts["album-heading"].label, "The quiet hours")
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    searchTab.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "Marchand")
    XCTAssertTrue(songs.isSelected)
    checkSource()
    let retained = collection.buttons[anchor]
    XCTAssertTrue(retained.waitForExistence(timeout: 3))
    XCTAssertTrue(retained.isHittable)
    XCTAssertEqual(retained.frame.minY, before, accuracy: 3)
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    capture("search-center-tab-retained-results", app: app, screen: true)
    let menu = app.buttons["song-actions-" + String(anchor.dropFirst("song-".count))]
    XCTAssertTrue(menu.isHittable)
    XCTAssertGreaterThanOrEqual(menu.frame.minY, songs.frame.maxY)
    XCTAssertLessThanOrEqual(menu.frame.maxY, app.buttons["Open now playing"].frame.minY)
    menu.tap()
    let goToAlbum = app.buttons["Go to album"]
    XCTAssertTrue(goToAlbum.exists)
    XCTAssertTrue(goToAlbum.isHittable)
    goToAlbum.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    let album = app.staticTexts["album-heading"].label
    music.tap()
    XCTAssertEqual(app.staticTexts["album-heading"].label, "A field guide to distant weather")
    searchTab.tap()
    XCTAssertTrue(searchTab.isSelected)
    XCTAssertEqual(app.staticTexts["album-heading"].label, album)
    dashboard.tap()
    XCTAssertEqual(app.staticTexts["album-heading"].label, "The quiet hours")
    searchTab.tap()
    XCTAssertEqual(app.staticTexts["album-heading"].label, album)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertEqual(field.value as? String, "Marchand")
    XCTAssertTrue(songs.isSelected)
    checkSource()
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    assertSearchKeyboardDismissed(app)
    capture("search-center-tab-after-back", app: app, screen: true)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.buttons["player-open-album"].label, "Open album for " + current)
    app.buttons["close-player"].tap()
    let queue = openPlayerQueue(app)
    XCTAssertTrue(queue.buttons.matching(NSPredicate(format: "label CONTAINS %@", current))
      .firstMatch.waitForExistence(timeout: 3))
    closePlayerQueue(app)
    XCTAssertTrue(searchTab.isSelected)
    XCTAssertEqual(field.value as? String, "Marchand")
    XCTAssertEqual(toggle.label, "Play")
  }
  @MainActor func testLiveMixedSearchAndScopedArtistNavigation() throws {
    let app = launchPlaybackFixture(slow: true)
    XCTAssertTrue(app.browseTabButtons["Search"].waitForExistence(timeout: 8))
    openSearch(app)
    let field = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    XCTAssertTrue(app.staticTexts["Search your music"].exists)
    field.typeText("North Window")
    XCTAssertEqual(app.scrollViews["music-collection"].value as? String, "Results updating")
    capture("search-live-reserved-loading", app: app, screen: true)
    let artist = app.buttons["Open artist North Window"]
    XCTAssertTrue(artist.waitForExistence(timeout: 6), "Results must arrive without Return")
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    XCTAssertTrue(app.buttons["search-filter-All"].isSelected)
    tapVisibleSearchGap(app, anchor: artist, trailing: true)
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
    field.tap()
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
    XCTAssertFalse(app.staticTexts["Loading albums…"].exists)
    XCTAssertTrue(artist.exists)
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    XCTAssertTrue(app.buttons["search-filter-All"].isSelected)
    capture("search-live-mixed-keyboard", app: app, screen: true)
    app.buttons["search-filter-Artists"].tap()
    XCTAssertGreaterThanOrEqual(artist.frame.height, 44)
    capture("search-own-artist-portraits", app: app, screen: true)
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 4))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    app.buttons["Clear search"].tap()
    field.typeText("Lantern")
    app.buttons["search-filter-Songs"].tap()
    let longLabel =
      "Play The crossing — Original motion picture soundtrack · Complete orchestral score and extended recording (anniversary remastered edition)"
    let longSong = app.buttons.matching(NSPredicate(format: "label == %@", longLabel)).firstMatch
    XCTAssertTrue(longSong.waitForExistence(timeout: 6))
    XCTAssertGreaterThanOrEqual(longSong.frame.height, 44)
    capture("search-live-long-soundtrack", app: app, screen: true)
    app.buttons["Clear search"].tap()
    app.buttons["search-filter-Artists"].tap()
    field.tap()
    field.typeText("Mira Sol")
    let mira = app.buttons["Open artist Mira Sol"]
    XCTAssertTrue(mira.waitForExistence(timeout: 6))
    selectMusicLibrary("Live recordings", in: app)
    tapControl(mira)
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open After the last train"].firstMatch.waitForExistence(timeout: 6))
    let aOnly = "Open A field guide to distant weather"
    XCTAssertFalse(app.buttons[aOnly].exists, "This album must be absent from accepted root B")
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    selectMusicLibrary("Music", in: app)
    XCTAssertTrue(app.buttons["media-picker"].value as? String == "Music")
    tapControl(mira)
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    let openAlbum = app.buttons[aOnly].firstMatch
    XCTAssertTrue(
      openAlbum.waitForExistence(timeout: 6),
      "The accepted artist child A must expose its A-only album")
    revealInBrowse(openAlbum, app: app)
    capture("search-artist-child-root-a", app: app, screen: true)
    openAlbum.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 6))
    XCTAssertTrue(
      app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 6),
      "The A-only album must actually load tracks; an old-parent B callback is denied")
    XCTAssertTrue(app.buttons["Play album"].isEnabled)
    capture("search-child-a-only-album", app: app, screen: true)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(field.waitForExistence(timeout: 3))
    app.buttons["Clear search"].tap()
    field.typeText("no-invented-match")
    XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 6))
    capture("search-live-no-matches", app: app, screen: true)
    app.buttons["Clear search"].tap()
    XCTAssertTrue(app.staticTexts["Recent searches"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["Open artist Mira Sol"].exists)
    dismissSearchKeyboard(app)
    capture("search-center-empty-tabs", app: app, screen: true)
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(
      app.buttons["media-picker"].value as? String == "Music",
      "Back preserves the independent main root")
  }
  @MainActor func testSearchDarkLargeFocusAndOrigin() throws {
    let app = launchFixture("--appearance-dark", "--large-text")
    playQuietHours(app)
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let current = app.staticTexts["mini-title"].label
    openSearch(app)
    let search = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 3))
    let searchSurface = app.otherElements["music-search-surface"].firstMatch
    XCTAssertTrue(searchSurface.exists)
    XCTAssertGreaterThanOrEqual(searchSurface.frame.height + 1e-9, 44)
    search.typeText("Mira Sol")
    XCTAssertTrue(searchKeyboard(app, wait: true).exists)
    capture("search-dark-large-keyboard", app: app, screen: true)
    let clear = app.buttons["Clear search"]
    XCTAssertTrue(clear.isHittable)
    XCTAssertGreaterThanOrEqual(clear.frame.height + 1e-9, 44)
    clear.tap()
    XCTAssertTrue(searchKeyboard(app, wait: true).exists)
    dismissSearchKeyboard(app)
    capture("search-center-dark-large-tabs", app: app, screen: true)
    let close = app.browseTabButtons["Home"]
    XCTAssertTrue(close.isHittable)
    XCTAssertGreaterThanOrEqual(close.frame.height + 1e-9, 44)
    close.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    XCTAssertEqual(toggle.label, "Play")
    let queue = openPlayerQueue(app)
    let currentRow = queue.buttons.matching(
      NSPredicate(format: "value == %@", "Paused")
    ).firstMatch
    XCTAssertTrue(currentRow.waitForExistence(timeout: 3))
    closePlayerQueue(app)
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.scrollViews.firstMatch.swipeDown()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    let accounts = app.buttons["Accounts"].firstMatch
    XCTAssertTrue(accounts.isHittable)
    XCTAssertGreaterThanOrEqual(accounts.frame.height + 1e-9, 44)
    accounts.tap()
    app.buttons["Connection details"].tap()
    XCTAssertTrue(app.staticTexts["connection-server-address"].waitForExistence(timeout: 3))
    returnToSettings(in: app)
    closeSettings(in: app)
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    XCTAssertEqual(toggle.label, "Play")
  }
}
