import UIKit
import XCTest

extension JukeboxUITests {
  private struct CatalogGeometry {
    let window: CGRect
    let viewport: CGRect
    let row: CGRect
    var offset: CGFloat { row.minY - viewport.minY }
  }
  @MainActor private func catalogGeometry(
    _ app: XCUIApplication, targetID: String, landscape: Bool, timeout: TimeInterval,
    expectedSizes: (window: CGSize, viewport: CGSize)? = nil, requiresPlayer: Bool = false
  ) -> CatalogGeometry? {
    let collection = app.collectionViews["music-collection"]
    let target = collection.buttons[targetID]
    var previous: CatalogGeometry?
    var accepted: CatalogGeometry?
    func same(_ a: CGRect, _ b: CGRect) -> Bool {
      abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01
        && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
    }
    func rowFrame(in snapshot: any XCUIElementSnapshot) -> CGRect? {
      if snapshot.elementType == .button, snapshot.identifier == targetID { return snapshot.frame }
      for child in snapshot.children {
        if let frame = rowFrame(in: child) { return frame }
      }
      return nil
    }
    let predicate = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        guard let list = try? collection.snapshot(), let row = rowFrame(in: list),
          target.isHittable,
          !requiresPlayer || app.buttons["Open now playing"].exists
        else {
          previous = nil
          return false
        }
        let current = CatalogGeometry(window: app.frame, viewport: list.frame, row: row)
        guard current.viewport.width > 0, current.viewport.height > 0,
          current.row.width > 0, current.row.height > 0,
          current.viewport.intersects(current.row),
          landscape
            ? current.window.width > current.window.height
            : current.window.height > current.window.width
        else {
          previous = nil
          return false
        }
        if let expectedSizes {
          guard abs(current.window.width - expectedSizes.window.width) < 0.5,
            abs(current.window.height - expectedSizes.window.height) < 0.5,
            abs(current.viewport.width - expectedSizes.viewport.width) < 0.5,
            abs(current.viewport.height - expectedSizes.viewport.height) < 0.5
          else {
            previous = nil
            return false
          }
        }
        defer { previous = current }
        guard let previous, same(previous.window, current.window),
          same(previous.viewport, current.viewport), same(previous.row, current.row)
        else { return false }
        accepted = current
        return true
      }
    }
    let ready = XCTNSPredicateExpectation(predicate: predicate, object: app)
    return XCTWaiter.wait(for: [ready], timeout: timeout) == .completed ? accepted : nil
  }
  @MainActor func registerIndexedCleanup(_ app: XCUIApplication, flag: String) {
    print("Owned indexed UI run: \(flag)")
    addTeardownBlock {
      MainActor.assumeIsolated {
        app.terminate()
        app.launchArguments = ["--fixture", "--muted", flag, "--catalog-scale-cleanup"]
        app.launch()
        XCTAssertTrue(app.staticTexts["catalog-cleanup-complete"].waitForExistence(timeout: 5))
        app.terminate()
      }
    }
  }
  @MainActor func testLongLibraryListScrollingPerformance() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let fixtureID =
      ProcessInfo.processInfo.environment["JUKEBOX_SCROLL_TEST_ID"]
      .flatMap(UUID.init(uuidString:)) ?? UUID()
    let flag = "--catalog-scale=" + fixtureID.uuidString + ":50000"
    registerIndexedCleanup(app, flag: flag)
    app.launchArguments = ["--fixture", "--muted", flag, "--catalog-scale-ui"]
    app.launch()
    XCTAssertTrue(app.buttons["Open Album 000000"].waitForExistence(timeout: 8))
    app.tabBars.buttons["Library"].tap()
    app.buttons["music-category-Songs"].tap()
    chooseBrowseLayout(app, "List")
    let collection = app.collectionViews["music-collection"]
    let first = collection.buttons["song-scale-song-0"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    first.tap()
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
    let options = XCTMeasureOptions()
    options.iterationCount = 4
    measure(
      metrics: [
        XCTOSSignpostMetric.scrollingAndDecelerationMetric, XCTCPUMetric(application: app),
      ], options: options
    ) {
      for _ in 0..<4 { collection.swipeUp(velocity: .fast) }
    }
    let prefix = "song-scale-song-"
    func visiblePositions() -> [Int] {
      collection.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
        .allElementsBoundByIndex.compactMap { row in
          guard row.isHittable else { return nil }
          return Int(row.identifier.dropFirst(prefix.count))
        }
    }
    let deepest = try XCTUnwrap(visiblePositions().max())
    XCTAssertGreaterThan(deepest, 80, "Physical swipes must cross multiple 40-song pages")
    collection.swipeDown(velocity: .fast)
    let returned = try XCTUnwrap(visiblePositions().max())
    XCTAssertLessThan(returned, deepest)
    XCTAssertTrue(mini.isHittable)
    XCTContext.runActivity(named: "Library scroll deepest=\(deepest) reverse=\(returned)") { _ in }
  }

  @MainActor func testLibraryAlbumArtworkScrollingPerformance() throws {
    try measureAlbumScrolling(layout: "List")
  }

  @MainActor func testLibraryAlbumArtworkGridScrollingPerformance() throws {
    try measureAlbumScrolling(layout: "Grid")
  }

  @MainActor private func measureAlbumScrolling(layout: String) throws {
    let app = launchMutedPlaylistFixture()
    let play = app.buttons["Play The quiet hours"]
    revealInBrowse(play, app: app)
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    play.tap()
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
    app.tabBars.buttons["Library"].tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, layout)
    let collection = app.collectionViews["music-collection"]
    let covers = collection.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Open "))
    let first = covers.firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    let options = XCTMeasureOptions()
    options.iterationCount = 4
    measure(
      metrics: [
        XCTOSSignpostMetric.scrollingAndDecelerationMetric, XCTCPUMetric(application: app),
      ], options: options
    ) {
      collection.swipeUp(velocity: .fast)
      collection.swipeUp(velocity: .fast)
      collection.swipeDown(velocity: .fast)
      collection.swipeDown(velocity: .fast)
    }
    let before = try XCTUnwrap(covers.allElementsBoundByIndex.first { $0.isHittable }).label
    collection.swipeUp(velocity: .fast)
    let after = try XCTUnwrap(covers.allElementsBoundByIndex.first { $0.isHittable }).label
    XCTAssertNotEqual(before, after)
    try assertAlbumGeometry(collection, layout: layout, window: app.frame)
    collection.swipeDown(velocity: .fast)
    try assertAlbumGeometry(collection, layout: layout, window: app.frame)
    XCTAssertTrue(mini.isHittable)
  }

  @MainActor private func assertAlbumGeometry(
    _ collection: XCUIElement, layout: String, window: CGRect
  ) throws {
    let list = try collection.snapshot()
    let bounds = list.frame
    XCTAssertEqual(bounds.minY, window.minY, accuracy: 1)
    XCTAssertEqual(bounds.maxY, window.maxY, accuracy: 1)
    func albums(_ snapshot: any XCUIElementSnapshot) -> [CGRect] {
      if snapshot.elementType == .button, snapshot.label.hasPrefix("Open ") {
        return [snapshot.frame]
      }
      return snapshot.children.flatMap { albums($0) }
    }
    let frames = albums(list).filter { !$0.isEmpty && $0.intersects(bounds) }
    let left = try XCTUnwrap(frames.map(\.minX).min())
    let column = frames.filter { abs($0.minX - left) < 2 }.sorted { $0.minY < $1.minY }
    XCTAssertGreaterThanOrEqual(column.count, 3)
    let full = column.filter { $0.minY >= bounds.minY + 1 && $0.maxY <= bounds.maxY - 1 }
    let heights = full.map(\.height).sorted()
    let height = try XCTUnwrap(heights.dropFirst(heights.count / 2).first)
    let gaps = zip(column, column.dropFirst()).map { $1.minY - $0.maxY }
    let smallestGap = try XCTUnwrap(gaps.min())
    XCTContext.runActivity(
      named:
        "Library \(layout) covers=\(column.count) height=\(height) min_gap=\(smallestGap) viewport=\(bounds.minY),\(bounds.maxY)"
    ) { _ in }
    for frame in full {
      XCTAssertEqual(frame.height, height, accuracy: 1, "Album target at \(frame) in \(layout)")
      if layout == "Grid" { XCTAssertEqual(frame.width, frame.height, accuracy: 2) }
    }
    XCTAssertGreaterThanOrEqual(smallestGap, -1, "Adjacent album targets overlap in \(column)")
  }

  @MainActor func testIndexedCatalogScrollSearchAndBack() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let flag = "--catalog-scale=" + UUID().uuidString + ":100000"
    app.launchArguments = ["--fixture", "--muted", flag, "--catalog-scale-ui"]
    registerIndexedCleanup(app, flag: flag)
    app.launch()
    XCTAssertTrue(app.buttons["Open Album 000000"].waitForExistence(timeout: 8))
    app.tabBars.buttons["Library"].tap()
    app.buttons["music-category-Songs"].tap()
    let collection = app.collectionViews["music-collection"]
    XCTAssertTrue(collection.buttons["song-scale-song-0"].waitForExistence(timeout: 5))
    collection.swipeUp()
    let visible = try XCTUnwrap(
      collection.buttons.allElementsBoundByIndex.first {
        $0.identifier.hasPrefix("song-scale-song-") && $0.isHittable
          && collection.frame.contains($0.frame)
      })
    let anchor = visible.identifier
    let before = visible.frame.minY
    XCTAssertNotEqual(
      anchor, "song-scale-song-0", "Actual native scroll must move beyond the first row")
    openSearch(app)
    app.buttons["search-filter-Songs"].tap()
    let search = app.textFields["global-search-field"]
    search.tap()
    search.typeText("Song 099999\n")
    XCTAssertTrue(app.buttons["Actions for Song 099999"].waitForExistence(timeout: 5))
    app.buttons["Actions for Song 099999"].tap()
    app.buttons["Go to album"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["Album 024999"].exists)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertEqual(search.value as? String, "Song 099999")
    XCTAssertTrue(app.buttons["search-filter-Songs"].isSelected)
    app.buttons["Clear search"].tap()
    dismissSearchKeyboard(app)
    app.tabBars.buttons["Library"].tap()
    let returned = collection.buttons[anchor]
    XCTAssertTrue(returned.waitForExistence(timeout: 3))
    XCTAssertTrue(returned.isHittable)
    XCTAssertEqual(returned.frame.minY, before, accuracy: 3)
    XCTAssertFalse(
      app.buttons["Open now playing"].exists, "Browse-only workload must not start audio")
    capture("indexed-100000-native-search-back", app: app)
  }

  @MainActor func testLibraryScrollsUnderBarsAndRestoresSongAfterGridList() throws {
    let app = launchMutedPlaylistFixture()
    loadPausedFixtureAlbum(app)
    app.tabBars.buttons["Library"].tap()
    let songs = app.buttons["music-category-Songs"]
    songs.tap()
    chooseBrowseLayout(app, "List")
    let collection = app.collectionViews["music-collection"]
    let mini = app.buttons["Open now playing"]
    XCTContext.runActivity(
      named:
        "Library geometry header=\(songs.frame.midY) viewport=\(collection.frame.minY),\(collection.frame.maxY) mini=\(mini.frame.midY)"
    ) { _ in }
    XCTAssertEqual(collection.frame.minY, app.frame.minY, accuracy: 1)
    XCTAssertEqual(collection.frame.maxY, app.frame.maxY, accuracy: 1)
    let rows = collection.buttons.matching(
      NSPredicate(
        format: "identifier BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)", "song-",
        "song-actions-"))
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
    XCTAssertGreaterThanOrEqual(rows.firstMatch.frame.minY, songs.frame.maxY - 1)
    let start = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.72))
    let end = collection.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.40))
    start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    let visible = rows.allElementsBoundByIndex
    XCTAssertTrue(
      visible.contains { $0.frame.minY < songs.frame.maxY && $0.frame.maxY > collection.frame.minY }
    )
    XCTAssertTrue(
      visible.contains { $0.frame.maxY > mini.frame.minY && $0.frame.minY < collection.frame.maxY })
    let target = try XCTUnwrap(
      visible.first {
        $0.isHittable && $0.frame.minY >= songs.frame.maxY && $0.frame.maxY < mini.frame.minY
      })
    let id = target.identifier
    let baseline = try XCTUnwrap(catalogGeometry(app, targetID: id, landscape: false, timeout: 4))
    capture("library-songs-under-glass", app: app, screen: true)
    for _ in 0..<2 {
      chooseBrowseLayout(app, "Grid")
      XCTAssertTrue(collection.buttons[id].isHittable, "Grid must keep the same song in view")
      chooseBrowseLayout(app, "List")
      let restored = try XCTUnwrap(catalogGeometry(app, targetID: id, landscape: false, timeout: 4))
      XCTContext.runActivity(
        named: "Library anchor before=\(baseline.offset) after=\(restored.offset)"
      ) { _ in }
      XCTAssertEqual(restored.offset, baseline.offset, accuracy: 3)
    }
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.isHittable)
    XCTAssertEqual(toggle.label, "Play")
  }

  @MainActor func testInfiniteAlbumsBeyondRetentionAndSearchEmptyRecovery() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let run = UUID().uuidString
    app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + run]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 8))
    app.tabBars.buttons["Library"].tap()
    let collection = app.collectionViews["music-collection"]
    XCTAssertTrue(collection.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    let last = app.buttons["Open The river remembers · Volume 16"]
    for _ in 0..<36 {
      if last.exists && last.isHittable
        && last.frame.maxY <= app.tabBars.buttons["Library"].frame.minY
      {
        break
      }
      collection.swipeUp(velocity: .fast)
    }
    XCTAssertTrue(
      last.isHittable, "Infinite scroll must append beyond120 visited records")
    XCTAssertLessThan(
      collection.cells.count, 48, "Native cells stay bounded while visited metadata grows")
    XCTAssertLessThanOrEqual(last.frame.maxY, app.tabBars.buttons["Library"].frame.minY)
    XCTAssertGreaterThan(collection.frame.maxY, app.tabBars.buttons["Library"].frame.minY)
    capture("music-infinite-end", app: app, screen: true)
    for _ in 0..<36 {
      if app.buttons["Open The quiet hours"].exists
        && app.buttons["Open The quiet hours"].isHittable
      {
        break
      }
      collection.swipeDown(velocity: .fast)
    }
    XCTAssertTrue(
      app.buttons["Open The quiet hours"].isHittable,
      "Visited first records remain reachable without metadata reload")
    openSearch(app)
    let search = app.textFields["global-search-field"].firstMatch
    search.tap()
    search.typeText("no-invented-match")
    XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
    capture("music-search-empty", app: app)
    app.buttons["Clear search"].tap()
    XCTAssertTrue(app.staticTexts["Search your music"].waitForExistence(timeout: 5))
    XCTAssertFalse(
      app.buttons["Open The quiet hours"].exists, "Empty Search is quiet, not an album listing")
  }
  @MainActor func testSongWindowEvictionAndDetailBackAnchor() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--window-fixture"]
    app.launch()
    XCTAssertTrue(app.tabBars.buttons["Library"].waitForExistence(timeout: 8))
    app.tabBars.buttons["Library"].tap()
    app.buttons["Songs"].tap()
    chooseBrowseLayout(app, "List")
    app.buttons["music-sort-filter"].tap()
    app.buttons["browse-sort-title"].tap()
    app.buttons["browse-favorites-all"].tap()
    XCTAssertTrue(app.buttons["browse-sort-title"].isSelected)
    XCTAssertTrue(app.buttons["browse-favorites-all"].isSelected)
    let sheet = app.scrollViews["music-browse-sheet"]
    let allYears = app.buttons["browse-years-all"]
    for _ in 0..<3 {
      if allYears.isHittable { break }
      sheet.swipeUp()
    }
    XCTAssertTrue(allYears.waitForExistence(timeout: 5))
    XCTAssertTrue(allYears.isHittable)
    allYears.tap()
    XCTAssertTrue(allYears.isSelected)
    app.buttons["close-browse-sheet"].tap()
    let collection = app.collectionViews["music-collection"]
    let firstSong = collection.buttons["song-fixture-track-0"]
    XCTAssertTrue(firstSong.waitForExistence(timeout: 5))
    XCTAssertTrue(firstSong.isHittable, "Offscreen boundaries must not drain the initial window")
    var selected: XCUIElement?
    for _ in 0..<28 {
      selected = app.buttons.matching(
        NSPredicate(format: "identifier BEGINSWITH %@", "song-fixture-album-")
      ).allElementsBoundByIndex.first { element in
        let parts = element.identifier.split(separator: "-")
        return parts.count == 6 && (Int(parts[3]) ?? 0) >= 30 && element.isHittable
          && element.frame.midY > app.frame.height * 0.3
          && element.frame.midY < app.frame.height * 0.65
      }
      if selected != nil { break }
      collection.swipeUp(velocity: .slow)
    }
    let targetID = try XCTUnwrap(
      selected, "Songs must remain reachable beyond the old eviction boundary"
    ).identifier
    var target = collection.buttons[targetID]
    target.tap()
    let baseline = try XCTUnwrap(
      catalogGeometry(
        app, targetID: targetID, landscape: false, timeout: 5, requiresPlayer: true))
    XCTAssertTrue(app.buttons["Open now playing"].exists)
    let before = baseline.offset
    let portraitSizes = (window: baseline.window.size, viewport: baseline.viewport.size)
    chooseBrowseLayout(app, "Grid")
    target = collection.buttons[targetID]
    XCTAssertTrue(target.waitForExistence(timeout: 3))
    chooseBrowseLayout(app, "List")
    let listed = try XCTUnwrap(
      catalogGeometry(
        app, targetID: targetID, landscape: false, timeout: 3, expectedSizes: portraitSizes))
    XCTAssertTrue(collection.buttons[targetID].isHittable)
    XCTAssertEqual(listed.offset, before, accuracy: 3)
    XCUIDevice.shared.orientation = .landscapeLeft
    let landscape = catalogGeometry(app, targetID: targetID, landscape: true, timeout: 3)
    if landscape == nil { capture("songs-landscape-failure", app: app, screen: true) }
    XCTAssertNotNil(landscape)
    XCUIDevice.shared.orientation = .portrait
    let portrait = catalogGeometry(
      app, targetID: targetID, landscape: false, timeout: 3, expectedSizes: portraitSizes)
    if portrait == nil { capture("songs-portrait-readiness-failure", app: app, screen: true) }
    let returned = try XCTUnwrap(portrait)
    XCTAssertTrue(collection.buttons[targetID].isHittable)
    let portraitOffset = returned.offset
    let portraitPositionMatches = abs(portraitOffset - before) <= 3
    if !portraitPositionMatches { capture("songs-portrait-return-failure", app: app, screen: true) }
    XCTAssertEqual(portraitOffset, before, accuracy: 3)
    XCTAssertLessThan(collection.cells.count, 48)
    let action = collection.buttons["song-actions-" + targetID.dropFirst("song-".count)]
    XCTAssertTrue(action.isHittable)
    action.tap()
    app.buttons["Go to album"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let back = try XCTUnwrap(
      catalogGeometry(
        app, targetID: targetID, landscape: false, timeout: 3, expectedSizes: portraitSizes))
    XCTAssertTrue(collection.buttons[targetID].isHittable)
    XCTAssertEqual(back.offset, before, accuracy: 2)
    for _ in 0..<48 {
      let first = app.buttons["song-fixture-track-0"]
      if first.exists && first.isHittable { break }
      collection.swipeDown(velocity: .fast)
    }
    XCTAssertTrue(app.buttons["song-fixture-track-0"].isHittable)
    capture("songs-reverse-and-return", app: app)
  }
}
