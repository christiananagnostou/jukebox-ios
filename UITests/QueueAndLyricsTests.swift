import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor private func revealQueueRemoval(_ row: XCUIElement, in app: XCUIApplication) -> XCUIElement {
    let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
    start.press(
      forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: -110, dy: 0)),
      withVelocity: .slow, thenHoldForDuration: 0.15)
    let remove = app.buttons["Remove from queue"].firstMatch
    XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(remove.label, "Remove from queue")
    return remove
  }

  @MainActor func testQueueSwipeRemovalContrastAndUndo() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    app.buttons["Open now playing"].tap()
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 5))
    queue.tap()
    let row = app.buttons["queue-upcoming-1"]
    XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let title = row.label
    let remove = revealQueueRemoval(row, in: app)
    capture("queue-swipe-remove-dark", app: app, screen: true)
    let image = try XCTUnwrap(remove.screenshot().image.cgImage)
    let bounds = CGRect(origin: .zero, size: remove.frame.size)
    let colors = try stride(from: bounds.width * 0.15, to: bounds.width * 0.85, by: 1).map {
      try screenColor(image, screen: bounds, xOffset: $0, y: bounds.midY)
    }
    XCTAssertGreaterThan(
      colors.filter { $0[0] > max($0[1], $0[2]) + 70 }.count, colors.count / 3,
      "Remove needs a distinct destructive fill, even with a white player tint")
    XCTAssertTrue(colors.contains { color in color.allSatisfy { $0 > 170 } }, "Missing light trash symbol")
    remove.tap()
    let undo = app.buttons["queue-edit-undo"]
    XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertNotEqual(row.label, title)
    XCTAssertEqual(undo.label, "Undo queue edit")
    XCTAssertGreaterThanOrEqual(undo.frame.height + 0.01, 44)
    capture("queue-swipe-undo", app: app)
    undo.tap()
    XCTAssertTrue(row.wait(for: \.label, toEqual: title, timeout: 4))
    tapControl(app.buttons["queue-options-2"])
    tapControl(app.buttons["Move up"])
    XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(row.label.contains("Slow current"))
    undo.tap()
    XCTAssertTrue(row.wait(for: \.label, toEqual: title, timeout: 4))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    chooseQueueAction("Reorder songs", in: app)
    tapControl(app.buttons["queue-reorder-done"])
    chooseQueueAction("Save to playlist", in: app)
    XCTAssertTrue(app.navigationBars["Add to playlist"].appears(within: 5))
    tapControl(app.buttons["Cancel"])
    XCTAssertTrue(app.navigationBars["Add to playlist"].waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["queue-actions"].wait(for: \.label, toEqual: "All songs", timeout: 5))
    let successor = app.buttons["queue-song-fixture-track-1"]
    let later = app.buttons["queue-song-fixture-track-2"]
    XCTAssertTrue(later.wait(for: \.isHittable, toEqual: true, timeout: 4))
    later.press(forDuration: 0.85)
    tapControl(app.buttons["Play next"])
    XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertLessThan(later.frame.midY, successor.frame.midY)
    undo.tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
    XCTAssertLessThan(successor.frame.midY, later.frame.midY)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    successor.press(forDuration: 0.85)
    XCTAssertTrue(remove.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertFalse(app.buttons["Play next"].exists, "The next song already occupies that spot")
  }

  @MainActor func testCurrentQueueRemovalAndUndoWithAndWithoutASuccessor() throws {
    let app = launchPlaybackFixture()
    openQuietHours(app)
    for index in 0...1 {
      tapControl(app.buttons["song-actions-fixture-track-\(index)"])
      tapControl(app.buttons["Add to queue"])
      XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.label, toEqual: "Play", timeout: 5))
    }
    let list = openPlayerQueue(app)
    let first = list.buttons["queue-song-fixture-track-0"]
    let second = list.buttons["queue-song-fixture-track-1"]
    let undo = app.buttons["queue-edit-undo"]
    func remove(_ row: XCUIElement) {
      XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
      revealQueueRemoval(row, in: app).tap()
      XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    XCTAssertTrue(second.appears(within: 5))
    XCTAssertEqual(first.value as? String, "Paused")
    remove(first)
    XCTAssertTrue(undo.appears(within: 5))
    XCTAssertEqual(second.value as? String, "Paused")
    tapControl(undo)
    XCTAssertTrue(first.appears(within: 5))
    XCTAssertLessThan(first.frame.midY, second.frame.midY)
    XCTAssertEqual(first.value as? String, "Queued")
    XCTAssertEqual(second.value as? String, "Paused")
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("queue-undo-kept-successor", app: app)

    remove(first)
    remove(second)
    XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(app.buttons["player-toggle"].exists)
    XCTAssertGreaterThanOrEqual(undo.frame.height + 0.01, 44)
    capture("queue-undo-empty", app: app)
    undo.tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["player-toggle"].wait(for: \.label, toEqual: "Play", timeout: 5))
    XCTAssertEqual(currentPlayerTitle(app), "A place to return")
  }

  @MainActor func testAlbumPlayerQueue() async throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--hold-album")
    let open = app.buttons["Open The quiet hours"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    capture("library", app: app)
    open.tap()
    let album = app.scrollViews["album-scroll"]
    let playAlbum = album.buttons["album-play"]
    XCTAssertTrue(playAlbum.waitForExistence(timeout: 5))
    XCTAssertEqual(playAlbum.label, "Play album")
    XCTAssertEqual(album.buttons.matching(songPlayButton).count, 0)
    XCTAssertFalse(playAlbum.isEnabled)
    let before = playAlbum.frame
    capture("album-loading", app: app)
    releaseListing(in: app)
    let first = album.buttons["song-fixture-track-0"]
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    XCTAssertEqual(first.label, "Play First light")
    XCTAssertTrue(playAlbum.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    let delta = playAlbum.frame.minY - before.minY
    print("Loading geometry delta: \(delta) pt")
    XCTAssertEqual(delta, 0, accuracy: 0)
    capture("album-ready", app: app)
    playAlbum.tap()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 8))
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    let target = try await settledControlFrame(app.buttons["mini-toggle"], in: app, timeout: 5)
    XCTAssertGreaterThanOrEqual(target.width, 44)
    XCTAssertGreaterThanOrEqual(target.height, 44)
    capture("mini-player-ready", app: app)
    mini.tap()
    let pause = app.buttons["player-toggle"]
    XCTAssertTrue(pause.waitForExistence(timeout: 8))
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    capture("player-playing", app: app)
    pause.tap()
    XCTAssertEqual(pause.label, "Play")
    let title = app.buttons["player-open-album"].label
    let paused = try XCTUnwrap(["First light", "A place to return", "Slow current", "Still here"]
      .first { title == "Open album for " + $0 })
    capture("player-paused", app: app)
    let transport = pause.frame
    app.buttons["player-queue"].tap()
    let row = app.buttons["queue-upcoming-1"]
    XCTAssertTrue(row.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let compactTransport = pause.frame
    XCTAssertEqual(compactTransport.midX, transport.midX, accuracy: 1)
    XCTAssertGreaterThanOrEqual(compactTransport.height, 44)
    XCTAssertGreaterThanOrEqual(compactTransport.width, 44)
    XCTAssertLessThan(compactTransport.height, transport.height)
    XCTAssertTrue(app.sliders["Playback position"].isHittable)
    let thumbnail = app.buttons["player-thumbnail"]
    func headerFrame(_ control: XCUIElement) throws -> CGRect {
      XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 4))
      let snapshot = try control.snapshot()
      XCTAssertFalse(snapshot.label.isEmpty)
      XCTAssertGreaterThanOrEqual(snapshot.frame.width + 1e-9, 44)
      XCTAssertGreaterThanOrEqual(snapshot.frame.height + 1e-9, 44)
      return snapshot.frame
    }
    let artwork = try headerFrame(thumbnail)
    let identity = try headerFrame(app.buttons["player-open-album"])
    let favorite = try headerFrame(app.buttons["player-favorite"])
    XCTAssertEqual(app.buttons["player-open-album"].label, title)
    XCTAssertEqual(artwork.midY, identity.midY, accuracy: 1)
    let utilities = app.otherElements["player-utilities"].frame
    XCTAssertEqual(favorite.midY, utilities.midY, accuracy: 1)
    XCTAssertEqual(utilities.maxX, favorite.maxX, accuracy: 1)
    let queue = try headerFrame(app.buttons["player-queue"])
    XCTAssertEqual(queue.maxX, favorite.minX, accuracy: 1)
    XCTAssertEqual(queue.width, favorite.width, accuracy: 1)
    XCTAssertGreaterThan(favorite.minY, identity.maxY)
    XCTAssertLessThanOrEqual(artwork.maxX, identity.minX)
    XCTAssertGreaterThan(identity.maxX, favorite.minX)
    capture("queue-inline", app: app)
    app.buttons["queue-options-1"].tap()
    app.buttons["Remove from queue"].tap()
    let undo = app.buttons["queue-edit-undo"]
    XCTAssertTrue(undo.waitForExistence(timeout: 4))
    XCTAssertFalse(row.label.contains("A place to return"))
    undo.tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
    XCTAssertTrue(row.label.contains("A place to return"))
    XCTAssertEqual(pause.label, "Play")
    let list = showQueueHistory(app)
    XCTAssertTrue(list.staticTexts["A place to return"].waitForExistence(timeout: 5))
    XCTAssertEqual(pause.frame, compactTransport)
    let current = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", paused)).firstMatch
    XCTAssertEqual(current.value as? String, "Paused")
    XCTAssertGreaterThanOrEqual(current.frame.height, 44)
    XCTAssertTrue(current.label.contains("Duration: 0:18"))
    capture("queue", app: app)
    thumbnail.tap()
    let cover = app.buttons["player-cover"]
    XCTAssertTrue(cover.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(app.otherElements["player-stage"].waitForExistence(timeout: 4))
    let mode = app.buttons["player-timeline-mode"]
    XCTAssertTrue(mode.wait(for: \.isHittable, toEqual: true, timeout: 5))
    mode.tap()
    let albumPosition = app.sliders["Album position"]
    XCTAssertTrue(albumPosition.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let bounds = CGRect(origin: .zero, size: albumPosition.frame.size)
    let native = UISlider(frame: bounds)
    let track = native.trackRect(forBounds: bounds)
    func center(_ fraction: CGFloat) -> CGFloat {
      native.thumbRect(forBounds: bounds, trackRect: track, value: Float(fraction)).midX
    }
    func dragAlbumThumb(to target: CGFloat) {
      func thumb(_ fraction: CGFloat) -> XCUICoordinate {
        albumPosition.coordinate(withNormalizedOffset: CGVector(dx: center(fraction) / bounds.width, dy: 0.5))
      }
      let start = thumb(albumPosition.normalizedSliderPosition)
      start.press(forDuration: 0.12, thenDragTo: thumb(target), withVelocity: .slow, thenHoldForDuration: 0.25)
    }
    let titleLink = app.buttons["player-open-album"]
    let elapsed = app.staticTexts["player-elapsed"]
    func checkCursor() throws {
      let image = try XCTUnwrap(albumPosition.screenshot().image.cgImage)
      let fraction = albumPosition.normalizedSliderPosition
      let expected = center(fraction)
      let thumb = try stride(from: expected - 30, through: expected + 30, by: 1).filter { x in
        try screenColor(image, screen: bounds, xOffset: x, y: track.midY - 6).allSatisfy { $0 > 250 }
      }
      let first = try XCTUnwrap(thumb.first)
      let last = try XCTUnwrap(thumb.last)
      XCTAssertEqual((first + last) / 2, expected, accuracy: 1)
      XCTAssertEqual(Double(try XCTUnwrap(Int(elapsed.label.dropFirst(2)))), 72 * fraction, accuracy: 1)
    }
    dragAlbumThumb(to: 0.47)
    capture("player-album-boundary", app: app)
    XCTAssertTrue(titleLink.wait(for: \.label, toEqual: "Open album for A place to return", timeout: 5))
    try checkCursor()
    let image = try XCTUnwrap(albumPosition.screenshot().image.cgImage)
    for fraction: CGFloat in [0.25, 0.5, 0.75] {
      func brightness(_ offset: CGFloat) throws -> Int {
        try screenColor(image, screen: bounds, xOffset: center(fraction) + offset, y: track.midY).reduce(0, +)
      }
      let contrast = try min(abs(brightness(-3) - brightness(0)), abs(brightness(3) - brightness(0)))
      XCTAssertGreaterThan(contrast, 72, "Missing divider at the native thumb center for \(fraction)")
    }
    dragAlbumThumb(to: 0.6)
    XCTAssertTrue(
      mode.wait(for: \.label, toEqual: "Album · 4 tracks", timeout: 3),
      "Slider did not exit the drag preview. \(mode.label), \(String(describing: albumPosition.value))")
    XCTAssertTrue(
      titleLink.wait(for: \.label, toEqual: "Open album for Slow current", timeout: 5),
      "After scrubbing: \(titleLink.label), \(String(describing: albumPosition.value))")
    XCTAssertEqual(pause.label, "Play")
    XCTAssertTrue(albumPosition.isHittable)
    XCTAssertEqual(pause.frame, transport)
    let albumSecond = try XCTUnwrap(Int(elapsed.label.dropFirst(2)))
    capture("player-album-timeline", app: app)
    try checkCursor()
    mode.tap()
    XCTAssertTrue(app.sliders["Playback position"].waitForExistence(timeout: 3))
    XCTAssertEqual(elapsed.label, String(format: "0:%02d", albumSecond - 2 * 18))
    XCTAssertEqual(pause.label, "Play")
    app.buttons["player-more"].tap()
    app.buttons["Sleep timer"].tap()
    XCTAssertTrue(app.buttons["End of this song"].exists)
    app.buttons["End of this album"].tap()
    XCTAssertEqual(pause.label, "Play")
    app.buttons["player-more"].tap()
    XCTAssertTrue(app.buttons["Sleep timer · End of album"].waitForExistence(timeout: 4))
  }

  @MainActor func testQueuedPairShowsAnActiveSleepTimer() {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    let home = app.scrollViews["home-scroll"]
    let pair = home.buttons["discovery-play-both"]
    tapControl(pair)
    XCTAssertTrue(pair.wait(for: \.label, toEqual: "Pause", timeout: 8))
    tapControl(pair)
    XCTAssertTrue(pair.wait(for: \.label, toEqual: "Resume", timeout: 5))
    tapControl(app.buttons["Open now playing"])
    tapControl(app.buttons["player-more"])
    tapControl(app.buttons["Sleep timer"])
    tapControl(app.buttons["End of this album"])
    closePlayerQueue(app)
    let next = home.buttons["discovery-pair"]
    XCTAssertTrue(next.appears(within: 5))
    revealInBrowse(next, app: app)
    tapControl(next)
    let notice = app.staticTexts["next-album-outcome"]
    XCTAssertTrue(notice.appears(within: 5))
    XCTAssertEqual(notice.label, "The sleep timer stops playback after the current album.")
    let viewQueue = app.buttons["next-album-view"]
    XCTAssertTrue(waitForButton(viewQueue, in: app, timeout: 5))
    XCTAssertEqual(viewQueue.label, "View queue")
    capture("album-pair-sleep-timer", app: app)
  }

  @MainActor func testQueueSearchShowsOneMatchAndReturnsToCurrentSong() async throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    XCTAssertTrue(app.scrollViews["home-scroll"].waitForExistence(timeout: 8))
    let field = showSearchField(app)
    try await tapSettledField(field, in: app, verticalOffset: 0)
    field.typeText("After the last train\n")
    app.buttons["search-filter-Albums"].tap()
    let album = app.buttons["Open After the last train"].firstMatch
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    app.buttons["album-play"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    _ = try await settledControlFrame(toggle, in: app, timeout: 5)
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    app.buttons["Open now playing"].tap()
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 5))
    queue.tap()
    XCTAssertFalse(app.buttons["queue-search"].exists)
    chooseQueueAction("Search queue", in: app)
    let search = app.textFields["queue-search-field"]
    XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    XCTAssertFalse(app.navigationBars["Queue"].exists)
    let cancel = app.buttons["queue-search-close"]
    XCTAssertTrue(cancel.isHittable)
    cancel.tap()
    XCTAssertTrue(search.waitForNonExistence(timeout: 4))
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    XCTAssertTrue(queue.isSelected)
    chooseQueueAction("Search queue", in: app)
    let list = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    XCTAssertTrue(list.waitForExistence(timeout: 5))
    let first = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First light")).firstMatch
    XCTAssertTrue(first.waitForExistence(timeout: 5))
    capture("queue-long", app: app)
    XCTAssertTrue(search.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertTrue(app.waitForKeyboard(visible: true))
    search.typeText("Slow current")
    let slow = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Slow current")).firstMatch
    XCTAssertTrue(first.waitForNonExistence(timeout: 3))
    XCTAssertTrue(slow.waitForExistence(timeout: 3))
    let summary = list.descendants(matching: .any)["queue-summary"].firstMatch
    XCTAssertTrue(summary.wait(for: \.label, toEqual: "1 match", timeout: 3))
    capture("queue-search", app: app)
    XCTAssertTrue(slow.isEnabled)
    func row(_ title: String, state: String) -> XCUIElement {
      list.buttons.matching(
        NSPredicate(format: "label CONTAINS %@ AND value == %@", title, state)
      ).firstMatch
    }
    tapControl(slow, "The one matching queue row must become tappable", timeout: 5)
    let playing = row("Slow current", state: "Playing")
    XCTAssertTrue(playing.waitForExistence(timeout: 5), "The selected queue result must start playing")
    let pause = app.buttons["player-toggle"]
    XCTAssertTrue(pause.wait(for: \.isHittable, toEqual: true, timeout: 4))
    pause.tap()
    XCTAssertTrue(pause.wait(for: \.label, toEqual: "Play", timeout: 4))
    XCTAssertTrue(search.waitForNonExistence(timeout: 4))
    assertSearchKeyboardDismissed(app)
    let selected = row("Slow current", state: "Paused")
    XCTAssertTrue(selected.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let queued = row("First light", state: "Queued")
    XCTAssertTrue(queued.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["queue-current"].exists)
    capture("queue-after-search", app: app)
    list.swipeUp(velocity: .slow)
    chooseQueueAction("Go to current song", in: app)
    XCTAssertTrue(selected.wait(for: \.isHittable, toEqual: true, timeout: 4),
      "Queue did not return to the paused result")
    XCTAssertTrue(queued.waitForExistence(timeout: 4))
  }

  @MainActor func testLyricsFollowAndBrowseIndependently() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    openQuietHours(app, timeout: 10)
    XCTAssertTrue(app.buttons["album-play"].waitForExistence(timeout: 5))
    app.buttons["album-play"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    app.buttons["Open now playing"].tap()
    let lyrics = app.buttons["player-lyrics"]
    XCTAssertTrue(lyrics.waitForExistence(timeout: 5))
    lyrics.tap()
    let stage = app.otherElements["player-stage"]
    let pane = stage.scrollViews.firstMatch
    let line = pane.buttons["Seek to Paper windows catch the light"]
    XCTAssertTrue(line.waitForExistence(timeout: 5))
    if !line.isHittable { pane.swipeUp() }
    line.tap()
    let elapsed = app.staticTexts["player-elapsed"]
    XCTAssertTrue(elapsed.wait(for: \.label, toEqual: "0:06", timeout: 5))
    XCTAssertTrue(line.isSelected)
    XCTAssertTrue(line.isHittable)
    capture("lyrics-six-seconds", app: app)
    let stageTop = stage.frame.minY
    pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(
      forDuration: 0.08, thenDragTo: pane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.24)),
      withVelocity: .slow, thenHoldForDuration: 0.12)
    let follow = app.buttons["lyrics-follow"]
    XCTAssertTrue(follow.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(stage.frame.minY, stageTop, accuracy: 2)
    capture("lyrics-browsing", app: app)
    follow.tap()
    XCTAssertTrue(follow.waitForNonExistence(timeout: 4))
    XCTAssertTrue(line.isHittable)
    XCTAssertTrue(line.isSelected)
    let play = app.buttons["player-toggle"]
    play.tap()
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 5))
    let advanced = NSPredicate(format: "label != %@", "0:06")
    expectation(for: advanced, evaluatedWith: elapsed)
    waitForExpectations(timeout: 6)
    play.tap()
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Play", timeout: 3))
    app.buttons["player-cover"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 4))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
  }

  @MainActor func testOpenTrackInformationUpdatesWhenSongMetadataArrives() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--hold-song")
    loadPausedFixtureAlbum(app)
    tapControl(app.buttons["Open now playing"])
    tapControl(app.buttons["player-more"])
    tapControl(app.buttons["Track information"])
    let loading = app.descendants(matching: .any)["player-information-loading"].firstMatch
    XCTAssertTrue(loading.waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["FLAC"].exists)
    XCTAssertTrue(app.staticTexts["Original file"].exists)
    releaseListing(in: app)
    XCTAssertTrue(app.staticTexts["FLAC"].waitForExistence(timeout: 5))
    XCTAssertFalse(loading.exists)
  }

  @MainActor func testFocusPlayerConditionalLyricsArtistShelfAndQueue() throws {
    let app = launchPlaybackFixture()
    playQuietHours(app)
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
    app.browseTabButtons["Library"].tap()
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertEqual(app.buttons["media-picker"].value as? String, "Live recordings")
    app.buttons["Open now playing"].tap()
    let stage = app.otherElements["player-stage"]
    let lyrics = app.buttons["player-lyrics"]
    XCTAssertTrue(lyrics.waitForExistence(timeout: 3))
    let utilities = app.otherElements["player-utilities"]
    let firstShelfAlbum = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "player-album-open-")
    ).firstMatch
    let shelfHeading = app.buttons["player-artist-shelf-heading"]
    if shelfHeading.exists { XCTAssertGreaterThanOrEqual(shelfHeading.frame.minY, utilities.frame.maxY) }
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    XCTAssertLessThanOrEqual(utilities.frame.maxY, app.frame.maxY)
    XCTAssertEqual(stage.frame.minX, app.frame.minX, accuracy: 2)
    XCTAssertEqual(stage.frame.width, app.frame.width, accuracy: 2)
    let openingHeight = stage.frame.height
    let route = app.descendants(matching: .any).matching(identifier: "player-route").firstMatch
    let queue = app.buttons["player-queue"]
    let cover = app.buttons["player-cover"]
    XCTAssertTrue(route.exists)
    let favorite = app.buttons["player-favorite"]
    let centers = [lyrics.frame.midX, cover.frame.midX, queue.frame.midX, favorite.frame.midX]
    XCTAssertEqual(centers[1] - centers[0], centers[2] - centers[1], accuracy: 1)
    XCTAssertEqual(centers[2] - centers[1], centers[3] - centers[2], accuracy: 1)
    XCTAssertEqual((centers[0] + centers[3]) / 2, app.frame.midX, accuracy: 1)
    XCTAssertTrue(cover.isSelected)
    for control in [
      cover, lyrics, queue, favorite, app.buttons["player-shuffle"], app.buttons["player-repeat"],
    ] {
      XCTAssertTrue(control.isHittable)
      XCTAssertGreaterThanOrEqual(control.frame.height + 1e-9, 44)
    }
    app.buttons["player-shuffle"].tap()
    XCTAssertEqual(app.buttons["player-shuffle"].value as? String, "On")
    app.buttons["player-shuffle"].tap()
    XCTAssertEqual(app.buttons["player-shuffle"].value as? String, "Off")
    app.buttons["player-repeat"].tap()
    XCTAssertEqual(app.buttons["player-repeat"].value as? String, "all")
    app.buttons["player-repeat"].tap()
    XCTAssertEqual(app.buttons["player-repeat"].value as? String, "one")
    app.buttons["player-repeat"].tap()
    XCTAssertEqual(app.buttons["player-repeat"].value as? String, "off")
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play", "Mode edits retain Pause")
    lyrics.tap()
    let line = app.buttons["Seek to Paper windows catch the light"]
    XCTAssertTrue(line.waitForExistence(timeout: 3))
    line.tap()
    app.buttons["player-cover"].tap()
    XCTAssertTrue(app.staticTexts["player-elapsed"].wait(for: \.label, toEqual: "0:06", timeout: 3))
    playerQualityMenu(app).tap()
    XCTAssertTrue(app.buttons["Original"].waitForExistence(timeout: 3))
    app.buttons["Original"].tap()
    app.buttons["player-more"].tap()
    app.buttons["Track information"].tap()
    XCTAssertTrue(app.staticTexts["Original file"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.staticTexts["FLAC"].waitForExistence(timeout: 3))
    app.buttons["close-player-information"].tap()
    queue.tap()
    XCTAssertTrue(app.buttons["queue-actions"].appears(within: 3))
    let openAlbum = firstShelfAlbum
    let list = app.descendants(matching: .any).matching(identifier: "queue-upcoming").firstMatch
    XCTAssertFalse(list.buttons["player-artist-shelf-heading"].exists)
    cover.tap()
    XCTAssertTrue(cover.isSelected)
    revealArtistShelf(openAlbum, from: utilities)
    XCTAssertGreaterThanOrEqual(shelfHeading.frame.minY, utilities.frame.maxY)
    XCTAssertTrue(openAlbum.waitForExistence(timeout: 3))
    XCTAssertTrue(shelfHeading.isHittable)
    XCTAssertTrue(openAlbum.isHittable)
    XCTAssertGreaterThanOrEqual(stage.frame.height + 2, openingHeight)
    XCTAssertLessThanOrEqual(
      app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "player-album-open-"))
        .count, 8)
    XCTAssertFalse(app.buttons["player-album-open-fixture-album"].exists)
    let title = String(openAlbum.label.dropFirst("Open ".count))
    openAlbum.tap()
    XCTAssertTrue(app.staticTexts["album-heading"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["album-heading"].label, title)
    app.navigationBars.buttons["BackButton"].tap()
    XCTAssertTrue(app.buttons["media-picker"].waitForExistence(timeout: 4))
    XCTAssertEqual(
      app.buttons["media-picker"].value as? String, "Music", "Open uses the queue root")
    XCTAssertEqual(mini.label, "Play")
    app.buttons["Open now playing"].tap()
    let playAlbum = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "player-album-play-")
    ).firstMatch
    XCTAssertTrue(app.buttons["player-queue"].waitForExistence(timeout: 3))
    if shelfHeading.exists { XCTAssertGreaterThanOrEqual(shelfHeading.frame.minY, utilities.frame.maxY) }
    XCTAssertEqual(stage.frame.height, openingHeight, accuracy: 2)
    queue.tap()
    revealArtistShelf(playAlbum, from: utilities)
    XCTAssertTrue(playAlbum.waitForExistence(timeout: 3))
    XCTAssertTrue(playAlbum.isHittable)
    let playedTitle = String(playAlbum.label.dropFirst("Play ".count))
    playAlbum.tap()
    let toggle = app.buttons["player-toggle"]
    cover.tap()
    XCTAssertTrue(toggle.isHittable)
    XCTAssertTrue(app.staticTexts["player-album-context"].wait(for: \.label, toEqual: playedTitle, timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let expandedHeight = stage.frame.height
    app.buttons["player-next"].tap()
    XCTAssertTrue(lyrics.waitForNonExistence(timeout: 4))
    if toggle.label == "Pause" { toggle.tap() }
    XCTAssertEqual(cover.frame.width, queue.frame.width, accuracy: 1)
    XCTAssertEqual(cover.frame.maxX, queue.frame.minX, accuracy: 1)
    capture("player-no-lyrics", app: app)
    XCTAssertTrue(cover.isHittable)
    XCTAssertTrue(queue.isHittable)
    XCTAssertEqual(
      stage.frame.height, expandedHeight, accuracy: 2, "Track/Lyrics changes retain expansion")
    XCTAssertFalse(app.buttons["Done"].exists)
    app.buttons["close-player"].tap()
    XCTAssertTrue(mini.exists)
  }

  @MainActor private func revealArtistShelf(_ target: XCUIElement, from controls: XCUIElement) {
    XCTAssertTrue(controls.waitForExistence(timeout: 5))
    XCTAssertTrue(target.waitForExistence(timeout: 5))
    controls.swipeUp()
  }
}
