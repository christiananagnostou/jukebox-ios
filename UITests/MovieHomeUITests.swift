import XCTest

extension JukeboxUITests {
  @MainActor func testMovieHomeResumeSwipesAndKeepsDetailsSeparate() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--single-library", "--appearance-dark")
    openCollection("Movies", app: app)
    let first = app.buttons["media-item-tide"]
    let play = app.buttons["movie-resume-tide"]
    let player = app.descendants(matching: .any)["media-player"].firstMatch
    XCTAssertTrue(first.appears(within: 5))
    XCTAssertTrue(play.appears(within: 5))
    XCTAssertGreaterThanOrEqual(play.frame.width, 44)
    XCTAssertGreaterThanOrEqual(play.frame.height, 44)
    let frame = first.frame
    XCTAssertEqual(frame.height, 178, accuracy: 1)
    capture("movie-home-backdrop", app: app)
    swipeFeaturedCardLeft(app, frame: frame)
    let second = app.buttons["media-item-sand"]
    let resume = app.buttons["movie-resume-sand"]
    XCTAssertTrue(second.appears(within: 5))
    XCTAssertTrue(resume.appears(within: 5))
    XCTAssertEqual(second.frame.height, frame.height, accuracy: 1)
    XCTAssertEqual(second.frame.minY, frame.minY, accuracy: 1)
    XCTAssertFalse(player.exists)
    capture("movie-home-poster", app: app)
    let pages = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Watching")).firstMatch
    let target = try visibleFrame(pages, timeout: 5)
    XCTAssertGreaterThanOrEqual(target.width, 44)
    XCTAssertGreaterThanOrEqual(target.height, 44)
    XCTAssertTrue(hasValue("Page 2 of 2", in: pages))
    let window = app.frame
    let edge = app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: frame.maxX - window.minX, dy: target.midY - window.minY))
    let dotRadius: CGFloat = 3
    let stripWidth: CGFloat = 17 + 6 + 6
    edge.withOffset(CGVector(dx: dotRadius - stripWidth, dy: 0)).tap()
    XCTAssertTrue(play.appears(within: 5))
    XCTAssertTrue(hasValue("Page 1 of 2", in: pages))
    edge.withOffset(CGVector(dx: -dotRadius, dy: 0)).tap()
    XCTAssertTrue(resume.appears(within: 5))
    XCTAssertTrue(hasValue("Page 2 of 2", in: pages))
    tapControl(second)
    let detail = app.buttons["media-play"]
    XCTAssertTrue(detail.appears(within: 5))
    XCTAssertFalse(player.exists)
    tapControl(app.navigationBars.buttons["Back"].firstMatch)
    XCTAssertTrue(resume.appears(within: 5))
    tapControl(resume)
    XCTAssertTrue(player.appears(within: 15))
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
      .press(
        forDuration: 0.05,
        thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93)),
        withVelocity: .fast, thenHoldForDuration: 0)
    XCTAssertTrue(player.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.browseTabButtons["Home"].isSelected)
    XCTAssertFalse(detail.exists)
    XCTAssertTrue(app.buttons["media-all-newest"].appears(within: 5))
  }
}
