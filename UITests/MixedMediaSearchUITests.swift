import XCTest

extension JukeboxUITests {
  @MainActor func testMovieSearchGenreHitOpensAndReturnsWithoutAnEmptyState() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openCollection("Movies", app: app)
    let field = showSearchField(app)
    try await enterText("Drama\n", into: field, in: app, expecting: "Drama", verticalOffset: 0)
    assertSearchKeyboardDismissed(app)
    let genre = app.buttons["media-genre-Drama"]
    XCTAssertTrue(app.staticTexts["Genres"].appears(within: 6))
    XCTAssertTrue(genre.appears(within: 5))
    XCTAssertTrue(app.descendants(matching: .any)["Loading library"].firstMatch.waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.buttons["search-recovery"].exists)
    capture("movie-search-genre", app: app)
    tapControl(genre)
    let movie = app.buttons["media-item-alps"]
    XCTAssertTrue(movie.appears(within: 5))
    XCTAssertTrue(app.buttons["media-item-sand"].appears(within: 5))
    XCTAssertFalse(app.buttons["media-item-tide"].exists)
    edgeBack(app, leaving: movie, from: app.navigationBars["Drama"], returningTo: genre)
    XCTAssertEqual(field.value as? String, "Drama")
    XCTAssertFalse(app.buttons["search-recovery"].exists)
    XCTAssertTrue(app.browseTabButtons["Search"].isSelected)
  }
}
