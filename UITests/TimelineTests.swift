import UIKit
import XCTest

extension JukeboxUITests {
  private func assertSameBounds(_ actual: CGRect, _ expected: CGRect, line: UInt = #line) {
    XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.01, line: line)
    XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.01, line: line)
    XCTAssertEqual(actual.width, expected.width, accuracy: 0.01, line: line)
    XCTAssertEqual(actual.height, expected.height, accuracy: 0.01, line: line)
  }

  @MainActor func testLibraryOffersThreeAlbumAndArtistLayoutsAndKeepsOtherTabsInTheCatalog() throws
  {
    let app = launchPlaybackFixture()
    app.browseTabButtons["Library"].tap()
    let control = app.buttons["music-layout"]
    let menu = app.descendants(matching: .any).matching(identifier: "library-layout-options").firstMatch
    let rail = app.collectionViews["music-timeline"]
    for category in ["Albums", "Artists"] {
      app.buttons["music-category-" + category].tap()
      chooseBrowseLayout(app, "List")
      control.tap()
      XCTAssertTrue(menu.appears(within: 5))
      let options = menu.buttons["List"]
      XCTAssertTrue(waitForButton(options, in: app, timeout: 4))
      XCTAssertGreaterThanOrEqual(options.frame.minY, control.frame.maxY)
      XCTAssertEqual(options.frame.midX, control.frame.midX, accuracy: 12)
      if category == "Albums" { capture("library-layout-choices", app: app) }
      XCTAssertEqual(
        menu.buttons.allElementsBoundByIndex.map(\.label),
        ["Grid", "List", "Timeline"])
      menu.buttons["Timeline"].tap()
      XCTAssertTrue(rail.appears(within: 5))
      XCTAssertEqual(control.value as? String, "Timeline")
    }
    for category in ["Songs", "Playlists"] {
      app.buttons["music-category-" + category].tap()
      XCTAssertFalse(rail.exists)
      XCTAssertEqual(control.label, "Library view")
      let next = control.value as? String == "Grid" ? "List" : "Grid"
      chooseBrowseLayout(app, next)
    }
    app.buttons["music-category-Albums"].tap()
    XCTAssertTrue(rail.appears(within: 5))
    chooseBrowseLayout(app, "Grid")
    XCTAssertFalse(rail.exists)
  }

  @MainActor func testLibraryTimelineControlsStayAboveTheMiniPlayer() throws {
    let app = launchPlaybackFixture()
    loadPausedFixtureAlbum(app)
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Artists"].tap()
    chooseBrowseLayout(app, "Timeline")
    let controls = app.buttons["timeline-controls"]
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(controls.appears(within: 5))
    XCTAssertTrue(controls.isHittable && mini.isHittable)
    XCTAssertLessThanOrEqual(controls.frame.maxY, mini.frame.minY + 1)
    XCTAssertFalse(app.buttons["music-timeline-in"].exists)
    timelineCommand("previous", in: app)
    XCTAssertTrue(app.staticTexts["timeline-focus"].wait(for: \.label, toEqual: "2017", timeout: 4))
  }

  @MainActor func testTimelineReturnsToTheSameScrolledAlbumList() throws {
    let app = launchPlaybackFixture()
    app.browseTabButtons["Library"].tap()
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
    XCTAssertTrue(app.collectionViews["music-timeline"].appears(within: 5))
    timelineCommand("in", in: app)
    app.buttons["music-category-Artists"].tap()
    app.buttons["music-category-Albums"].tap()
    chooseBrowseLayout(app, "List")
    let restored = collection.buttons[title].firstMatch
    XCTAssertTrue(restored.appears(within: 5))
    XCTAssertEqual(app.buttons["music-layout"].value as? String, "List")
    XCTAssertEqual(restored.frame.minY, y, accuracy: 3)
  }

  @MainActor private func timelineCommand(_ name: String, in app: XCUIApplication) {
    let controls = app.buttons["timeline-controls"]
    XCTAssertTrue(controls.appears(within: 5))
    controls.tap()
    let label = [
      "previous": "Previous release year", "next": "Next release year",
      "in": "Zoom in", "out": "Zoom out",
    ][name]!
    let action = app.buttons.matching(
      NSPredicate(
        format: "identifier == %@ OR label == %@", "music-timeline-" + name, label)
    ).firstMatch
    XCTAssertTrue(action.appears(within: 4))
    action.tap()
    XCTAssertTrue(controls.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertFalse(action.exists)
  }

  @MainActor private func openLibraryTimeline(_ app: XCUIApplication) -> XCUIElement {
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.appears(within: 8))
    library.tap()
    chooseBrowseLayout(app, "Timeline")
    let rail = app.collectionViews["music-timeline"]
    XCTAssertTrue(rail.appears(within: 8))
    return rail
  }

  @MainActor func testTimelineScrollsHorizontallyThroughYearsAndKeepsItsHeight() throws {
    let app = launchPlaybackFixture()
    let (rail, focus) = openTimelineAt2017(app)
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
    timelineCommand("out", in: app)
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
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let (rail, focus) = openTimelineAt2017(app)
    let year = rail.descendants(matching: .any)["timeline-year-2016"].firstMatch
    let neighbor = rail.descendants(matching: .any)["timeline-year-2017"].firstMatch
    let yearFrame = year.frame
    let neighborFrame = neighbor.frame
    let viewport = rail.frame
    XCTAssertLessThan(yearFrame.midX, viewport.midX - 20)
    year.tap()
    let collage = app.collectionViews["timeline-collage"]
    XCTAssertTrue(collage.appears(within: 3))
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2016", timeout: 3))
    XCTAssertEqual(year.frame, yearFrame)
    XCTAssertEqual(neighbor.frame, neighborFrame)
    assertSameBounds(rail.frame, viewport)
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
    XCTAssertTrue(heading.appears(within: 5))
    XCTAssertEqual(heading.label, title)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    let chosen = collage.descendants(matching: .any)[id].firstMatch
    XCTAssertTrue(chosen.appears(within: 5))
    XCTAssertEqual(chosen.frame, tileFrame)
    XCTAssertEqual(year.frame, yearFrame)
    XCTAssertEqual(focus.label, "2016")
    XCTAssertTrue(app.buttons["timeline-open-album"].label.contains(title))
    app.buttons["timeline-artist"].tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(chosen.appears(within: 5))
    XCTAssertEqual(chosen.frame, tileFrame)
    let collapse = app.buttons["timeline-collapse"]
    collapse.tap()
    XCTAssertTrue(collage.waitForNonExistence(timeout: 3))
    XCTAssertEqual(focus.label, "2017")
    XCTAssertEqual(year.frame, yearFrame)
    year.tap()
    XCTAssertTrue(collage.appears(within: 3))
    let left = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.50))
    let right = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.50))
    left.press(forDuration: 0.12, thenDragTo: right, withVelocity: .slow, thenHoldForDuration: 0.18)
    XCTAssertTrue(collage.waitForNonExistence(timeout: 3))
    XCTAssertLessThan(try XCTUnwrap(Int(focus.label)), 2016)
    assertSameBounds(rail.frame, viewport)
    let compactYear = try XCTUnwrap(Int(focus.label))
    for _ in 0..<3 { timelineCommand("out", in: app) }
    let dot = rail.descendants(matching: .any)["timeline-year-" + String(compactYear)].firstMatch
    let dotFrame = dot.frame
    XCTAssertLessThan(dotFrame.width, 32)
    dot.tap()
    XCTAssertTrue(collage.appears(within: 3))
    XCTAssertEqual(focus.label, String(compactYear))
    XCTAssertEqual(dot.frame, dotFrame)
    assertSameBounds(rail.frame, viewport)
  }

  @MainActor func testTimelinePagesCrowdedYearHorizontallyAndRestoresItsPage() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let (rail, _) = openTimelineAt2017(app)
    let year = rail.descendants(matching: .any).matching(identifier: "timeline-year-2017").firstMatch
    let yearFrame = try visibleFrame(year, timeout: 3)
    year.tap()
    let collage = app.collectionViews["timeline-collage"]
    XCTAssertTrue(collage.appears(within: 3))
    let page = app.staticTexts["timeline-page"]
    XCTAssertTrue(page.appears(within: 3))
    let total = try XCTUnwrap(page.label.split(separator: " ").last.flatMap { Int($0) })
    XCTAssertGreaterThanOrEqual(total, 2)
    XCTAssertEqual(page.label, "Album page 1 of " + String(total))
    let start = collage.coordinate(withNormalizedOffset: CGVector(dx: 0.87, dy: 0.23))
    let end = collage.coordinate(withNormalizedOffset: CGVector(dx: 0.14, dy: 0.23))
    start.press(forDuration: 0.12, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
    XCTAssertTrue(page.wait(for: \.label, toEqual: "Album page 2 of " + String(total), timeout: 4))
    XCTAssertEqual(try visibleFrame(year, timeout: 3), yearFrame)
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
    let bounds = collage.frame
    let album = try XCTUnwrap(tiles.first { $0.isHittable && bounds.contains($0.frame) })
    let tile = try album.snapshot()
    capture("timeline-collage-last-page", app: app)
    album.tap()
    XCTAssertTrue(app.staticTexts["album-heading"].wait(for: \.label, toEqual: tile.label, timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total) + " of " + String(total), timeout: 5))
    let restored = collage.descendants(matching: .any).matching(identifier: tile.identifier).firstMatch
    XCTAssertEqual(try visibleFrame(restored, timeout: 3), tile.frame)
    XCTAssertEqual(try visibleFrame(year, timeout: 3), yearFrame)
    app.buttons["music-timeline-page-previous"].tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total - 1) + " of " + String(total),
        timeout: 4))
    app.buttons["music-timeline-page-next"].tap()
    XCTAssertTrue(
      page.wait(
        for: \.label, toEqual: "Album page " + String(total) + " of " + String(total), timeout: 4))
    XCTAssertEqual(try visibleFrame(year, timeout: 3), yearFrame)
  }

  @MainActor func testOverviewScrubsAcrossGapsWithoutChangingZoom() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    let rail = openLibraryTimeline(app)
    let overview = app.descendants(matching: .any)["timeline-overview"].firstMatch
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 8))
    XCTAssertTrue(overview.appears(within: 5))
    func spacing(from first: Int, to second: Int) -> CGFloat {
      let cells = rail.descendants(matching: .any)
      let left = cells["timeline-year-" + String(first)].firstMatch
      let right = cells["timeline-year-" + String(second)].firstMatch
      XCTAssertTrue(left.appears(within: 3))
      XCTAssertTrue(right.appears(within: 3))
      return right.frame.midX - left.frame.midX
    }
    let initial = spacing(from: 2017, to: 2025)
    timelineCommand("out", in: app)
    let zoomed = spacing(from: 2017, to: 2025)
    XCTAssertGreaterThan(zoomed, 0)
    XCTAssertLessThan(zoomed, initial - 1)
    let frame = rail.frame
    let start = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.4))
    let end = overview.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.4))
    end.press(forDuration: 0.1, thenDragTo: start)
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "1951", timeout: 5))
    assertSameBounds(rail.frame, frame)
    XCTAssertEqual(spacing(from: 1951, to: 1998), zoomed, accuracy: 1)
    end.tap()
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    assertSameBounds(rail.frame, frame)
    XCTAssertEqual(spacing(from: 2017, to: 2025), zoomed, accuracy: 1)
  }

  @MainActor private func openTimelineAt2017(_ app: XCUIApplication) -> (XCUIElement, XCUIElement) {
    let rail = openLibraryTimeline(app)
    let focus = app.staticTexts["timeline-focus"]
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2025", timeout: 5))
    timelineCommand("previous", in: app)
    XCTAssertTrue(focus.wait(for: \.label, toEqual: "2017", timeout: 3))
    return (rail, focus)
  }
}
