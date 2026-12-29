import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func playerQualityMenu(_ app: XCUIApplication) -> XCUIElement {
    let more = app.buttons["player-more"]
    XCTAssertTrue(more.wait(for: \.isHittable, toEqual: true, timeout: 4))
    more.tap()
    let quality = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Quality ·")
    ).firstMatch
    XCTAssertTrue(quality.wait(for: \.isHittable, toEqual: true, timeout: 4))
    return quality
  }

  @MainActor private func showMotionPanel(in settings: XCUIApplication) -> Bool {
    let reduce = settings.switches["Reduce Motion"]
    if reduce.waitForExistence(timeout: 2) { return true }
    func row(_ title: String) -> XCUIElement {
      settings.descendants(matching: .any)
        .matching(NSPredicate(format: "label == %@", title)).firstMatch
    }
    let motion = row("Motion")
    if !motion.exists || !motion.isHittable {
      let accessibility = row("Accessibility")
      for _ in 0..<6 {
        if accessibility.exists && accessibility.isHittable { break }
        settings.swipeUp()
      }
      guard accessibility.exists, accessibility.isHittable else { return false }
      accessibility.tap()
    }
    guard motion.wait(for: \.isHittable, toEqual: true, timeout: 5) else { return false }
    motion.tap()
    return reduce.waitForExistence(timeout: 3)
  }

  @MainActor func testGuestReduceMotionPlayerInputAndRestoration() throws {
    let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
    settings.launch()
    guard showMotionPanel(in: settings) else {
      capture("guest-motion-route-unavailable", app: settings, screen: true)
      throw XCTSkip("Owned guest Settings Motion route is unavailable")
    }
    let reduce = settings.switches["Reduce Motion"]
    let prior = try XCTUnwrap(reduce.value as? String)
    guard prior == "0" || prior == "1" else {
      throw XCTSkip("Owned guest Reduce Motion does not expose a Boolean state")
    }
    let app = makeApp()
    let flag = "--catalog-scale=" + UUID().uuidString + ":50000"
    registerIndexedCleanup(app, flag: flag)
    print("Guest Reduce Motion prior: \(prior)")
    addTeardownBlock {
      MainActor.assumeIsolated {
        settings.activate()
        guard self.showMotionPanel(in: settings) else {
          self.capture("guest-motion-restore-unavailable", app: settings, screen: true)
          XCTFail("Cannot reopen the Motion panel to restore the guest setting")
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
    let open = app.buttons["Open now playing"]
    let next = app.buttons["Next track"]
    func resize(_ points: CGFloat) {
      let origin = open.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      origin.press(forDuration: 0.06, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: points)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    XCTAssertTrue(next.isHittable)
    resize(78)
    XCTAssertTrue(next.waitForNonExistence(timeout: 4))
    let corner = app.buttons["media-picker"]
    let dock = mini.frame
    corner.mediaButtonCenter.tap()
    XCTAssertTrue(app.buttons["collection-movies"].waitForExistence(timeout: 4))
    XCTAssertTrue(open.isHittable)
    XCTAssertEqual(mini.frame, dock)
    capture("guest-reduce-motion-split", app: app, screen: true)
    corner.mediaButtonCenter.tap()
    resize(-78)
    XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 4))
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
    dismissPausedPlayer(app, title: identity)
    capture("reduce-motion-mini-return", app: app, screen: true)
  }
  @MainActor func testPlaybackPresenceStartsAndClears() throws {
    try playbackPresence(large: false)
  }
  @MainActor func testLargePlaybackPresenceStartsAndClears() throws {
    try playbackPresence(large: true)
  }
  @MainActor private func playbackPresence(large: Bool) throws {
    let app = makeApp()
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
    app.browseTabButtons["Home"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 3))
    if toggle.label == "Pause" { toggle.tap() }
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertGreaterThanOrEqual(toggle.frame.height, 44)
    capture(large ? "presence-large-current" : "presence-current", app: app, screen: true)
    let list = openPlayerQueue(app)
    let current = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Song 000000"))
      .firstMatch
    XCTAssertTrue(current.waitForExistence(timeout: 3))
    XCTAssertEqual(current.value as? String, "Paused")
    current.swipeLeft()
    let delete = app.buttons["Remove from queue"]
    XCTAssertTrue(delete.appears(within: 3))
    delete.tap()
    XCTAssertTrue(app.staticTexts["Nothing queued"].waitForExistence(timeout: 3))
    XCTAssertFalse(current.exists)
    closePlayerQueue(app)
    XCTAssertTrue(mini.waitForNonExistence(timeout: 3))
    XCTAssertFalse(toggle.exists)
    XCTAssertTrue(app.browseTabButtons["Search"].isHittable)
    XCTAssertTrue(app.browseTabButtons["Library"].isHittable)
    capture(large ? "presence-large-cleared" : "presence-cleared", app: app, screen: true)
  }

  @MainActor private func openPausedPlayer() -> XCUIApplication {
    let app = makeApp()
    continueAfterFailure = false
    app.launchArguments = ["--fixture", "--muted", transportArgument, "--paused-album"]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 10))
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 5))
    return app
  }

  @MainActor private func playbackRetry(in app: XCUIApplication) -> XCUIElement {
    let buttons = app.buttons.matching(identifier: "player-playback-retry")
    let retry = buttons.firstMatch
    XCTAssertTrue(waitForButton(retry, in: app, timeout: 6))
    XCTAssertEqual(buttons.count, 1)
    XCTAssertEqual(retry.label, "Retry")
    XCTAssertTrue(app.staticTexts["Couldn’t play this track"].exists)
    XCTAssertFalse(app.buttons["toast-dismiss"].exists)
    XCTAssertFalse(app.buttons["copy-playback-diagnostics"].exists)
    XCTAssertLessThan(retry.frame.midY, app.frame.midY)
    return retry
  }

  @MainActor private func checkRecoveryHeader(
    _ app: XCUIApplication, retry: XCUIElement, leading: String, trailing: String
  ) {
    let left = app.buttons[leading]
    let right = app.buttons[trailing]
    let title = app.staticTexts["Couldn’t play this track"]
    XCTAssertTrue(left.isHittable)
    XCTAssertTrue(right.isHittable)
    XCTAssertGreaterThanOrEqual(title.frame.minX, left.frame.maxX)
    XCTAssertGreaterThanOrEqual(retry.frame.minX, title.frame.maxX)
    XCTAssertLessThanOrEqual(retry.frame.maxX, right.frame.minX)
    XCTAssertEqual(retry.frame.midY, left.frame.midY, accuracy: 2)
    XCTAssertEqual(title.frame.midY, right.frame.midY, accuracy: 2)
  }

  @MainActor func testDesignPlaybackRecovery() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--hold-transport", "--appearance-dark")
    openQuietHours(app)
    let play = app.buttons["album-play"]
    XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    play.tap()
    let waiting = app.buttons.matching(NSPredicate(format: "value == %@", "Buffering"))
    XCTAssertTrue(waiting["mini-toggle"].appears(within: 5))
    capture("wait-mini", app: app)
    tapControl(app.buttons["Open now playing"])
    let main = app.buttons["player-toggle"]
    XCTAssertTrue(waiting["player-toggle"].appears(within: 5))
    XCTAssertTrue(main.isHittable)
    let jacket = app.descendants(matching: .any).matching(identifier: "player-jacket").firstMatch
    let artwork = try visibleFrame(jacket, timeout: 4)
    let transport = main.frame
    capture("wait-full", app: app)
    releaseListing(in: app)
    let retry = playbackRetry(in: app)
    XCTAssertEqual(jacket.frame, artwork)
    XCTAssertEqual(main.frame, transport)
    XCTAssertTrue(main.isHittable)
    checkRecoveryHeader(app, retry: retry, leading: "close-player", trailing: "player-more")
    let output = app.descendants(matching: .any).matching(identifier: "player-route").firstMatch
    XCTAssertTrue(output.isHittable)
    XCTAssertLessThanOrEqual(retry.frame.maxX, output.frame.minX)
    let deviceFrame = output.frame
    XCTAssertGreaterThanOrEqual(deviceFrame.height, 44)
    capture("recovery-full", app: app)
    retry.tap()
    XCTAssertTrue(retry.waitForNonExistence(timeout: 4))
    XCTAssertTrue(main.wait(for: \.label, toEqual: "Pause", timeout: 5))
    main.tap()
    XCTAssertTrue(main.wait(for: \.label, toEqual: "Play", timeout: 4))
    XCTAssertEqual(currentPlayerTitle(app), "First light")
    XCTAssertEqual(jacket.frame, artwork)
    XCTAssertEqual(main.frame, transport)
    XCTAssertEqual(output.frame, deviceFrame)
    capture("retry-full", app: app)
  }

  @MainActor private func failPlaybackOnHome() -> XCUIApplication {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--hold-transport", "--paused-album")
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 10))
    let frame = toggle.frame
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 4))
    releaseListing(in: app)
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 4))
    XCTAssertEqual(toggle.frame, frame)
    return app
  }

  @MainActor func testPlaybackRecoveryFollowsTheDrawer() {
    let app = failPlaybackOnHome()
    let notice = playbackRetry(in: app)
    checkRecoveryHeader(app, retry: notice, leading: "Accounts", trailing: "home-customize")
    capture("recovery-home", app: app)
    let library = app.browseTabButtons["Library"]
    tapControl(library)
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: true, timeout: 4))
    XCTAssertTrue(waitForButton(notice, in: app, timeout: 4))
    capture("recovery-library", app: app)
    tapControl(app.buttons["Open now playing"])
    XCTAssertTrue(app.buttons["close-player"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    _ = playbackRetry(in: app)
    app.buttons["close-player"].tap()
    let home = app.browseTabButtons["Home"]
    tapControl(home)
    XCTAssertTrue(home.wait(for: \.isSelected, toEqual: true, timeout: 4))
    playbackRetry(in: app).tap()
    XCTAssertTrue(notice.waitForNonExistence(timeout: 4))
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.wait(for: \.label, toEqual: "Pause", timeout: 5))
    mini.tap()
    XCTAssertTrue(mini.wait(for: \.label, toEqual: "Play", timeout: 4))
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    XCTAssertFalse(app.buttons["player-toggle"].exists)
    capture("retry-home", app: app)
  }

  @MainActor func testPlaybackRecoverySwipeDismissal() {
    let app = failPlaybackOnHome()
    tapControl(app.buttons["Open now playing"])
    let close = app.buttons["close-player"]
    XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let retry = playbackRetry(in: app)
    let message = app.staticTexts["Couldn’t play this track"]
    let start = message.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -72)))
    XCTAssertTrue(retry.waitForNonExistence(timeout: 3))
    XCTAssertFalse(message.exists)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    XCTAssertEqual(currentPlayerTitle(app), "First light")
    capture("recovery-dismissed", app: app)
    close.tap()
    XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(retry.exists)
    XCTAssertFalse(message.exists)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }

  @MainActor func testQueueUndoAndPlaylistConfirmation() throws {
    let app = launchPlaybackFixture()
    openQuietHours(app)
    let play = app.buttons["album-play"]
    XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    play.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    toggle.tap()
    let playerTop = toggle.frame.minY
    let back = app.navigationBars.buttons.firstMatch
    let backFrame = try visibleFrame(back, timeout: 3)
    let actions = app.buttons["album-actions"]
    let window = app.frame
    let corner = app.coordinate(withNormalizedOffset: .zero)
    actions.tap()
    app.buttons["Play next"].tap()
    let undo = app.buttons["queue-undo"]
    let undoFrame = try visibleFrame(undo, timeout: 3)
    XCTAssertLessThanOrEqual(undoFrame.maxY, playerTop)
    XCTAssertGreaterThanOrEqual(undoFrame.height, 44)
    XCTAssertGreaterThanOrEqual(undoFrame.width, 44)
    XCTAssertTrue(window.contains(undoFrame))
    XCTAssertEqual(undoFrame.midY, backFrame.midY, accuracy: 2)
    XCTAssertLessThanOrEqual(backFrame.maxX, undoFrame.minX)
    let confirmation = try visibleFrame(app.staticTexts["Queued next"].firstMatch, timeout: 2)
    XCTAssertLessThanOrEqual(confirmation.maxX, undoFrame.minX)
    capture("toast-queue-undo", app: app, screen: true)
    corner.withOffset(CGVector(dx: undoFrame.midX - window.minX, dy: undoFrame.midY - window.minY)).tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 2))
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")

    let destination = app.buttons["playlist-destination-fixture-playlist-morning"]
    let confirmed = app.staticTexts["Added to playlist"].firstMatch
    for saving in [false, true] {
      actions.tap()
      app.buttons["Add to playlist"].tap()
      XCTAssertTrue(destination.waitForExistence(timeout: 5))
      (saving ? destination : app.buttons["Cancel"]).tap()
      if saving {
        let notice = try visibleFrame(confirmed, timeout: 2)
        XCTAssertLessThanOrEqual(notice.maxY, toggle.frame.minY)
        XCTAssertTrue(window.contains(notice))
        XCTAssertEqual(notice.midY, backFrame.midY, accuracy: 2)
        capture("toast-playlist-confirmation", app: app, screen: true)
      }
      XCTAssertTrue(destination.waitForNonExistence(timeout: 5))
      if !saving { XCTAssertFalse(confirmed.exists) }
      XCTAssertFalse(undo.exists)
    }
    let queue = openPlayerQueue(app)
    let summary = queue.descendants(matching: .any).matching(identifier: "queue-summary").firstMatch
    XCTAssertTrue(summary.waitForExistence(timeout: 5))
    XCTAssertTrue(summary.label.contains("Song 1 of 4"), "Undo must restore the original four tracks")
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
    for (button, expected) in [
      (shuffle, "On"), (shuffle, "Off"), (repeatMode, "all"), (repeatMode, "one"), (repeatMode, "off"),
    ] {
      button.tap()
      XCTAssertEqual(button.value as? String, expected)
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
    let save = app.buttons["Export to Files"]
    XCTAssertTrue(save.waitForExistence(timeout: 3))
    save.tap()
    let confirm = app.buttons["Save"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 25), "Files did not present its Save button")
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
    let more = app.buttons["player-more"]
    XCTAssertGreaterThanOrEqual(more.frame.width + 1e-9, 44)
    XCTAssertGreaterThanOrEqual(more.frame.height + 1e-9, 44)
    XCTAssertEqual(close.frame.midY, more.frame.midY, accuracy: 2)
    playerQualityMenu(app).tap()
    app.buttons["Original"].tap()
    let original = playerQualityMenu(app)
    capture("player-quality-menu", app: app)
    XCTAssertEqual(original.label, "Quality · Original")
    original.tap()
    XCTAssertTrue(app.buttons["Data saver · 96 kbps"].waitForExistence(timeout: 4))
    capture("player-quality-options", app: app)
    app.buttons["High · 192 kbps"].tap()
    let high = playerQualityMenu(app)
    XCTAssertEqual(high.label, "Quality · High")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.88)).tap()
    XCTAssertTrue(!high.exists || high.waitForNonExistence(timeout: 3), "Quality menu stayed open")
    XCTAssertEqual(toggle.label, "Play", "Quality choice must preserve paused intent")
    let title = "First light"
    let albumLink = app.buttons["player-open-album"]
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    capture("player-high-before-queue", app: app)
    let queueAction = app.buttons["player-queue"]
    XCTAssertTrue(waitForButton(queueAction, in: app, timeout: 3))
    XCTAssertTrue(
      app.frame.contains(queueAction.frame), "Queue must be inside the presented player")
    queueAction.tap()
    let queueList = showQueueHistory(app)
    let repeated = NSPredicate(format: "label CONTAINS %@", "Slow current")
    XCTAssertTrue(queueList.buttons.matching(repeated).element(boundBy: 1).waitForExistence(timeout: 5))
    XCTAssertEqual(queueList.buttons.matching(repeated).count, 2)
    XCTAssertFalse(app.buttons["close-queue"].exists)
    chooseQueueAction("Show up next", in: app)
    XCTAssertTrue(app.buttons["queue-actions"].wait(for: \.label, toEqual: "Up next", timeout: 3))
    let upcoming = app.descendants(matching: .any).matching(identifier: "queue-upcoming").firstMatch
    XCTAssertTrue(upcoming.waitForExistence(timeout: 3))
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    XCTAssertEqual(toggle.label, "Play")
    closePlayerQueue(app)
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    let reopened = openPlayerQueue(app)
    let copies = reopened.buttons.matching(repeated)
    let duplicate = copies.element(boundBy: 1)
    XCTAssertTrue(duplicate.wait(for: \.isHittable, toEqual: true, timeout: 4))
    duplicate.swipeLeft()
    let delete = app.buttons["Remove from queue"]
    XCTAssertTrue(delete.appears(within: 3))
    delete.tap()
    XCTAssertTrue(delete.waitForNonExistence(timeout: 4))
    XCTAssertEqual(copies.count, 1, "Deleting one occurrence must preserve the other")
    XCTAssertTrue(
      reopened.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.exists)
    closePlayerQueue(app)
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    app.buttons["Open now playing"].tap()
    XCTAssertEqual(albumLink.label, "Open album for " + title)
    capture("player-quality-queue-return", app: app)
    XCTAssertEqual(playerQualityMenu(app).label, "Quality · High")
  }
  @MainActor func testMiniPlayerUpwardGestureAndSheetDismissal() throws {
    let app = launchPlaybackFixture()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
    loadPausedFixtureAlbum(app)
    let mini = app.otherElements["mini-player"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    let start = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -180)))
    XCTAssertTrue(app.buttons["close-player"].waitForExistence(timeout: 3))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    let title = currentPlayerTitle(app)
    dismissPausedPlayer(app, title: title)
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
    let stage = app.otherElements["player-stage"]
    XCTAssertTrue(stage.waitForExistence(timeout: 5))
    XCTAssertGreaterThan(stage.frame.height, stage.frame.width)
    XCUIDevice.shared.orientation = .landscapeLeft
    expectation(
      for: NSPredicate { _, _ in
        let frame = stage.frame
        return app.frame.width > 540 && app.frame.width > app.frame.height && frame.width < app.frame.width * 0.65
      }, evaluatedWith: stage)
    waitForExpectations(timeout: 8)
    capture("player-short-landscape-top", app: app, screen: true)
    let viewport = app.frame.insetBy(dx: -1, dy: -1)
    for control in [toggle, app.buttons["player-queue"], app.buttons["player-lyrics"]] {
      XCTAssertTrue(control.isHittable)
      XCTAssertTrue(viewport.contains(control.frame), "Control \(control.frame) exceeds \(viewport)")
      XCTAssertGreaterThanOrEqual(control.frame.height, 44)
    }
    XCTAssertTrue(app.buttons["player-more"].isHittable)
    XCTAssertLessThanOrEqual(stage.frame.maxX, toggle.frame.minX)
    XCTAssertEqual(toggle.label, "Play")
    capture("player-short-landscape-controls", app: app, screen: true)
    app.buttons["player-queue"].tap()
    XCTAssertTrue(app.staticTexts["A place to return"].waitForExistence(timeout: 5))
    XCTAssertTrue(toggle.isHittable)
    app.buttons["player-cover"].tap()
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
    let app = launchPlaybackFixture()
    playQuietHours(app)
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 8))
    mini.tap()
    let toggle = app.buttons["player-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    toggle.tap()
    XCTAssertEqual(toggle.label, "Play")
    let title = app.buttons["player-open-album"]
    XCTAssertEqual(title.label, "Open album for First light")
    let slider = app.sliders["Playback position"]
    XCTAssertTrue(slider.isHittable)
    slider.adjust(toNormalizedSliderPosition: 0.9)
    let elapsed = app.staticTexts["player-elapsed"]
    let nearEnd = NSPredicate(format: "label IN %@", ["0:16", "0:17"])
    XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: nearEnd, object: elapsed)], timeout: 3),
      .completed, elapsed.label)
    XCTAssertEqual(slider.value as? String, elapsed.label + " of 0:18")
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertEqual(title.label, "Open album for First light")
    toggle.tap()
    XCTAssertTrue(title.wait(for: \.label, toEqual: "Open album for A place to return", timeout: 6))
    XCTAssertTrue(elapsed.label.hasPrefix("0:0"))
    XCTAssertTrue(app.staticTexts["player-duration"].label.contains("0:18"))
    toggle.tap()
  }
  @MainActor func testExplicitTransportCaptureAndRootRetirement() throws {
    let app = launchFixture()
    func openCapture() {
      openAccountAction("Connection details", in: app)
      app.swipeUp()
      XCTAssertTrue(app.buttons["transport-clear"].wait(for: \.isHittable, toEqual: true, timeout: 4))
      XCTAssertEqual(app.staticTexts["transport-state"].label, "State: idle")
    }
    openCapture()
    let start = app.buttons["transport-start"]
    start.tap()
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: recording")
    app.buttons["transport-copy"].tap()
    XCTAssertTrue(app.staticTexts["Copied numeric diagnostics."].waitForExistence(timeout: 3))
    returnToSettings(in: app)
    closeSettings(in: app)
    selectMusicLibrary("Live recordings", in: app)
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 5))
    openCapture()
    start.tap()
    app.buttons["transport-clear"].tap()
    XCTAssertEqual(app.staticTexts["transport-state"].label, "State: idle")
    returnToSettings(in: app)
    closeSettings(in: app)
    XCTAssertTrue(app.buttons["Open After the last train"].waitForExistence(timeout: 3))
  }

  @MainActor func testLargeTextPlayerAndMiniPlayer() throws {
    continueAfterFailure = false
    let app = launchFixture("--large-text", "--appearance-dark", transportArgument)
    openQuietHours(app)
    XCTAssertTrue(app.buttons["Play First light"].appears(within: 5))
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
    XCTAssertTrue(title.appears(within: 5))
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
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.isHittable)
    XCTAssertGreaterThanOrEqual(queue.frame.height, 44)
    XCTAssertGreaterThanOrEqual(queue.frame.minY, toggle.frame.maxY)
    capture("player-dark-large-text-controls", app: app)
    let quality = playerQualityMenu(app)
    XCTAssertGreaterThan(quality.frame.width, app.frame.width * 0.33)
  }

  @MainActor func testPlayerSheetWidthAndInterruptedDrag() throws {
    let app = launchPlaybackFixture()
    playQuietHours(app)
    let mini = app.buttons["mini-toggle"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    if mini.label == "Pause" { mini.tap() }
    app.buttons["Open now playing"].tap()
    let stage = app.otherElements["player-stage"]
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.waitForExistence(timeout: 3))
    XCTAssertTrue(queue.isHittable)
    let before = stage.frame
    XCTAssertGreaterThan(before.height, 0)
    print("PLAYER_SHEET_BEFORE app=\(app.frame) stage=\(before)")
    XCTAssertEqual(before.minX, app.frame.minX, accuracy: 2)
    XCTAssertEqual(before.width, app.frame.width, accuracy: 2)
    let bar = app.navigationBars["Now playing"]
    XCTAssertTrue(bar.exists)
    let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.23, dy: 0.4))
    let end = start.withOffset(CGVector(dx: 0, dy: min(24, bar.frame.height / 2)))
    start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
    let settled = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        guard let frame = try? stage.snapshot().frame, !frame.isEmpty else { return false }
        return abs(frame.minY - before.minY) <= 2 && abs(frame.height - before.height) <= 2
      }
    }
    if !settled.evaluate(with: nil) {
      XCTAssertEqual(
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: 3),
        .completed, "An interrupted downward drag returns to the same resting sheet")
    }
    XCTAssertTrue(queue.wait(for: \.isHittable, toEqual: true, timeout: 3))
    print("PLAYER_SHEET_AFTER app=\(app.frame) stage=\(stage.frame)")
    XCTAssertTrue(app.scrollViews["player-scroll"].exists)
    XCTAssertTrue(app.frame.contains(queue.frame))
    let art = stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
    art.press(forDuration: 0.08, thenDragTo: art.withOffset(CGVector(dx: 0, dy: 460)), withVelocity: .fast,
      thenHoldForDuration: 0)
    XCTAssertTrue(queue.waitForNonExistence(timeout: 3), "Dragging the cover dismisses the sheet")
    XCTAssertTrue(mini.isHittable)
    XCTAssertEqual(mini.label, "Play")
  }

  @MainActor func testPlayerCoverGesturesKeepThePausedTrack() throws {
    let app = openPausedPlayer()
    let stage = app.otherElements["player-stage"]
    let mini = app.buttons["Open now playing"]
    let close = app.buttons["close-player"]

    func drag(_ x: CGFloat, _ down: CGFloat, speed: CGFloat, hold: TimeInterval = 0) {
      let start = stage.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.35))
      start.press(forDuration: 0.055, thenDragTo: start.withOffset(CGVector(dx: 10, dy: down)),
        withVelocity: XCUIGestureVelocity(rawValue: speed), thenHoldForDuration: hold)
    }

    XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let initial = try visibleFrame(stage, timeout: 5)
    capture("player-actions-paused", app: app, screen: true)
    drag(0.5, 30, speed: 160, hold: 0.22)
    XCTAssertTrue(stage.wait(for: \.frame, toEqual: initial, timeout: 3))
    XCTAssertTrue(close.isHittable)
    XCTAssertEqual(stage.frame.minY, initial.minY, accuracy: 2)

    for distance: CGFloat in [48, 56, 36] {
      drag(0.48, distance, speed: 1800)
      XCTAssertTrue(stage.wait(for: \.frame, toEqual: initial, timeout: 3))
      XCTAssertTrue(close.isHittable)
      XCTAssertEqual(stage.frame.minY, initial.minY, accuracy: 2)
    }
    drag(0.48, 102, speed: 1800)
    XCTAssertTrue(close.waitForNonExistence(timeout: 3), "Fast cover pull did not dismiss")
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    mini.tap()
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    XCTAssertEqual(currentPlayerTitle(app), "First light")
    XCTAssertEqual(app.staticTexts["player-elapsed"].label, "0:07")

    drag(0.25, 215, speed: 420)
    XCTAssertTrue(close.waitForNonExistence(timeout: 3))
    XCTAssertTrue(mini.isHittable)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")

    mini.tap()
    let heading = app.buttons["player-artist-shelf-heading"]
    let cover = app.buttons["player-cover"]
    XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(cover.isSelected)
    let drawer = app.scrollViews["player-scroll"]
    let utilities = try visibleFrame(app.otherElements["player-utilities"], timeout: 5)
    let transport = app.buttons["player-toggle"].frame
    XCTAssertTrue(heading.waitForExistence(timeout: 5))
    XCTAssertGreaterThanOrEqual(heading.frame.minY, drawer.frame.maxY - 1)
    if app.frame.width <= 540 && app.frame.height > app.frame.width {
      let above = utilities.minY - transport.maxY
      let below = app.frame.maxY - utilities.maxY
      XCTAssertGreaterThanOrEqual(heading.frame.minY, app.frame.maxY - 1)
      XCTAssertGreaterThanOrEqual(above, 8)
      XCTAssertGreaterThanOrEqual(below, 8)
      XCTAssertEqual(above, below, accuracy: 8)
    }
    let similar = drawer.buttons["similar-artist-fixture-artist-1"]
    XCTAssertFalse(similar.exists)
    stage.swipeUp()
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(drawer.scrollViews["player-artist-albums"].waitForExistence(timeout: 5))
    XCTAssertTrue(similar.waitForExistence(timeout: 5))
    if !similar.isHittable { drawer.swipeUp() }
    XCTAssertTrue(similar.wait(for: \.isHittable, toEqual: true, timeout: 3))
    XCTAssertTrue(close.isHittable)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("player-artist-discovery", app: app, screen: true)
    similar.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].wait(for: \.label, toEqual: "Mira Sol", timeout: 6))
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
  }

  @MainActor private func dismissPausedPlayer(_ app: XCUIApplication, title: String) {
    let handle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
    handle.press(forDuration: 0.05, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 450)))
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 3))
    XCTAssertFalse(app.buttons["close-player"].exists)
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }
}
