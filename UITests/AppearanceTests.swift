import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func testOverflowTextMotionLifecycleAndStableActions() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = [
      "--fixture", "--muted", "--transport-ui=" + UUID().uuidString, "--text-layout",
      "--appearance-dark",
    ]
    app.launch()
    let title = app.staticTexts["text-motion-reading"]
    let action = app.buttons["text-motion-action"]
    func waitValue(_ value: String, _ selected: XCUIElement? = nil) {
      let element = selected ?? title
      let condition = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value == %@", value), object: element)
      XCTAssertEqual(XCTWaiter.wait(for: [condition], timeout: 4), .completed)
    }
    func pixels() throws -> Data {
      let screenshot = app.screenshot()
      let image = try XCTUnwrap(screenshot.image.cgImage)
      let factor = CGFloat(image.width) / app.frame.width
      let bounds = title.frame.insetBy(dx: 2, dy: 1)
      let crop = CGRect(
        x: bounds.minX * factor, y: bounds.minY * factor,
        width: bounds.width * factor, height: bounds.height * factor)
      return try XCTUnwrap(image.cropping(to: crop)).dataProvider!.data! as Data
    }
    capture("overflow-text-initial", app: app)
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts.matching(identifier: "text-motion-reading").count, 1)
    waitValue("moving")
    let initial = title.frame
    let actionFrame = action.frame
    let first = try pixels()
    Thread.sleep(forTimeInterval: 2.2)
    XCTAssertNotEqual(try pixels(), first, "Actual rendered glyphs must move inside the same slot")
    XCTAssertEqual(title.frame, initial)
    XCTAssertEqual(action.frame, actionFrame)
    waitValue("static", app.staticTexts["text-motion-short"])
    waitValue("static", app.staticTexts["text-motion-browse"])
    capture("overflow-text-moving", app: app)
    for control in ["Eligibility", "Parent allowance", "Reduce motion", "VoiceOver", "Scene phase"]
    {
      app.buttons[control].tap()
      waitValue("static")
      let still = try pixels()
      Thread.sleep(forTimeInterval: 0.35)
      XCTAssertEqual(try pixels(), still, "Suppressed motion must actually stop: " + control)
      XCTAssertEqual(title.frame, initial)
      XCTAssertEqual(action.frame, actionFrame)
      app.buttons[control].tap()
      waitValue("moving")
    }
    app.buttons["Rename"].tap()
    XCTAssertTrue(
      title.label.hasPrefix("A different name"), "Reused identity must expose fresh full text")
    waitValue("moving")
    app.buttons["Width"].tap()
    waitValue("moving")
    XCTAssertGreaterThan(title.frame.width, initial.width)
    app.buttons["Font"].tap()
    waitValue("moving")
    XCTAssertGreaterThan(title.frame.height, initial.height)
    app.buttons["Direction"].tap()
    waitValue("moving")
    let fade = app.descendants(matching: .any)["text-fade-witness"]
    let shot = app.screenshot()
    let bitmap = try XCTUnwrap(shot.image.cgImage)
    let scale = CGFloat(bitmap.width) / app.frame.width
    func brightness(_ point: CGPoint) throws -> Int {
      let crop = try XCTUnwrap(
        bitmap.cropping(
          to: CGRect(
            x: point.x * scale, y: point.y * scale, width: 1, height: 1)))
      var rgba = [UInt8](repeating: 0, count: 4)
      let context = try XCTUnwrap(
        CGContext(
          data: &rgba, width: 1, height: 1,
          bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
      return Int(rgba[0]) + Int(rgba[1]) + Int(rgba[2])
    }
    XCTAssertLessThan(
      try brightness(CGPoint(x: fade.frame.minX + 1, y: fade.frame.midY)),
      try brightness(CGPoint(x: fade.frame.maxX - 1, y: fade.frame.midY)) - 300,
      "RTL must fade at trailing/left, retaining the leading/right edge")
    capture("overflow-text-rtl-renamed-resized", app: app)
    action.tap()
    XCTAssertEqual(app.staticTexts["text-action-count"].label, "Actions: 1")
    let scroll = app.scrollViews["text-motion-scroll"]
    scroll.swipeUp()
    XCTAssertFalse(title.isHittable)
    waitValue("static")
    scroll.swipeDown()
    waitValue("moving")
    app.buttons["Retire"].tap()
    XCTAssertFalse(title.exists)
    app.buttons["Retire"].tap()
    waitValue("moving")
    app.terminate()
  }

  @MainActor func testLongSoundtrackRowsKeepCompactIndependentActions() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    let title =
      "The crossing — Original motion picture soundtrack · Complete orchestral score and extended recording (anniversary remastered edition)"
    var normalHeight: CGFloat = 0
    for large in [false, true] {
      app.launchArguments =
        ["--fixture", "--muted"] + (large ? ["--large-text", "--appearance-dark"] : [])
      app.launch()
      XCTAssertTrue(
        app.buttons[
          "Open Tides and timber · Complete orchestral soundtrack and extended anniversary edition"
        ].waitForExistence(timeout: 8))
      app.buttons[
        "Open Tides and timber · Complete orchestral soundtrack and extended anniversary edition"
      ].tap()
      let row = app.buttons["song-fixture-album-2-track-0"]
      XCTAssertTrue(row.waitForExistence(timeout: 5))
      let more = app.buttons["song-actions-fixture-album-2-track-0"]
      if large && !more.isHittable { app.scrollViews.firstMatch.swipeUp() }
      XCTAssertEqual(row.label, "Play " + title)
      XCTAssertGreaterThanOrEqual(row.frame.height, 44)
      XCTAssertGreaterThanOrEqual(more.frame.width, 44)
      XCTAssertLessThanOrEqual(row.frame.maxX, more.frame.minX + 1)
      XCTAssertLessThanOrEqual(more.frame.maxX, app.frame.maxX)
      if large {
        XCTAssertGreaterThan(row.frame.height, normalHeight)
      } else {
        normalHeight = row.frame.height
        XCTAssertLessThanOrEqual(normalHeight, 80)
      }
      capture(large ? "soundtrack-row-accessibility" : "soundtrack-row-compact", app: app)
      more.tap()
      XCTAssertTrue(app.buttons["Play next"].waitForExistence(timeout: 3))
      app.terminate()
    }
  }

  @MainActor func testMusicMetadataDisclosureAndSharedConnectionSurface() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    for large in [false, true] {
      app.launchArguments =
        ["--fixture", "--muted"]
        + (large ? ["--appearance-dark", "--large-text"] : ["--appearance-light"])
      app.launch()
      XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 8))
      app.buttons["Open The quiet hours"].tap()
      let details = app.buttons["Album details"]
      XCTAssertTrue(details.waitForExistence(timeout: 5))
      XCTAssertEqual(details.value as? String, "Collapsed")
      details.tap()
      XCTAssertTrue(app.staticTexts["Release year"].waitForExistence(timeout: 3))
      XCTAssertTrue(app.staticTexts["1998"].exists)
      XCTAssertTrue(app.staticTexts["Discs"].exists)
      XCTAssertTrue(app.staticTexts["music-overview"].exists)
      capture(large ? "album-metadata-accessibility" : "album-metadata-expanded", app: app)
      details.tap()
      XCTAssertFalse(app.staticTexts["music-overview"].exists)
      app.buttons["North Window"].tap()
      let about = app.buttons["artist-information"]
      XCTAssertTrue(about.waitForExistence(timeout: 5))
      about.tap()
      XCTAssertTrue(app.staticTexts["music-overview"].waitForExistence(timeout: 5))
      capture(large ? "artist-about-accessibility" : "artist-about-expanded", app: app)
      app.buttons["close-artist-information"].tap()
      XCTAssertFalse(app.staticTexts["music-overview"].exists)
      app.buttons["Accounts"].tap()
      app.buttons["Connection details"].tap()
      XCTAssertTrue(app.staticTexts["connection-server-address"].waitForExistence(timeout: 5))
      capture("connection-shared-surface", app: app)
      app.buttons["Done"].tap()
      app.terminate()
      app.launchArguments = ["--connect"]
      app.launch()
      XCTAssertTrue(app.textFields["sign-in-server"].waitForExistence(timeout: 5))
      capture(large ? "connect-shared-accessibility" : "connect-shared-surface", app: app)
      app.terminate()
    }
  }

  @MainActor func testRootHeaderNativeEdgesAndMenus() throws {
    continueAfterFailure = false
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + UUID().uuidString]
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launch()
    let tabs = app.tabBars.firstMatch
    XCTAssertTrue(tabs.buttons["Home"].waitForExistence(timeout: 8))
    let media = app.buttons["media-picker"]
    let library = app.buttons["music-library-picker"]
    let account = app.buttons["Accounts"]
    for destination in ["Home", "Search", "Library"] {
      tabs.buttons[destination].tap()
      XCTAssertTrue(tabs.buttons[destination].isSelected)
      for control in [media, library, account] {
        XCTAssertTrue(control.waitForExistence(timeout: 3))
        XCTAssertTrue(control.isHittable)
        XCTAssertGreaterThanOrEqual(control.frame.height + 1e-6, 44)
        XCTAssertGreaterThanOrEqual(control.frame.width + 1e-6, 44)
        XCTAssertGreaterThanOrEqual(control.frame.minX, app.frame.minX)
        XCTAssertLessThanOrEqual(control.frame.maxX, app.frame.maxX)
      }
      XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
      XCTAssertEqual(app.buttons.matching(identifier: "music-library-picker").count, 1)
      XCTAssertLessThanOrEqual(media.frame.minX - app.frame.minX, 24)
      XCTAssertLessThanOrEqual(app.frame.maxX - account.frame.maxX, 24)
      XCTAssertLessThan(media.frame.maxX, library.frame.minX)
      XCTAssertLessThanOrEqual(library.frame.maxX, account.frame.minX + 2)
      XCTAssertEqual(library.frame.midY, account.frame.midY, accuracy: 2)
      let bounds: [String: Any] = [
        "destination": destination, "appWidth": app.frame.width,
        "mediaX": media.frame.minX, "mediaWidth": media.frame.width,
        "libraryX": library.frame.minX, "libraryWidth": library.frame.width,
        "accountX": account.frame.minX, "accountWidth": account.frame.width,
        "mediaHittable": media.isHittable, "libraryHittable": library.isHittable,
        "accountHittable": account.isHittable,
      ]
      let data = try JSONSerialization.data(withJSONObject: bounds, options: [.sortedKeys])
      let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
      attachment.name = "Header33-" + destination
      attachment.lifetime = .keepAlways
      add(attachment)
      media.tap()
      let selectedMusic = app.buttons["media-Music"]
      XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
      XCTAssertTrue(selectedMusic.isSelected)
      selectedMusic.tap()
      XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
      library.tap()
      let selectedLibrary = app.buttons["music-library-fixture-music"]
      XCTAssertTrue(selectedLibrary.waitForExistence(timeout: 3))
      XCTAssertTrue(selectedLibrary.isSelected)
      selectedLibrary.tap()
      XCTAssertTrue(selectedLibrary.waitForNonExistence(timeout: 3))
      account.tap()
      let details = app.buttons["Connection details"]
      XCTAssertTrue(details.waitForExistence(timeout: 3))
      XCTAssertTrue(details.isHittable)
      app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.82)).tap()
      XCTAssertTrue(details.waitForNonExistence(timeout: 3))
      XCTAssertTrue(tabs.buttons[destination].isSelected)
      if destination == "Search" {
        let field = app.textFields["global-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let query = "header-fixture-no-match"
        let root = library.value as? String
        field.tap()
        field.typeText(query)
        let empty = app.staticTexts["No matches"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        media.tap()
        XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
        selectedMusic.tap()
        XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
        library.tap()
        XCTAssertTrue(selectedLibrary.waitForExistence(timeout: 3))
        selectedLibrary.tap()
        XCTAssertTrue(selectedLibrary.waitForNonExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, query)
        XCTAssertEqual(library.value as? String, root)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        tapVisibleSearchGap(app, anchor: empty)
        assertSearchKeyboardDismissed(app)
        XCTAssertEqual(field.value as? String, query)
        XCTAssertEqual(library.value as? String, root)
      }
    }
  }

  @MainActor func testDecodedWidePortraitAndFailedArtRemainContained() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted"]
    app.launch()
    let wide = app.buttons["Open The quiet hours"]
    XCTAssertTrue(wide.waitForExistence(timeout: 8))
    XCTAssertEqual(wide.frame.width, wide.frame.height, accuracy: 0.5)
    XCTAssertGreaterThanOrEqual(wide.frame.minX, 16)
    capture("decoded-wide-dashboard", app: app)
    wide.tap()
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    capture("decoded-wide-album-rows", app: app)
    app.buttons["Play album"].tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 5))
    capture("decoded-wide-mini", app: app)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    capture("decoded-wide-player", app: app)
  }
  @MainActor func testDecodedArtworkPlaceholderLoadedFailureGeometry() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--art-layout"]
    app.launch()
    let load = app.buttons["Load artwork"]
    XCTAssertTrue(load.waitForExistence(timeout: 8))
    let label = app.staticTexts["art-label"]
    let before = label.frame
    capture("art-placeholder", app: app)
    load.tap()
    for name in ["wide", "portrait", "square", "invalid"] {
      XCTAssertEqual(app.staticTexts["art-case"].label, name)
      XCTAssertEqual(label.frame, before)
      let covers = app.descendants(matching: .any).matching(identifier: "cover-art")
      XCTAssertEqual(covers.count, 3)
      for element in covers.allElementsBoundByIndex {
        XCTAssertEqual(element.frame.width, element.frame.height, accuracy: 0.5)
      }
      capture("art-" + name, app: app)
      app.buttons["Next artwork case"].tap()
    }
  }
  @MainActor func testCatalogErrorHasTruthfulRetry() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--catalog-error"]
    app.launch()
    XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 8))
    capture("dashboard-error", app: app)
    app.tabBars.buttons["Library"].tap()
    XCTAssertTrue(app.buttons["Retry"].waitForExistence(timeout: 5))
    app.buttons["Retry"].tap()
    XCTAssertTrue(
      app.staticTexts["This music couldn’t load. Try again."].waitForExistence(timeout: 5))
    capture("music-error-retry", app: app)
    openSearch(app)
    let field = app.textFields["global-search-field"].firstMatch
    field.typeText("North Window")
    XCTAssertTrue(
      app.staticTexts["This music couldn’t load. Try again."].firstMatch.waitForExistence(
        timeout: 5))
    app.scrollViews["music-collection"].coordinate(
      withNormalizedOffset: CGVector(dx: 0.985, dy: 0.6)
    ).tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
  }

  @MainActor func testTabletDarkLargeArtworkPlayer() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an actual iPad idiom")
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--appearance-dark", "--large-text"]
    app.launch()
    let open = app.buttons["Open The quiet hours"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    let emptyTitle = app.staticTexts["Find your next album"]
    XCTAssertLessThanOrEqual(emptyTitle.frame.maxX, app.frame.maxX)
    capture("tablet-dashboard-dark-large", app: app)
    open.tap()
    XCTAssertTrue(app.buttons["Play album"].waitForExistence(timeout: 5))
    capture("tablet-album-dark-large", app: app)
    app.buttons["Play album"].tap()
    XCTAssertTrue(app.buttons["Open now playing"].waitForExistence(timeout: 5))
    let miniBounds = app.otherElements["mini-player"].frame
    XCTAssertLessThanOrEqual(app.staticTexts["mini-artist"].frame.maxY, miniBounds.maxY)
    app.buttons["Open now playing"].tap()
    XCTAssertTrue(app.buttons["player-toggle"].waitForExistence(timeout: 5))
    capture("tablet-player-dark-large", app: app)
    let queue = app.buttons["player-queue"]
    let quality = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Streaming quality:")
    ).firstMatch
    let playerScroll = app.scrollViews.containing(.button, identifier: "player-toggle").firstMatch
    XCTAssertTrue(playerScroll.waitForExistence(timeout: 3))
    for _ in 0..<5 {
      if queue.isHittable && playerScroll.frame.contains(queue.frame)
        && playerScroll.frame.contains(quality.frame)
      {
        break
      }
      playerScroll.swipeUp()
    }
    XCTAssertTrue(queue.isHittable)
    XCTAssertTrue(quality.isHittable)
    XCTAssertTrue(playerScroll.frame.contains(queue.frame))
    XCTAssertTrue(playerScroll.frame.contains(quality.frame))
    XCTAssertLessThanOrEqual(app.buttons["player-open-album"].frame.maxX, app.frame.maxX)
    capture("tablet-player-dark-large-controls", app: app)
    let toggle = app.buttons["player-toggle"]
    if toggle.label == "Pause" { toggle.tap() }
    let title = currentPlayerTitle(app)
    queue.tap()
    let list = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    let current = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    XCTAssertTrue(current.waitForExistence(timeout: 3))
    XCTAssertEqual(current.value as? String, "Paused")
    XCTAssertTrue(current.isHittable)
    XCTAssertTrue(app.frame.contains(current.frame))
    XCTAssertGreaterThanOrEqual(current.frame.height, 44)
    capture("tablet-queue-dark-large", app: app)
    app.navigationBars["Queue"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.buttons["close-player"].waitForExistence(timeout: 3))
    XCTAssertEqual(toggle.label, "Play")
  }

  @MainActor func testDarkLargeTextAlbum() throws {
    let app = XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
    app.launchArguments = ["--fixture", "--muted", "--appearance-dark", "--large-text"]
    app.launch()
    let open = app.buttons["Open The quiet hours"]
    XCTAssertTrue(open.waitForExistence(timeout: 8))
    open.tap()
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    capture("album-dark-large-text", app: app)
    let frame = app.buttons["Play album"].frame
    XCTAssertGreaterThanOrEqual(frame.height, 44)
    XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX)
  }
}
