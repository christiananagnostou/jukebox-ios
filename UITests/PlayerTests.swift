import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func revealPlayerControls(_ app: XCUIApplication)
    -> (queue: XCUIElement, quality: XCUIElement, scroll: XCUIElement)
  {
    let queue = app.buttons["player-queue"]
    let quality = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Streaming quality:")
    ).firstMatch
    let playerScroll = app.scrollViews.containing(.button, identifier: "player-toggle").firstMatch
    XCTAssertTrue(playerScroll.waitForExistence(timeout: 3))
    for _ in 0..<5 {
      if queue.exists, queue.isHittable, quality.exists, playerScroll.frame.contains(queue.frame),
        playerScroll.frame.contains(quality.frame)
      {
        break
      }
      playerScroll.swipeUp()
    }
    XCTAssertTrue(queue.isHittable)
    XCTAssertTrue(quality.isHittable)
    XCTAssertTrue(playerScroll.frame.contains(queue.frame))
    XCTAssertTrue(playerScroll.frame.contains(quality.frame))
    return (queue, quality, playerScroll)
  }

  @MainActor func testGuestReduceMotionPlayerInputAndRestoration() throws {
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    settings.launch()
    let reduce = settings.switches["Reduce Motion"]
    if !reduce.waitForExistence(timeout: 1) {
      let accessibility = settings.staticTexts["Accessibility"].firstMatch
      for _ in 0..<6 {
        if accessibility.exists && accessibility.isHittable { break }
        settings.swipeUp()
      }
      guard accessibility.exists && accessibility.isHittable else {
        capture("guest-motion-route-unavailable", app: settings, screen: true)
        throw XCTSkip("Owned guest Settings Accessibility route is unavailable")
      }
      accessibility.tap()
      let motion = settings.staticTexts["Motion"].firstMatch
      guard motion.waitForExistence(timeout: 3), motion.isHittable else {
        capture("guest-motion-route-unavailable", app: settings, screen: true)
        throw XCTSkip("Owned guest Motion route is unavailable")
      }
      motion.tap()
    }
    XCTAssertTrue(reduce.waitForExistence(timeout: 3))
    let prior = try XCTUnwrap(reduce.value as? String)
    guard prior == "0" || prior == "1" else {
      throw XCTSkip("Owned guest Reduce Motion does not expose a Boolean state")
    }
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let flag = "--catalog-scale=" + UUID().uuidString + ":50000"
    registerIndexedCleanup(app, flag: flag)
    print("Guest Reduce Motion prior: \(prior)")
    addTeardownBlock {
      MainActor.assumeIsolated {
        settings.activate()
        guard reduce.waitForExistence(timeout: 3) else {
          XCTFail("Owned guest Motion panel must remain available for restoration")
          return
        }
        if reduce.value as? String != prior {
          reduce.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        let restored = XCTWaiter.wait(
          for: [
            XCTNSPredicateExpectation(
              predicate: NSPredicate(format: "value == %@", prior), object: reduce)
          ], timeout: 3)
        XCTAssertEqual(restored, .completed, "Restore the exact prior guest OS setting")
        if restored == .completed { print("Guest Reduce Motion restored: \(prior)") }
        self.capture("guest-reduce-motion-restored", app: settings, screen: true)
      }
    }
    if prior == "0" {
      reduce.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }
    let on = XCTWaiter.wait(
      for: [
        XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: reduce)
      ], timeout: 3)
    XCTAssertEqual(on, .completed)
    guard on == .completed else { return }
    print("Guest Reduce Motion enabled: 1")
    capture("guest-reduce-motion-on", app: settings, screen: true)
    app.launchArguments = ["--fixture", "--muted", "--text-layout"]
    app.launch()
    let motionTitle = app.staticTexts["text-motion-reading"]
    XCTAssertTrue(motionTitle.waitForExistence(timeout: 5))
    XCTAssertEqual(motionTitle.value as? String, "static")
    let still = motionTitle.screenshot().pngRepresentation
    Thread.sleep(forTimeInterval: 2.2)
    XCTAssertEqual(motionTitle.screenshot().pngRepresentation, still)
    capture("guest-reduce-motion-overflow-static", app: app)
    app.terminate()
    app.launchArguments = ["--fixture", "--muted", flag, "--catalog-scale-ui"]
    app.launch()
    let album = app.buttons["Open Album 000000"].firstMatch
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    XCTAssertTrue(
      app.staticTexts["album-heading"].wait(for: \.label, toEqual: "Album 000000", timeout: 5))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(album.waitForExistence(timeout: 5))
    XCTAssertTrue(album.isHittable)
    XCTAssertTrue(app.buttons["Play Album 000000"].waitForExistence(timeout: 8))
    app.buttons["Play Album 000000"].firstMatch.tap()
    let mini = app.otherElements["mini-player"]
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    XCTAssertEqual(toggle.label, "Play")
    let identity = app.staticTexts["mini-title"].label
    let start = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
    let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.08))
    start.press(forDuration: 0.05, thenDragTo: top)
    let player = app.buttons["player-toggle"]
    XCTAssertTrue(player.waitForExistence(timeout: 3))
    XCTAssertEqual(player.label, "Play")
    XCTAssertEqual(currentPlayerTitle(app), identity)
    XCTAssertGreaterThanOrEqual(player.frame.height, 44)
    player.tap()
    XCTAssertEqual(player.label, "Pause")
    player.tap()
    XCTAssertEqual(player.label, "Play")
    capture("reduce-motion-player-paused", app: app, screen: true)
    let handle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
    handle.press(forDuration: 0.05, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 450)))
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.buttons["close-player"].exists)
    XCTAssertEqual(app.staticTexts["mini-title"].label, identity)
    XCTAssertEqual(toggle.label, "Play")
    capture("reduce-motion-mini-return", app: app, screen: true)
  }
  @MainActor func testPlaybackPresenceStartsAndClears() throws {
    try playbackPresence(large: false)
  }
  @MainActor func testLargePlaybackPresenceStartsAndClears() throws {
    try playbackPresence(large: true)
  }
  @MainActor private func playbackPresence(large: Bool) throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let flag = "--catalog-scale=" + UUID().uuidString + ":50000"
    app.launchArguments = ["--fixture", "--muted", flag, "--catalog-scale-ui"]
    if large { app.launchArguments += ["--large-text", "--appearance-dark"] }
    registerIndexedCleanup(app, flag: flag)
    app.launch()
    XCTAssertTrue(app.buttons["Open Album 000000"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.buttons["Open now playing"].exists)
    capture(large ? "presence-large-empty" : "presence-empty", app: app, screen: true)
    openSearch(app)
    app.buttons["search-filter-Songs"].tap()
    let search = app.textFields["global-search-field"]
    XCTAssertTrue(search.waitForExistence(timeout: 3))
    search.tap()
    search.typeText("Song 000000\n")
    let song = app.buttons["Play Song 000000"]
    XCTAssertTrue(song.waitForExistence(timeout: 5))
    song.tap()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    XCTAssertEqual(search.value as? String, "Song 000000")
    app.buttons["Clear search"].tap()
    dismissSearchKeyboard(app)
    app.tabBars.buttons["Home"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 3))
    if toggle.label == "Pause" { toggle.tap() }
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
    capture(large ? "presence-large-current" : "presence-current", app: app, screen: true)
    openPlayerQueue(app)
    let list = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    let current = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Song 000000"))
      .firstMatch
    XCTAssertTrue(current.waitForExistence(timeout: 3))
    XCTAssertEqual(current.value as? String, "Paused")
    current.swipeLeft()
    let delete = app.buttons["Delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 3))
    delete.tap()
    XCTAssertTrue(app.staticTexts["The queue is open"].waitForExistence(timeout: 3))
    XCTAssertFalse(current.exists)
    closePlayerQueue(app)
    XCTAssertTrue(mini.waitForNonExistence(timeout: 3))
    XCTAssertFalse(toggle.exists)
    XCTAssertTrue(app.tabBars.buttons["Search"].isHittable)
    XCTAssertTrue(app.tabBars.buttons["Library"].isHittable)
    capture(large ? "presence-large-cleared" : "presence-cleared", app: app, screen: true)
  }

  @MainActor private func openPausedPlayer() -> XCUIApplication {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    continueAfterFailure = false
    app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + UUID().uuidString, "--paused-album"]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 5))
    return app
  }

  @MainActor func testQueueUndoAndPlaylistConfirmation() {
    let app = launchMutedPlaylistFixture()
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    let play = app.buttons["album-play"]
    XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    play.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    toggle.tap()
    let actions = app.buttons["album-actions"]
    actions.tap()
    app.buttons["Play next"].tap()
    let undo = app.buttons["queue-undo"]
    XCTAssertTrue(undo.wait(for: \.isHittable, toEqual: true, timeout: 3))
    XCTAssertLessThanOrEqual(undo.frame.maxY, toggle.frame.minY)
    XCTAssertGreaterThanOrEqual(undo.frame.height, 44)
    capture("queue-undo", app: app, screen: true)
    undo.tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 2))
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")

    let destination = app.buttons["playlist-destination-fixture-playlist-morning"]
    let confirmed = app.staticTexts["Added to playlist"]
    for saving in [false, true] {
      actions.tap()
      app.buttons["Add to playlist"].tap()
      XCTAssertTrue(destination.waitForExistence(timeout: 5))
      (saving ? destination : app.buttons["Cancel"]).tap()
      XCTAssertTrue(destination.waitForNonExistence(timeout: 5))
      if saving {
        XCTAssertTrue(confirmed.waitForExistence(timeout: 2))
        XCTAssertLessThanOrEqual(confirmed.frame.maxY, toggle.frame.minY)
      } else {
        XCTAssertFalse(confirmed.exists)
      }
      XCTAssertFalse(undo.exists)
    }
  }

  @MainActor func testPlayerControlMotionPerformance() {
    let app = openPausedPlayer()
    let toggle = app.buttons["player-toggle"]
    let shuffle = app.buttons["player-shuffle"]
    let repeatMode = app.buttons["player-repeat"]
    let controls = [toggle, shuffle, repeatMode]
    let frames = controls.map(\.frame)
    for frame in frames {
      XCTAssertGreaterThanOrEqual(frame.height, 44)
      XCTAssertGreaterThanOrEqual(frame.width, 44)
    }
    let options = XCTMeasureOptions()
    options.iterationCount = 5
    measure(metrics: [XCTHitchMetric(application: app), XCTCPUMetric(application: app)], options: options) {
      shuffle.tap()
      shuffle.tap()
      repeatMode.tap()
      repeatMode.tap()
      repeatMode.tap()
    }
    XCTAssertEqual(controls.map(\.frame), frames)
    XCTAssertEqual(shuffle.value as? String, "Off")
    XCTAssertEqual(repeatMode.value as? String, "off")
    XCTAssertEqual(toggle.label, "Play")
    capture("player-after-mode-changes", app: app)
  }

  @MainActor func testOriginalAudioExportOffersFilesWithoutStartingPlayback() throws {
    let app = openPausedPlayer()
    app.buttons["player-more"].tap()
    let save = app.buttons["Save audio to Files"]
    XCTAssertTrue(save.waitForExistence(timeout: 3))
    save.tap()
    let confirm = app.buttons["Save"]
    XCTAssertTrue(confirm.wait(for: \.isHittable, toEqual: true, timeout: 10))
    capture("save-original-audio", app: app)
    let cancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "Close"])).firstMatch
    if cancel.exists {
      cancel.tap()
    } else {
      let bar = confirm.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        .withOffset(CGVector(dx: -app.frame.width * 0.3, dy: 0))
      bar.press(forDuration: 0.05, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: 500)))
    }
    XCTAssertTrue(app.buttons["player-toggle"].wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    XCTAssertEqual(app.buttons["player-open-album"].label, "Open album for First light")
  }

  @MainActor func testPlayerSheetReturnQualityAndQueueActions() throws {
    let app = openPausedPlayer()
    let toggle = app.buttons["player-toggle"]
    XCTAssertEqual(toggle.label, "Play")
    let close = app.buttons["close-player"]
    XCTAssertTrue(close.isHittable)
    XCTAssertGreaterThanOrEqual(close.frame.height + 1e-9, 44)
    app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Streaming quality:"))
      .firstMatch.tap()
    app.buttons["Original"].tap()
    XCTAssertTrue(app.buttons["Streaming quality: Original"].waitForExistence(timeout: 3))
    app.buttons["Streaming quality: Original"].tap()
    app.buttons["High · 192 kbps"].tap()
    XCTAssertTrue(app.buttons["Streaming quality: High · 192 kbps"].waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.label, "Play", "Quality choice must preserve paused intent")
    let title = "First light"
    let albumLink = app.buttons["player-open-album"]
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    capture("player-high-before-queue", app: app)
    let queueAction = app.buttons["player-queue"]
    XCTAssertTrue(queueAction.wait(for: \.isHittable, toEqual: true, timeout: 3))
    XCTAssertTrue(
      app.frame.contains(queueAction.frame), "Queue must be inside the presented player")
    queueAction.tap()
    let queueList = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    let copies = queueList.buttons.matching(
      NSPredicate(format: "label CONTAINS %@", "A place to return")
    )
    XCTAssertTrue(copies.firstMatch.waitForExistence(timeout: 5))
    XCTAssertEqual(copies.count, 2)
    XCTAssertFalse(app.buttons["close-queue"].exists, "Pushed Queue uses native Back")
    app.navigationBars["Queue"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    XCTAssertEqual(toggle.label, "Play")
    close.tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    openPlayerQueue(app)
    let queueClose = app.navigationBars["Queue"].buttons.element(boundBy: 0)
    XCTAssertTrue(queueClose.waitForExistence(timeout: 3))
    XCTAssertTrue(queueClose.isHittable)
    XCTAssertGreaterThanOrEqual(queueClose.frame.height, 44)
    copies.firstMatch.swipeLeft()
    let delete = app.buttons["Delete"]
    XCTAssertTrue(delete.waitForExistence(timeout: 3))
    delete.tap()
    XCTAssertTrue(delete.waitForNonExistence(timeout: 4))
    XCTAssertEqual(copies.count, 1, "Deleting one occurrence must preserve the other")
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists)
    queueClose.tap()
    app.buttons["close-player"].tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["Streaming quality: High · 192 kbps"].waitForExistence(timeout: 3))
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    capture("player-quality-queue-return", app: app)
  }
  @MainActor func testMiniPlayerUpwardGestureAndSheetDismissal() throws {
    let app = launchMutedPlaylistFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    loadPausedFixtureAlbum(app)
    let mini = app.otherElements["mini-player"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    let start = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -180)))
    XCTAssertTrue(app.buttons["close-player"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    let title = currentPlayerTitle(app)
    let handle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
    handle.press(forDuration: 0.05, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 450)))
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.buttons["close-player"].exists)
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }
  @MainActor func testShortLandscapePlayerControlsAndReturn() throws {
    XCUIDevice.shared.orientation = .portrait
    defer { XCUIDevice.shared.orientation = .portrait }
    let app = openPausedPlayer()
    let toggle = app.buttons["player-toggle"]
    XCTAssertEqual(toggle.label, "Play")
    let title = currentPlayerTitle(app)
    XCTAssertEqual(title, "First light")
    XCTAssertTrue(app.buttons["player-lyrics"].waitForExistence(timeout: 6))
    let scroll = app.scrollViews["player-scroll"]
    XCTAssertTrue(scroll.waitForExistence(timeout: 5))
    XCTAssertGreaterThan(scroll.frame.height, scroll.frame.width)
    XCUIDevice.shared.orientation = .landscapeLeft
    expectation(
      for: NSPredicate { _, _ in
        let frame = scroll.frame
        return frame.width > 540 && frame.width > frame.height
      }, evaluatedWith: scroll)
    waitForExpectations(timeout: 8)
    capture("player-short-landscape-top", app: app, screen: true)
    XCTAssertTrue(toggle.isHittable)
    let viewport = scroll.frame.insetBy(dx: -1, dy: -1)
    for control in [toggle, app.buttons["player-queue"], app.buttons["player-lyrics"]] {
      XCTAssertTrue(control.isHittable)
      XCTAssertTrue(viewport.contains(control.frame), "Control \(control.frame) exceeds \(viewport)")
      XCTAssertGreaterThanOrEqual(control.frame.height, 44)
    }
    XCTAssertTrue(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Streaming quality:"))
        .firstMatch.isHittable)
    XCTAssertEqual(toggle.label, "Play")
    capture("player-short-landscape-controls", app: app, screen: true)
    app.buttons["player-queue"].tap()
    XCTAssertTrue(app.staticTexts["A place to return"].waitForExistence(timeout: 5))
    app.navigationBars["Queue"].buttons.element(boundBy: 0).tap()
    let close = app.buttons["close-player"]
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    XCTAssertTrue(close.isHittable)
    XCTAssertGreaterThanOrEqual(close.frame.height + 1e-9, 44)
    close.tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }
  @MainActor func testNearEndScrubKeepsOccurrenceTiming() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    let play = app.buttons["Play album"]
    XCTAssertTrue(play.waitForExistence(timeout: 5))
    play.tap()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 8))
    mini.tap()
    let toggle = app.buttons["player-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    toggle.tap()
    XCTAssertEqual(toggle.label, "Play")
    let slider = app.sliders["Playback position"]
    XCTAssertTrue(slider.isHittable)
    slider.adjust(toNormalizedSliderPosition: 0.9)
    let elapsed = app.staticTexts["player-elapsed"]
    XCTAssertTrue(
      NSPredicate(format: "label == %@", "0:16").evaluate(with: elapsed)
        || XCTWaiter.wait(
          for: [
            XCTNSPredicateExpectation(
              predicate: NSPredicate(format: "label == %@", "0:16"), object: elapsed)
          ], timeout: 3) == .completed
    )
    XCTAssertEqual(toggle.label, "Play")
    toggle.tap()
    let title = app.buttons["player-open-album"]
    XCTAssertEqual(
      XCTWaiter.wait(
        for: [
          XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Open album for A place to return"), object: title)
        ], timeout: 6), .completed)
    XCTAssertTrue(elapsed.label.hasPrefix("0:0"))
    XCTAssertTrue(app.staticTexts["player-duration"].label.contains("0:18"))
    toggle.tap()
  }
  @MainActor func testExplicitTransportCaptureAndRootRetirement() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    let accounts = app.buttons["Accounts"]
    XCTAssertTrue(accounts.waitForExistence(timeout: 8))
    accounts.tap()
    app.buttons["Connection details"].tap()
    let start = app.buttons["transport-start"]
    XCTAssertTrue(start.waitForExistence(timeout: 4))
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: idle")
    start.tap()
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: recording")
    app.buttons["transport-copy"].tap()
    XCTAssertTrue(app.staticTexts["Copied numeric diagnostics."].waitForExistence(timeout: 3))
    app.buttons["Done"].tap()
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    accounts.tap()
    app.buttons["Connection details"].tap()
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: idle")
    start.tap()
    app.buttons["transport-clear"].tap()
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: idle")
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 3))
  }

  @MainActor func testLargeTextPlayerAndMiniPlayer() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = [
      "--fixture", "--muted", "--large-text", "--appearance-dark", "--transport-ui=" + UUID().uuidString,
    ]
    app.launch()
    let open = app.buttons["Open The quiet hours"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    open.tap()
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    app.buttons["Play album"].tap()
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.wait(for: \.label, toEqual: "Pause", timeout: 8))
    mini.tap()
    XCTAssertTrue(mini.wait(for: \.label, toEqual: "Play", timeout: 3))
    XCTAssertEqual(app.buttons["Open now playing"].value as? String, "First light, North Window")
    XCTAssertGreaterThanOrEqual(mini.frame.height, 44)
    XCTAssertLessThanOrEqual(mini.frame.maxX, app.frame.maxX)
    let miniBounds = app.otherElements["mini-player"].frame
    for identifier in ["mini-title", "mini-artist"] {
      let frame = app.staticTexts[identifier].frame
      XCTAssertGreaterThan(frame.height, 0)
      XCTAssertGreaterThanOrEqual(frame.minY, miniBounds.minY)
      XCTAssertLessThanOrEqual(frame.maxY, miniBounds.maxY)
    }
    capture("mini-dark-large-text", app: app)
    app.buttons["Open now playing"].tap()
    let title = app.buttons["player-open-album"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(title.label, "Open album for First light")
    XCTAssertGreaterThanOrEqual(title.frame.height, 44)
    XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX)
    capture("player-dark-large-text-top", app: app)
    let toggle = app.buttons["player-toggle"]
    for _ in 0..<3 {
      if toggle.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(toggle.isHittable)
    XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
    XCTAssertEqual(toggle.label, "Play")
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 3))
    let (queue, quality, playerScroll) = revealPlayerControls(app)
    XCTAssertGreaterThanOrEqual(queue.frame.minY, quality.frame.maxY)
    XCTAssertGreaterThan(quality.frame.width, playerScroll.frame.width * 0.33)
    capture("player-dark-large-text-controls", app: app)
  }

  @MainActor func assertPlayerShelfBelowViewport(
    _ scroll: XCUIElement, heading: XCUIElement, album: XCUIElement,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    for element in [heading, album] where element.exists {
      XCTAssertFalse(element.isHittable, file: file, line: line)
      XCTAssertGreaterThanOrEqual(element.frame.minY + 2, scroll.frame.maxY, file: file, line: line)
    }
  }

  @MainActor func testPlayerSheetWidthAndInterruptedDrag() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + UUID().uuidString]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.waitForExistence(timeout: 8))
    album.tap()
    let play = app.buttons["Play album"]
    XCTAssertTrue(play.waitForExistence(timeout: 5))
    play.tap()
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
    app.buttons["Open now playing"].tap()
    let scroll = app.scrollViews["player-scroll"]
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.waitForExistence(timeout: 3))
    XCTAssertTrue(queue.isHittable)
    let before = scroll.frame
    XCTAssertGreaterThan(before.height, 0)
    print("PLAYER_SHEET_BEFORE app=\(app.frame) scroll=\(before)")
    XCTAssertEqual(before.minX, app.frame.minX, accuracy: 2)
    XCTAssertEqual(before.width, app.frame.width, accuracy: 2)
    let bar = app.navigationBars["Now playing"]
    XCTAssertTrue(bar.exists)
    let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
    let end = start.withOffset(CGVector(dx: 0, dy: min(24, bar.frame.height / 2)))
    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    let settled = NSPredicate { _, _ in
      scroll.exists && queue.isHittable && abs(scroll.frame.minY - before.minY) <= 2
        && abs(scroll.frame.height - before.height) <= 2
    }
    XCTAssertEqual(
      XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 3),
      .completed, "An interrupted downward drag returns to the same resting sheet")
    print("PLAYER_SHEET_AFTER app=\(app.frame) scroll=\(scroll.frame)")
    let shelf = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "player-album-open-")
    ).firstMatch
    let shelfHeading = app.staticTexts["player-artist-shelf-heading"]
    assertPlayerShelfBelowViewport(scroll, heading: shelfHeading, album: shelf)
    for _ in 0..<4 {
      if shelf.exists && shelf.isHittable { break }
      scroll.swipeUp()
    }
    XCTAssertTrue(shelf.waitForExistence(timeout: 3))
    XCTAssertTrue(shelf.isHittable, "Upward scrolling reveals More from the artist")
    XCTAssertTrue(shelfHeading.isHittable)
    print("PLAYER_SHEET_SCROLLED scroll=\(scroll.frame)")
    XCTAssertEqual(scroll.frame.height, before.height, accuracy: 2)
    app.buttons["close-player"].tap()
    XCTAssertTrue(mini.exists)
  }
}
