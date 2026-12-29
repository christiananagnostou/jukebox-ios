import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor private func openNorthWindow(_ app: XCUIApplication) {
    let album = app.buttons["Open The quiet hours"].firstMatch
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    revealInBrowse(album, app: app)
    album.tap()
    let artist = app.buttons["North Window"]
    XCTAssertTrue(artist.waitForExistence(timeout: 6))
    artist.tap()
    let name = app.staticTexts["artist-heading"]
    XCTAssertTrue(name.waitForExistence(timeout: 6))
    XCTAssertEqual(name.label, "North Window")
  }

  @MainActor func testArtistPortraitGlassEdgesAndAlbumBack() throws {
    let app = launchPlaybackFixture()
    openNorthWindow(app)
    let scroll = app.scrollViews["artist-scroll"]
    let heading = app.staticTexts["artist-heading"]
    let highlight = scroll.buttons["artist-highlight-fixture-track-2"]
    XCTAssertTrue(highlight.waitForExistence(timeout: 6))
    let screen = app.frame
    let viewport = scroll.frame
    XCTAssertEqual(viewport.minY, screen.minY, accuracy: 1)
    XCTAssertEqual(viewport.maxY, screen.maxY, accuracy: 1)
    var rgb: [Int] = []
    let y = app.navigationBars.firstMatch.frame.maxY + 34
    for _ in 0..<5 {
      rgb = try screenColor(XCTUnwrap(app.screenshot().image.cgImage), screen: screen, y: y)
      if rgb[0] > rgb[2] + 25 { break }
    }
    XCTAssertGreaterThan(rgb[0], rgb[2] + 25)
    capture("artist-portrait", app: app)
    highlight.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    XCTAssertEqual(toggle.label, "Play")
    let mini = app.buttons["Open now playing"]
    let startingTitle = heading.frame
    var behindHeader = false
    var behindMini = false
    for step in 0..<12 {
      let headerY = app.navigationBars.firstMatch.frame.maxY
      let bottomY = mini.frame.minY
      if heading.frame.minY < headerY && heading.frame.midY < startingTitle.midY - 30 {
        behindHeader = true
      }
      for row in try browseRows(scroll)
      where row.id.hasPrefix("artist-highlight-") || row.label.hasPrefix("Open ") {
        if row.frame.minY < bottomY - 1 && row.frame.maxY > bottomY + 1 { behindMini = true }
      }
      if behindHeader && behindMini { break }
      dragBrowsePage(app, points: step.isMultiple(of: 2) ? -78 : -99)
    }
    XCTAssertTrue(behindHeader)
    XCTAssertTrue(behindMini)
    let shelf = scroll.scrollViews["artist-discography"]
    let release = shelf.buttons["Open The quiet hours"]
    let caption = shelf.buttons["album-caption-fixture-album"]
    revealInBrowse(caption, app: app)
    capture("artist-discography", app: app)
    XCTAssertTrue(caption.waitForExistence(timeout: 5))
    XCTAssertLessThanOrEqual(caption.frame.maxY, mini.frame.minY)
    XCTAssertTrue(caption.isHittable)
    XCTAssertTrue(caption.label.contains("1998"))
    XCTAssertEqual(release.frame.width, release.frame.height, accuracy: 1)
    XCTAssertGreaterThan(caption.frame.minY, release.frame.maxY)
    let next = shelf.buttons["Open Small hours, wide skies"]
    XCTAssertEqual(next.frame.minY, release.frame.minY, accuracy: 1)
    XCTAssertGreaterThan(next.frame.minX, release.frame.maxX)
    let anchor = release.frame.midY
    let label = release.label
    release.tap()
    XCTAssertTrue(app.staticTexts["album-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["album-heading"].label, String(label.dropFirst(5)))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(release.waitForExistence(timeout: 5))
    let restored = release.frame.midY
    XCTAssertEqual(restored, anchor, accuracy: 2)
    XCTAssertEqual(toggle.label, "Play")
    let play = shelf.buttons["Play The quiet hours"]
    XCTAssertGreaterThanOrEqual(play.frame.width + 1e-9, 44)
    XCTAssertGreaterThanOrEqual(play.frame.height + 1e-9, 44)
    play.tap()
    XCTAssertTrue(app.staticTexts["mini-title"].wait(for: \.label, toEqual: "First light", timeout: 5))
    XCTAssertTrue(release.isHittable)
    XCTContext.runActivity(
      named:
        "Artist portrait rgb=\(rgb) viewport=\(viewport.minY),\(viewport.maxY) anchor=\(anchor),\(restored)"
    ) { _ in }
    let related = scroll.scrollViews["artist-similar"].buttons["similar-artist-fixture-artist-1"]
    revealInBrowse(related, app: app)
    capture("artist-similar", app: app)
    related.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].wait(for: \.label, toEqual: "Mira Sol", timeout: 6))
  }

  @MainActor func testArtistMostPlayedOrderPlayShuffleAndAllSongs() throws {
    let app = launchPlaybackFixture()
    openNorthWindow(app)
    let scroll = app.scrollViews["artist-scroll"]
    XCTAssertTrue(scroll.staticTexts["Your most played"].waitForExistence(timeout: 6))
    let expected = [
      "fixture-track-2", "fixture-album-6-track-1", "fixture-track-0",
      "fixture-album-12-track-3", "fixture-album-18-track-0",
    ]
    let rows = try browseRows(scroll).filter { $0.id.hasPrefix("artist-highlight-") }
    XCTAssertEqual(rows.map(\.id), expected.map { "artist-highlight-" + $0 })
    let play = app.buttons["artist-play"]
    func waitLabel(_ element: XCUIElement, _ value: String) {
      expectation(for: NSPredicate(format: "label == %@", value), evaluatedWith: element)
      waitForExpectations(timeout: 6)
    }
    play.tap()
    waitLabel(play, "Pause artist")
    waitLabel(app.staticTexts["mini-title"], "Slow current")
    play.tap()
    waitLabel(app.buttons["mini-toggle"], "Play")
    app.buttons["artist-shuffle"].tap()
    waitLabel(play, "Pause artist")
    play.tap()
    waitLabel(app.buttons["mini-toggle"], "Play")
    let song = scroll.buttons["artist-highlight-fixture-track-0"]
    revealInBrowse(song, app: app)
    song.tap()
    waitLabel(app.staticTexts["mini-title"], "First light")
    app.buttons["mini-toggle"].tap()
    let all = app.buttons["artist-all-songs"]
    revealInBrowse(all, app: app, up: false)
    all.tap()
    XCTAssertTrue(app.buttons["song-fixture-track-0"].firstMatch.waitForExistence(timeout: 6))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(scroll.staticTexts["Your most played"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }

  @MainActor func testTrackOnlyArtistInLibraryAndSearchPlaysCreditedAppearance() throws {
    let app = launchPlaybackFixture()
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Artists"].tap()
    let guest = app.buttons["artist-fixture-track-guest"].firstMatch
    for _ in 0..<4 where !guest.isHittable { app.swipeUp() }
    XCTAssertTrue(guest.isHittable)
    guest.tap()
    let songsHeading = app.scrollViews["artist-scroll"].staticTexts["Songs"]
    XCTAssertTrue(songsHeading.waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Your most played"].exists)
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let fallback = try screenColor(
      image, screen: app.frame, y: app.navigationBars.firstMatch.frame.maxY + 34)
    XCTAssertLessThanOrEqual(fallback.max()! - fallback.min()!, 4)
    XCTAssertTrue((22...55).contains(fallback[0]), "Expected a charcoal portrait backdrop, got \(fallback)")
    capture("artist-without-portrait", app: app)
    XCTAssertTrue(app.staticTexts["Appears On"].waitForExistence(timeout: 5))
    let first = app.buttons["song-fixture-album-1-track-0"]
    let second = app.buttons["song-fixture-album-1-track-1"]
    XCTAssertTrue(first.exists)
    XCTAssertTrue(second.exists)
    XCTAssertFalse(app.buttons["song-fixture-album-1-track-2"].exists)
    openSearch(app)
    app.textFields["global-search-field"].firstMatch.typeText("Juniper Brass\n")
    XCTAssertTrue(guest.waitForExistence(timeout: 5))
    guest.tap()
    XCTAssertTrue(second.waitForExistence(timeout: 5))
    revealInBrowse(second, app: app)
    XCTAssertTrue(second.isHittable)
    second.tap()
    let player = app.buttons["Open now playing"]
    XCTAssertTrue(player.waitForExistence(timeout: 6))
    let selected = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value BEGINSWITH %@", "A place to return,"), object: player)
    XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed)
    player.tap()
    let toggle = app.buttons["player-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 6))
    XCTAssertEqual(toggle.label, "Pause")
  }

  @MainActor func testAlbumArtistAndDirectPlayerIdentityJourney() throws {
    let app = launchFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    app.buttons["Open The quiet hours"].tap()
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["album-track-number-fixture-track-0"].label, "1")
    XCTAssertEqual(app.staticTexts["album-track-duration-fixture-track-0"].label, "Duration: 0:18")
    let first = app.buttons["song-fixture-track-0"]
    let second = app.buttons["song-fixture-track-1"]
    XCTAssertLessThanOrEqual(second.frame.minY - first.frame.minY, 57)
    XCTAssertGreaterThanOrEqual(first.frame.height, 44)
    capture("detail-numbered-album", app: app)
    app.buttons["Play album"].tap()
    let miniToggle = app.buttons["mini-toggle"]
    XCTAssertTrue(miniToggle.waitForExistence(timeout: 5))
    if miniToggle.label == "Pause" { miniToggle.tap() }
    let currentTitle = app.staticTexts["mini-title"].label
    app.buttons["Open now playing"].tap()
    let albumLink = app.buttons["player-open-album"]
    XCTAssertTrue(albumLink.waitForExistence(timeout: 4))
    XCTAssertGreaterThanOrEqual(albumLink.frame.height, 44)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("detail-linked-player", app: app)
    albumLink.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["close-player"].exists)
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.buttons["Albums"].waitForExistence(timeout: 3))
    app.buttons["Open now playing"].tap()
    let artist = app.buttons["player-artist-fixture-artist-0"]
    XCTAssertTrue(artist.waitForExistence(timeout: 4))
    XCTAssertGreaterThanOrEqual(artist.frame.height, 44)
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "North Window")
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    app.buttons["artist-all-songs"].tap()
    XCTAssertTrue(app.buttons["Play First light"].firstMatch.waitForExistence(timeout: 5))
    capture("detail-artist-songs", app: app)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 3))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Artists"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["mini-title"].label, currentTitle)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["album-heading"].label, "The quiet hours")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    openSoundtrack(app, timeout: 3)
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    app.buttons["Play album"].tap()
    XCTAssertTrue(app.buttons["mini-toggle"].waitForExistence(timeout: 5))
    if app.buttons["mini-toggle"].label == "Pause" { app.buttons["mini-toggle"].tap() }
    app.buttons["Open now playing"].tap()
    let artists = app.buttons["player-artists"]
    let credits = app.buttons.matching(
      NSPredicate(format: "identifier IN %@", ["player-artists", "player-artist-fixture-artist-2"])
    ).firstMatch
    XCTAssertTrue(credits.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    XCTAssertTrue(app.buttons["player-more"].isHittable)
    capture("detail-multiple-player-artists", app: app)
    if artists.exists {
      artists.tap()
      XCTAssertTrue(app.buttons["The Lantern Quartet"].waitForExistence(timeout: 4))
      app.buttons["Étienne Marchand"].tap()
    } else {
      let secondArtist = app.buttons["player-artist-fixture-artist-3"]
      XCTAssertTrue(secondArtist.isHittable)
      secondArtist.tap()
    }
    XCTAssertTrue(app.staticTexts["artist-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "Étienne Marchand")
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }

  @MainActor func testAlbumGradientFollowsOpenedCoverWhileAnotherAlbumIsPaused() throws {
    continueAfterFailure = false
    let app = makeApp()
    app.launchArguments = ["--fixture", "--muted", transportArgument]
    app.launchEnvironment["JUKEBOX_THEME_FIXTURE"] = UUID().uuidString
    app.launch()
    defer { app.terminate() }

    func changeSwitch(_ id: String, to enabled: Bool) {
      let control = app.switches[id].firstMatch
      XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTAssertTrue(hasValue(enabled ? "0" : "1", in: control))
      control.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      XCTAssertTrue(hasValue(enabled ? "1" : "0", in: control))
    }

    openAccountAction("settings-theme", in: app)
    changeSwitch("theme-mesh", to: false)
    changeSwitch("theme-album-colors", to: false)
    returnToSettings(in: app)
    closeSettings(in: app)

    let home = app.scrollViews["home-scroll"]
    let play = home.buttons["Play The quiet hours"]
    XCTAssertTrue(play.waitForExistence(timeout: 8))
    revealInBrowse(play, app: app)
    play.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let playingTitle = app.staticTexts["mini-title"].label
    let cool = home.buttons["Open The quiet hours"]
    revealInBrowse(cool, app: app)
    cool.tap()

    func check(_ title: String, color: String, accepts: ([Int]) -> Bool) throws {
      let heading = app.staticTexts["album-heading"]
      XCTAssertTrue(heading.waitForExistence(timeout: 5))
      XCTAssertEqual(heading.label, title)
      let screen = app.frame
      let upper = app.navigationBars.firstMatch.frame.maxY + 25
      let lower = app.buttons["album-play"].frame.maxY + 8
      let deadline = Date().addingTimeInterval(5)
      var hero = [Int]()
      var tracks = [Int]()
      repeat {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        hero = try screenColor(image, screen: screen, y: upper)
        tracks = try screenColor(image, screen: screen, y: lower)
      } while !accepts(hero) && Date() < deadline
      XCTContext.runActivity(named: "Album palette \(color) hero=\(hero) tracks=\(tracks)") { _ in }
      XCTAssertTrue(accepts(hero), "Unexpected album color \(hero)")
      XCTAssertLessThanOrEqual((tracks.max() ?? 255) - (tracks.min() ?? 0), 3)
      XCTAssertEqual(app.staticTexts["mini-title"].label, playingTitle)
      XCTAssertEqual(toggle.label, "Play")
      capture("album-gradient-" + color, app: app)
    }

    XCTAssertTrue(app.buttons["album-play"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
    try check("The quiet hours", color: "disabled") { ($0.max() ?? 255) - ($0.min() ?? 0) <= 2 }
    tapControl(app.navigationBars.buttons["BackButton"].firstMatch)
    openAccountAction("settings-theme", in: app)
    changeSwitch("theme-album-colors", to: true)
    XCTAssertTrue(hasValue("0", in: app.switches["theme-mesh"].firstMatch))
    returnToSettings(in: app)
    closeSettings(in: app)
    revealInBrowse(cool, app: app)
    cool.tap()
    try check("The quiet hours", color: "cool") { $0[0] - $0[2] <= -5 }
    openSearch(app)
    let field = app.textFields["global-search-field"]
    field.typeText("A field guide\n")
    let albums = app.buttons["search-filter-Albums"]
    XCTAssertTrue(albums.waitForExistence(timeout: 5))
    albums.tap()
    let warm = app.buttons["Open A field guide to distant weather"].firstMatch
    XCTAssertTrue(warm.waitForExistence(timeout: 5))
    warm.tap()
    try check("A field guide to distant weather", color: "warm") { $0[0] - $0[2] >= 10 }
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.buttons["Clear search"].tap()
    field.typeText("Soft geometry\n")
    let missing = app.buttons["Open Soft geometry"].firstMatch
    XCTAssertTrue(missing.waitForExistence(timeout: 5))
    missing.tap()
    try check("Soft geometry", color: "neutral") { abs($0[0] - $0[2]) <= 2 }
  }

  @MainActor func testAlbumTracksScrollBehindBothBarsAndLastTrackPlays() throws {
    let app = launchPlaybackFixture(longAlbum: true)
    openSearch(app)
    app.textFields["global-search-field"].typeText("After the last train\n")
    app.buttons["search-filter-Albums"].tap()
    let album = app.buttons["Open After the last train"].firstMatch
    XCTAssertTrue(album.waitForExistence(timeout: 6))
    album.tap()
    let scroll = app.scrollViews["album-scroll"]
    let first = scroll.buttons["song-fixture-album-3-track-0"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    XCTAssertTrue(first.isHittable)
    first.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let viewport = scroll.frame
    XCTAssertEqual(viewport.minY, app.frame.minY, accuracy: 1)
    XCTAssertEqual(viewport.maxY, app.frame.maxY, accuracy: 1)
    let header = app.navigationBars.firstMatch.frame.maxY
    let mini = app.buttons["Open now playing"].frame.minY
    var topRow: String?
    var bottomRow: String?
    for step in 0..<12 {
      for row in try browseRows(scroll) where row.id.hasPrefix("song-fixture-album-3-track-") {
        if row.frame.minY < header - 2 && row.frame.maxY > header + 2 { topRow = row.id }
        if row.frame.minY < mini - 2 && row.frame.maxY > mini + 2 { bottomRow = row.id }
      }
      if topRow != nil && bottomRow != nil { break }
      dragBrowsePage(app, points: step.isMultiple(of: 2) ? -137 : -159)
    }
    let top = try XCTUnwrap(topRow)
    let bottom = try XCTUnwrap(bottomRow)
    XCTContext.runActivity(
      named:
        "Album edges viewport=\(viewport.minY),\(viewport.maxY) header=\(header) mini=\(mini) upper=\(top) lower=\(bottom)"
    ) { _ in }
    capture("album-tracks-glass", app: app)
    let last = scroll.buttons["song-fixture-album-3-track-17"]
    for _ in 0..<10 {
      if last.exists, !last.frame.isEmpty, last.frame.midY > header, last.frame.maxY <= mini,
        last.isHittable
      {
        break
      }
      dragBrowsePage(app, points: -220)
    }
    XCTAssertTrue(last.isHittable)
    XCTAssertLessThanOrEqual(last.frame.maxY, mini)
    last.tap()
    let title = app.staticTexts["mini-title"]
    XCTAssertTrue(title.wait(for: \.label, toEqual: "Night train · Variation 14", timeout: 5))
    XCTAssertEqual(toggle.label, "Pause")
    toggle.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(album.waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.label, "Play")
  }

  @MainActor func testSongMenuSlideQueuesOnlyTheReleasedAction() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    tapControl(app.browseTabButtons["Library"])
    tapControl(app.buttons["music-category-Songs"])
    let song = app.collectionViews["music-collection"].buttons["song-fixture-track-0"]
    XCTAssertTrue(song.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let center = song.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.press(forDuration: 0.85)
    let append = app.buttons["Add to queue"]
    XCTAssertTrue(append.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let frame = append.frame
    capture("library-song-hold", app: app, screen: true)
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.12)).tap()
    XCTAssertTrue(append.waitForNonExistence(timeout: 4))
    XCTAssertFalse(app.buttons["queue-undo"].exists)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")

    let target = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY))
    center.press(forDuration: 0.85, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.15)
    XCTAssertTrue(app.buttons["queue-undo"].appears(within: 4))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    let list = openPlayerQueue(app)
    let summary = list.descendants(matching: .any)["queue-summary"].firstMatch
    XCTAssertTrue(summary.appears(within: 4))
    XCTAssertTrue(summary.label.contains("Song 1 of 5"), summary.label)
    let copies = list.buttons.matching(identifier: "queue-song-fixture-track-0")
    XCTAssertEqual(copies.count, 2)
    XCTAssertGreaterThan(copies.element(boundBy: 1).frame.midY, list.buttons["queue-song-fixture-track-3"].frame.midY)
  }

  @MainActor func testCompactAlbumActionsAndEntityMetadata() throws {
    let app = launchPlaybackFixture()
    openQuietHours(app)
    let first = app.buttons["song-fixture-track-0"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    XCTAssertTrue(first.isHittable, "Compact default keeps the first track reachable immediately")
    let play = app.buttons["album-play"]
    let favorite = app.buttons["album-favorite"]
    let shuffle = app.buttons["album-shuffle"]
    let actions = app.buttons["album-actions"]
    for control in [play, favorite, shuffle, actions] {
      XCTAssertTrue(control.isHittable)
      XCTAssertGreaterThanOrEqual(control.frame.height + 0.000001, 44)
      XCTAssertGreaterThanOrEqual(control.frame.width + 0.000001, 44)
    }
    XCTAssertEqual(favorite.label, "Add to favorites")
    favorite.tap()
    let saved = NSPredicate(
      format: "label == %@ AND value != %@", "Remove from favorites", "Saving")
    expectation(for: saved, evaluatedWith: favorite)
    waitForExpectations(timeout: 5)
    favorite.tap()
    expectation(
      for: NSPredicate(format: "label == %@ AND value != %@", "Add to favorites", "Saving"),
      evaluatedWith: favorite)
    waitForExpectations(timeout: 5)
    app.buttons["Album details"].tap()
    XCTAssertTrue(app.staticTexts["Release year"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.staticTexts["1998"].exists)
    XCTAssertTrue(app.staticTexts["music-overview"].exists)
    XCTAssertFalse(app.staticTexts["Born"].exists)
    capture("album-compact-details", app: app, screen: true)
    app.buttons["Album details"].tap()
    app.buttons["song-actions-fixture-track-0"].tap()
    app.buttons["Track information"].tap()
    XCTAssertTrue(app.staticTexts["FLAC"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["Original file"].exists)
    XCTAssertTrue(app.staticTexts["48.0 kHz"].exists)
    app.buttons["close-track-information"].tap()
    shuffle.tap()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause album", timeout: 5))
    play.tap()
    XCTAssertEqual(play.label, "Play album")
    let title = app.staticTexts["mini-title"].label
    actions.tap()
    XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 3))
    capture("album-actions", app: app, screen: true)
    app.buttons["Play next"].tap()
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play", "Enqueue preserves explicit pause")
    let queue = openPlayerQueue(app)
    let summary = queue.descendants(matching: .any).matching(identifier: "queue-summary").firstMatch
    XCTAssertTrue(summary.waitForExistence(timeout: 5))
    XCTAssertTrue(summary.label.contains("Song 1 of 8"), summary.label)
    capture("album-enqueued", app: app)
    chooseQueueAction("Search queue", in: app)
    let query = app.textFields["queue-search-field"]
    for track in ["First light", "A place to return", "Slow current", "Still here"] {
      XCTAssertTrue(query.wait(for: \.isHittable, toEqual: true, timeout: 4))
      XCTAssertTrue(searchKeyboard(app, wait: true).exists)
      query.typeText(track + "\n")
      XCTAssertTrue(summary.wait(for: \.label, toEqual: "2 matches", timeout: 5), track)
      let copies = queue.buttons.matching(NSPredicate(format: "label CONTAINS %@", track))
      XCTAssertTrue(copies.element(boundBy: 1).waitForExistence(timeout: 4), track)
      XCTAssertEqual(copies.count, 2, track)
      if track != "Still here" { app.buttons["Clear search"].tap() }
    }
    app.buttons["queue-search-close"].tap()
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    closePlayerQueue(app)
    app.buttons["North Window"].tap()
    let information = app.buttons["artist-information"]
    XCTAssertTrue(information.waitForExistence(timeout: 5))
    information.tap()
    XCTAssertTrue(app.staticTexts["music-overview"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Release year"].exists)
    XCTAssertFalse(app.staticTexts["Released"].exists)
    XCTAssertFalse(app.staticTexts["Born"].exists)
    XCTAssertFalse(app.staticTexts["Formed"].exists)
    capture("artist-entity-information", app: app, screen: true)
    app.buttons["close-artist-information"].tap()
  }
}
