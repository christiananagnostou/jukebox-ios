import XCTest

extension JukeboxUITests {
  @MainActor func testPhotoLibraryOpenedBeforeHomeCanRevealTheContainingFolder() {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let library = app.browseTabButtons["Library"]
    tapControl(library)
    openCollection("Photos", app: app)
    XCTAssertTrue(library.isSelected)
    let sea = app.buttons["media-item-sea"]
    XCTAssertTrue(waitForButton(sea, in: app, timeout: 5))
    sea.press(forDuration: 0.85)
    tapControl(app.buttons["Show in folder"])
    let coast = app.navigationBars["Coast"]
    XCTAssertTrue(coast.appears(within: 5))
    XCTAssertTrue(app.buttons["photo-pin-shore"].appears(within: 5))
    edgeBack(app, leaving: coast, returningTo: app.buttons["photo-tab-All"])
    XCTAssertTrue(library.isSelected)
  }

  @MainActor func testBookTitleSearchReordersWordsAndRecoversATransposition() async throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    openCollection("Books", app: app)
    let field = showSearchField(app)
    let term = "shoers distant"
    try await enterText(term + "\n", into: field, in: app, expecting: term, verticalOffset: 0)
    assertSearchKeyboardDismissed(app)
    let book = app.buttons["media-item-coast"]
    XCTAssertTrue(waitForButton(book, in: app, timeout: 6))
    XCTAssertFalse(app.buttons["media-item-signal"].exists)
    XCTAssertFalse(app.buttons["search-recovery"].exists)
    XCTAssertEqual(field.value as? String, term)
    capture("book-title-search", app: app)
  }

  @MainActor func testBookSearchAuthorOpensScopedTitlesAndKeepsTheTerm() async throws {
    continueAfterFailure = false
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    openCollection("Books", app: app)
    let field = showSearchField(app)
    try await enterText("Rowan\n", into: field, in: app, expecting: "Rowan", verticalOffset: 0)
    assertSearchKeyboardDismissed(app)
    let author = app.buttons["media-credit-Authors-A. Rowan"]
    XCTAssertTrue(app.staticTexts["Authors"].appears(within: 6))
    XCTAssertTrue(waitForButton(author, in: app, timeout: 5))
    XCTAssertFalse(app.buttons["search-recovery"].exists)
    let first = app.buttons["media-item-coast"]
    XCTAssertTrue(first.appears(within: 5))
    capture("book-search-author", app: app)
    tapControl(author)
    XCTAssertTrue(first.appears(within: 5))
    XCTAssertTrue(app.buttons["media-item-fieldwork"].appears(within: 5))
    XCTAssertFalse(app.buttons["media-item-signal"].exists)
    edgeBack(app, from: app.navigationBars["A. Rowan"], returningTo: author)
    XCTAssertTrue(first.appears(within: 5))
    XCTAssertEqual(field.value as? String, "Rowan")
    XCTAssertTrue(app.browseTabButtons["Search"].isSelected)
  }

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
