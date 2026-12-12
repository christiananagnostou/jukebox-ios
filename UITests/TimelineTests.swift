import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func testLibraryOffersThreeAlbumAndArtistLayoutsAndKeepsOtherTabsInTheCatalog() throws
  {
    let app = launchMutedPlaylistFixture()
    app.tabBars.buttons["Library"].tap()
    let control = app.buttons["music-layout"]
    let menu = app.collectionViews.containing(.staticText, identifier: "Library view").firstMatch
    let rail = app.collectionViews["music-timeline"]
    for category in ["Albums", "Artists"] {
      app.buttons["music-category-" + category].tap()
      chooseBrowseLayout(app, "List")
      control.tap()
      XCTAssertTrue(menu.waitForExistence(timeout: 5))
      XCTAssertEqual(
        menu.buttons.allElementsBoundByIndex.map(\.label), ["Grid", "List", "Timeline"])
      menu.buttons["Timeline"].tap()
      XCTAssertTrue(rail.waitForExistence(timeout: 5))
      XCTAssertEqual(control.value as? String, "Timeline")
    }
    for category in ["Songs", "Playlists"] {
      app.buttons["music-category-" + category].tap()
      XCTAssertFalse(rail.exists)
      XCTAssertEqual(control.label, "Layout")
      let next = control.value as? String == "Grid" ? "List" : "Grid"
      chooseBrowseLayout(app, next)
    }
    app.buttons["music-category-Albums"].tap()
    XCTAssertTrue(rail.waitForExistence(timeout: 5))
    chooseBrowseLayout(app, "Grid")
    XCTAssertFalse(rail.exists)
  }

  @MainActor func testLibraryTimelineControlsStayAboveTheMiniPlayer() throws {
    let app = launchMutedPlaylistFixture()
    loadPausedFixtureAlbum(app)
    app.tabBars.buttons["Library"].tap()
    app.buttons["music-category-Artists"].tap()
    chooseBrowseLayout(app, "Timeline")
    let previous = app.buttons["music-timeline-previous"]
    let zoom = app.buttons["music-timeline-in"]
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(previous.waitForExistence(timeout: 5))
    XCTAssertTrue(previous.isHittable && zoom.isHittable && mini.isHittable)
    XCTAssertLessThanOrEqual(max(previous.frame.maxY, zoom.frame.maxY), mini.frame.minY + 1)
    previous.tap()
    XCTAssertTrue(app.staticTexts["timeline-focus"].wait(for: \.label, toEqual: "2017", timeout: 4))
  }

  @MainActor func testTimelineReturnsToTheSameScrolledAlbumList() throws {
    let app = launchMutedPlaylistFixture()
    app.tabBars.buttons["Library"].tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    dragBrowsePage(app, points: -330)
    let collection = app.collectionViews["music-collection"]
    let viewport = collection.frame
    let rows = collection.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Open "))
    let row = try XCTUnwrap(
      rows.allElementsBoundByIndex.first {
        $0.isHittable && abs($0.frame.midY - viewport.midY) < viewport.height * 0.18
      })
    let title = row.label
    let y = row.frame.minY
    chooseBrowseLayout(app, "Timeline")
    XCTAssertTrue(app.collectionViews["music-timeline"].waitForExistence(timeout: 5))
    app.buttons["music-timeline-in"].tap()
    app.buttons["music-category-Artists"].tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    let restored = collection.buttons[title].firstMatch
    XCTAssertTrue(restored.waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertEqual(restored.frame.minY, y, accuracy: 3)
  }

  @MainActor private func openLibraryTimeline(_ app: XCUIApplication) -> XCUIElement {
    let library = app.tabBars.buttons["Library"]
    XCTAssertTrue(library.waitForExistence(timeout: 8))
    library.tap()
    chooseBrowseLayout(app, "Timeline")
    let rail = app.collectionViews["music-timeline"]
    XCTAssertTrue(rail.waitForExistence(timeout: 8))
    return rail
  }

  @MainActor func testTimelineScrollsHorizontallyThroughYearsAndKeepsItsHeight() throws {
    let app = launchMutedPlaylistFixture()
    let rail = openLibraryTimeline(app)
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    let previous = app.buttons["music-timeline-previous"]
    previous.tap()
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2017", timeout: 3))
    let initialFrame = rail.frame
    func year(_ y: Int) -> XCUIElement {
      rail.descendants(matching: .any)["timeline-year-" + String(y)].firstMatch
    }
    let previousYear = year(2016)
    let initialSpacing = year(2017).frame.midX - previousYear.frame.midX
    XCTAssertGreaterThan(initialSpacing, 40)
    rail.pinch(withScale: 1.65, velocity: 2)
    let zoomedSpacing = year(2017).frame.midX - previousYear.frame.midX
    XCTAssertGreaterThan(zoomedSpacing, initialSpacing * 1.15)
    app.buttons["music-timeline-out"].tap()
    let lower = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.72))
    let upper = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.22))
    let beforeVertical = focus.label
    let markerY = previousYear.frame.midY
    lower.press(
      forDuration: 0.12, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.20)
    XCTAssertEqual(focus.label, beforeVertical)
    XCTAssertFalse(
      app.buttons["timeline-collapse"].exists, "A vertical drag must not activate a year")
    XCTAssertEqual(previousYear.frame.midY, markerY, accuracy: 1)
    let left = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.20, dy: 0.48))
    let right = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.48))
    left.press(forDuration: 0.12, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.20)
    XCTAssertLessThan(try XCTUnwrap(Int(focus.label)), try XCTUnwrap(Int(beforeVertical)))
    XCTAssertEqual(rail.frame.minY, initialFrame.minY, accuracy: 1)
    XCTAssertEqual(rail.frame.height, initialFrame.height, accuracy: 1)
    capture("timeline-release-years", app: app)
  }

  @MainActor func testTimelineOpensYearCollageWithoutMovingTheRulerAndRestoresAlbum() throws {
    let app = launchMutedPlaylistFixture(longAlbum: true, dark: true)
    let rail = openLibraryTimeline(app)
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    app.buttons["music-timeline-previous"].tap()
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2017", timeout: 3))
    let year = rail.descendants(matching: .any)["timeline-year-2016"].firstMatch
    let neighbor = rail.descendants(matching: .any)["timeline-year-2017"].firstMatch
    let yearFrame = year.frame
    let neighborFrame = neighbor.frame
    let viewport = rail.frame
    XCTAssertLessThan(yearFrame.midX, viewport.midX - 20)
    year.tap()
    let collage = app.collectionViews["timeline-collage"]
    XCTAssertTrue(collage.waitForExistence(timeout: 3))
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2016", timeout: 3))
    XCTAssertEqual(year.frame, yearFrame)
    XCTAssertEqual(neighbor.frame, neighborFrame)
    XCTAssertEqual(rail.frame, viewport)
    XCTAssertFalse(app.sheets.firstMatch.exists)
    let tiles = collage.descendants(matching: .any).matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "timeline-album-")
    ).allElementsBoundByIndex
    let visible = tiles.filter { $0.isHittable && viewport.contains($0.frame) }
    if app.staticTexts["timeline-page"].exists {
      XCTAssertTrue((2..<6).contains(visible.count))
    } else {
      XCTAssertEqual(visible.count, 6)
    }
    let frames = visible.map(\.frame)
    XCTAssertTrue(frames.contains { $0.maxY <= viewport.midY - 20 })
    XCTAssertTrue(frames.contains { $0.minY >= viewport.midY + 20 })
    for (i, frame) in frames.enumerated() {
      XCTAssertGreaterThanOrEqual(min(frame.height, frame.width), 44)
      XCTAssertTrue(frames.dropFirst(i + 1).allSatisfy { !$0.intersects(frame) })
    }
    capture("timeline-year-collage", app: app)
    let album = try XCTUnwrap(visible.last { $0.frame.minY > viewport.midY })
    let id = album.identifier
    let title = album.label
    let tileFrame = album.frame
    album.tap()
    let heading = app.staticTexts["album-heading"]
    XCTAssertTrue(heading.waitForExistence(timeout: 5))
    XCTAssertEqual(heading.label, title)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    let chosen = collage.descendants(matching: .any)[id].firstMatch
    XCTAssertTrue(chosen.waitForExistence(timeout: 5))
    XCTAssertEqual(chosen.frame, tileFrame)
    XCTAssertEqual(year.frame, yearFrame)
    XCTAssertEqual(focus.label, "2016")
    XCTAssertTrue(app.buttons["timeline-open-album"].label.contains(title))
    app.buttons["timeline-artist"].tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(chosen.waitForExistence(timeout: 5))
    XCTAssertEqual(chosen.frame, tileFrame)
    let collapse = app.buttons["timeline-collapse"]
    collapse.tap()
    XCTAssertTrue(collage.waitForNonExistence(timeout: 3))
    XCTAssertEqual(focus.label, "2017")
    XCTAssertEqual(year.frame, yearFrame)
    year.tap()
    XCTAssertTrue(collage.waitForExistence(timeout: 3))
    let left = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.50))
    let right = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50))
    left.press(forDuration: 0.12, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.18)
    XCTAssertTrue(collage.waitForNonExistence(timeout: 3))
    XCTAssertLessThan(try XCTUnwrap(Int(focus.label)), 2016)
    XCTAssertEqual(rail.frame, viewport)
    let compactYear = try XCTUnwrap(Int(focus.label))
    for _ in 0..<3 { app.buttons["music-timeline-out"].tap() }
    let dot = rail.descendants(matching: .any)["timeline-year-" + String(compactYear)].firstMatch
    let dotFrame = dot.frame
    XCTAssertLessThan(dotFrame.width, 32)
    dot.tap()
    XCTAssertTrue(collage.waitForExistence(timeout: 3))
    XCTAssertEqual(focus.label, String(compactYear))
    XCTAssertEqual(dot.frame, dotFrame)
    XCTAssertEqual(rail.frame, viewport)
  }

  @MainActor func testTimelinePagesCrowdedYearHorizontallyAndRestoresItsPage() throws {
    let app = launchMutedPlaylistFixture(longAlbum: true, dark: true)
    let rail = openLibraryTimeline(app)
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    let previous = app.buttons["music-timeline-previous"]
    previous.tap()
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2017", timeout: 3))
    let year = rail.descendants(matching: .any)["timeline-year-2017"].firstMatch
    let yearFrame = year.frame
    year.tap()
    let collage = app.collectionViews["timeline-collage"]
    XCTAssertTrue(collage.waitForExistence(timeout: 3))
    let page = app.staticTexts["timeline-page"]
    XCTAssertTrue(page.waitForExistence(timeout: 3))
    let total = try XCTUnwrap(page.label.split(separator: " ").last.flatMap { Int($0) })
    XCTAssertGreaterThanOrEqual(total, 2)
    XCTAssertEqual(page.label, "Album page 1 of " + String(total))
    let start = collage.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.23))
    let end = collage.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.23))
    start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    XCTAssertTrue(page.wait(for: \.label, toEqual: "Album page 2 of " + String(total), timeout: 4))
    XCTAssertEqual(year.frame, yearFrame)
    for number in 2..<total {
      app.buttons["music-timeline-page-next"].tap()
      XCTAssertTrue(
        page.wait(
          for: \.label, toEqual: "Album page " + String(number + 1) + " of " + String(total),
          timeout: 4))
    }
    let tiles = collage.descendants(matching: .any).matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "timeline-album-")
    ).allElementsBoundByIndex
    let album = try XCTUnwrap(tiles.first { $0.isHittable && collage.frame.contains($0.frame) })
    let id = album.identifier
    let title = album.label
    let frame = album.frame
    capture("timeline-collage-last-page", app: app)
    album.tap()
    XCTAssertTrue(app.staticTexts["album-heading"].wait(for: \.label, toEqual: title, timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total) + " of " + String(total), timeout: 5))
    XCTAssertEqual(collage.descendants(matching: .any)[id].firstMatch.frame, frame)
    XCTAssertEqual(year.frame, yearFrame)
    app.buttons["music-timeline-page-previous"].tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total - 1) + " of " + String(total),
        timeout: 4))
    app.buttons["music-timeline-page-next"].tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total) + " of " + String(total), timeout: 4))
    XCTAssertEqual(year.frame, yearFrame)
  }

  @MainActor func testOverviewScrubsAcrossGapsWithoutChangingZoom() throws {
    let app = launchMutedPlaylistFixture(longAlbum: true, dark: false)
    let rail = openLibraryTimeline(app)
    let overview = app.descendants(matching: .any)["timeline-overview"].firstMatch
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 8))
    XCTAssertTrue(overview.waitForExistence(timeout: 5))
    let frame = rail.frame
    let start = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.4))
    let end = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.4))
    end.press(forDuration: 0.1, thenDragTo: start)
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "1951", timeout: 5))
    XCTAssertEqual(rail.frame, frame)
    end.tap()
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    XCTAssertEqual(rail.frame, frame)
  }
}
