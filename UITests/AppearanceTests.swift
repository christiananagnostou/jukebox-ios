import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func testOverflowTextMotionLifecycleAndStableActions() throws {
    let app = launchFixture(transportArgument, "--text-layout", "--appearance-dark")
    let title = app.staticTexts["text-motion-reading"]
    let action = app.buttons["text-motion-action"]
    func waitValue(_ value: String, _ selected: XCUIElement? = nil, line: UInt = #line) {
      let element = selected ?? title
      XCTAssertTrue(
        hasValue(value, in: element), "Expected \(value), observed \(element.value as? String ?? "missing")",
        line: line)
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
    let edge = fade.frame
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
      try brightness(CGPoint(x: edge.minX + 1, y: edge.midY)),
      try brightness(CGPoint(x: edge.maxX - 1, y: edge.midY)) - 300,
      "RTL must fade at trailing/left, retaining the leading/right edge")
    capture("overflow-text-rtl-renamed-resized", app: app)
    action.tap()
    XCTAssertEqual(app.staticTexts["text-action-count"].label, "Actions: 1")
    let scroll = app.scrollViews["text-motion-scroll"]
    let viewport = scroll.frame
    let lower = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
    let upper = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
    lower.press(forDuration: 0.1, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertFalse(title.isHittable)
    waitValue("static")
    let bottom = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
    upper.press(forDuration: 0.1, thenDragTo: bottom, withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(viewport.contains(try visibleFrame(title, timeout: 4)))
    XCTAssertTrue(title.isHittable)
    waitValue("moving")
    app.buttons["Retire"].tap()
    XCTAssertFalse(title.exists)
    app.buttons["Retire"].tap()
    waitValue("moving")
    app.terminate()
  }

  @MainActor func testLongSoundtrackRowsKeepCompactIndependentActions() throws {
    let app = makeApp()
    let title =
      "The crossing — Original motion picture soundtrack · Complete orchestral score and extended recording (anniversary remastered edition)"
    var normalHeight: CGFloat = 0
    for large in [false, true] {
      app.launchArguments =
        ["--fixture", "--muted"] + (large ? ["--large-text", "--appearance-dark"] : [])
      app.launch()
      openSoundtrack(app, timeout: 8)
      let row = app.buttons["song-fixture-album-2-track-0"]
      let more = app.buttons["song-actions-fixture-album-2-track-0"]
      if large { revealInBrowse(more, app: app) }
      XCTAssertTrue(row.waitForExistence(timeout: 5))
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
    let app = makeApp()
    var normalHeadingHeight: CGFloat?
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
      if large { revealInBrowse(app.staticTexts["Discs"], app: app) }
      XCTAssertTrue(app.staticTexts["Discs"].exists)
      XCTAssertTrue(app.staticTexts["music-overview"].exists)
      capture(large ? "album-metadata-accessibility" : "album-metadata-expanded", app: app)
      if large { revealInBrowse(details, app: app, up: false) }
      details.tap()
      XCTAssertTrue(app.staticTexts["music-overview"].waitForNonExistence(timeout: 3))
      let artist = app.buttons["North Window"]
      if large { revealInBrowse(artist, app: app, up: false) }
      artist.tap()
      let about = app.buttons["artist-information"]
      XCTAssertTrue(about.waitForExistence(timeout: 5))
      about.tap()
      XCTAssertTrue(app.staticTexts["music-overview"].waitForExistence(timeout: 5))
      capture(large ? "artist-about-accessibility" : "artist-about-expanded", app: app)
      app.buttons["close-artist-information"].tap()
      XCTAssertTrue(app.staticTexts["music-overview"].waitForNonExistence(timeout: 3))
      openAccountAction("Connection details", in: app)
      XCTAssertTrue(app.staticTexts["connection-server-address"].waitForExistence(timeout: 5))
      capture("connection-shared-surface", app: app)
      returnToSettings(in: app)
      app.terminate()
      app.launchArguments = ["--fixture", "--muted", transportArgument, "--quick-connect-fixture"]
      if large { app.launchArguments += ["--large-text", "--appearance-dark"] }
      app.launch()
      XCTAssertTrue(app.textFields["sign-in-server"].waitForExistence(timeout: 5))
      let heading = app.staticTexts["Connect to Jellyfin"]
      XCTAssertTrue(heading.waitForExistence(timeout: 3))
      if large {
        XCTAssertGreaterThan(heading.frame.height, try XCTUnwrap(normalHeadingHeight))
      } else {
        normalHeadingHeight = heading.frame.height
      }
      capture(large ? "connect-shared-accessibility" : "connect-shared-surface", app: app)
      app.terminate()
    }
  }

  @MainActor func testRootHeaderNativeEdgesAndMenus() throws {
    let app = launchPlaybackFixture()
    let tabs = app.tabBars.firstMatch
    XCTAssertTrue(tabs.buttons["Home"].waitForExistence(timeout: 8))
    let media = app.buttons["media-picker"]
    let account = app.buttons["Accounts"]
    let customize = app.buttons["home-customize"]
    for destination in ["Home", "Search", "Library"] {
      let tab = tabs.buttons[destination]
      XCTAssertEqual(tab.label, destination)
      XCTAssertTrue(tab.isHittable)
      tab.tap()
      XCTAssertTrue(tab.isSelected)
      let window = app.frame
      func checkedControl(_ control: XCUIElement) -> (frame: CGRect, hittable: Bool) {
        XCTAssertTrue(control.waitForExistence(timeout: 3))
        let hittable = control.isHittable
        let frame = control.frame
        XCTAssertTrue(hittable)
        XCTAssertGreaterThanOrEqual(frame.height + 1e-6, 44)
        XCTAssertGreaterThanOrEqual(frame.width + 1e-6, 44)
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX)
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX)
        return (frame, hittable)
      }
      let picker = checkedControl(media)
      let profile = checkedControl(account)
      XCTAssertEqual(app.buttons.matching(identifier: "media-picker").count, 1)
      XCTAssertEqual(app.buttons.matching(identifier: "music-library-picker").count, 0)
      XCTAssertLessThanOrEqual(picker.frame.minX - window.minX, 24)
      XCTAssertLessThanOrEqual(window.maxX - profile.frame.maxX, 24)
      XCTAssertLessThanOrEqual(picker.frame.maxX, profile.frame.minX + 2)
      XCTAssertEqual(picker.frame.midY, profile.frame.midY, accuracy: 2)
      if destination == "Home" {
        XCTAssertTrue(customize.isHittable)
        let frame = customize.frame
        XCTAssertLessThanOrEqual(frame.maxX, profile.frame.minX + 2)
        XCTAssertEqual(frame.midY, profile.frame.midY, accuracy: 2)
      } else {
        XCTAssertFalse(customize.exists)
      }
      let bounds: [String: Any] = [
        "destination": destination, "appWidth": window.width,
        "mediaX": picker.frame.minX, "mediaWidth": picker.frame.width,
        "accountX": profile.frame.minX, "accountWidth": profile.frame.width,
        "mediaHittable": picker.hittable,
        "accountHittable": profile.hittable,
      ]
      let data = try JSONSerialization.data(withJSONObject: bounds, options: [.sortedKeys])
      let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
      attachment.name = "Header33-" + destination
      attachment.lifetime = .keepAlways
      add(attachment)
      media.tap()
      let selectedMusic = app.buttons["Music"]
      XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
      XCTAssertTrue(selectedMusic.isSelected)
      XCTAssertFalse(app.buttons["Search music"].exists)
      selectedMusic.tap()
      XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
      openMusicLibraries(app)
      let selectedLibrary = app.buttons["Music"]
      XCTAssertTrue(selectedLibrary.waitForExistence(timeout: 3))
      XCTAssertTrue(selectedLibrary.isSelected)
      selectedLibrary.tap()
      XCTAssertTrue(selectedLibrary.waitForNonExistence(timeout: 3))
      account.tap()
      let details = app.buttons["Connection details"]
      XCTAssertTrue(details.waitForExistence(timeout: 3))
      XCTAssertTrue(details.isHittable)
      closeSettings(in: app)
      XCTAssertTrue(details.waitForNonExistence(timeout: 3))
      XCTAssertTrue(tabs.buttons[destination].isSelected)
      if destination == "Search" {
        let field = app.textFields["global-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let query = "header-fixture-no-match"
        let root = media.value as? String
        field.tap()
        field.typeText(query)
        let empty = app.staticTexts["No matches"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        media.tap()
        XCTAssertTrue(selectedMusic.waitForExistence(timeout: 3))
        selectedMusic.tap()
        XCTAssertTrue(selectedMusic.waitForNonExistence(timeout: 3))
        openMusicLibraries(app)
        XCTAssertTrue(selectedLibrary.waitForExistence(timeout: 3))
        selectedLibrary.tap()
        XCTAssertTrue(selectedLibrary.waitForNonExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, query)
        XCTAssertEqual(media.value as? String, root)
        if !searchKeyboard(app).exists { field.tap() }
        tapVisibleSearchGap(app, anchor: empty)
        assertSearchKeyboardDismissed(app)
        XCTAssertEqual(field.value as? String, query)
        XCTAssertEqual(media.value as? String, root)
      }
    }
  }

  @MainActor func testDecodedWidePortraitAndFailedArtRemainContained() throws {
    let app = launchFixture()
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
  @MainActor func testVisibleHomeCoversStayLoadedUnderCachePressure() {
    let app = launchFixture("--cover-pressure", "--appearance-dark")
    let available = app.staticTexts["5 of 5 covers available"]
    XCTAssertTrue(available.waitForExistence(timeout: 8))
    capture("covers-initial", app: app)
    app.buttons["Load 80 more covers"].tap()
    XCTAssertTrue(app.buttons["80 covers added, first evicted"].waitForExistence(timeout: 12))
    capture("covers-after-pressure", app: app)
    XCTAssertTrue(available.exists)
  }

  @MainActor func testDecodedArtworkPlaceholderLoadedFailureGeometry() throws {
    let app = launchFixture("--art-layout")
    let load = app.buttons["Load artwork"]
    XCTAssertTrue(load.waitForExistence(timeout: 8))
    let label = app.staticTexts["art-label"]
    let before = label.frame
    let covers = app.descendants(matching: .any).matching(identifier: "cover-art")
    let initial = covers.allElementsBoundByIndex.map(\.frame)
    XCTAssertEqual(initial.count, 3)
    func samples() throws -> [[Int]] {
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      let screen = app.frame
      return try initial.map { frame in
        try screenColor(
          image, screen: screen, xOffset: frame.minX - screen.minX + 0.63 * frame.width,
          y: frame.minY + 0.25 * frame.height)
      }
    }
    let placeholders = try samples()
    capture("art-placeholder", app: app)
    load.tap()
    for name in ["wide", "portrait", "square", "invalid"] {
      XCTAssertEqual(app.staticTexts["art-case"].label, name)
      XCTAssertEqual(label.frame, before)
      XCTAssertEqual(covers.allElementsBoundByIndex.map(\.frame), initial)
      for element in covers.allElementsBoundByIndex {
        XCTAssertEqual(element.frame.width, element.frame.height, accuracy: 0.5)
        XCTAssertEqual(element.value as? String, "loaded")
      }
      for (rgb, placeholder) in zip(try samples(), placeholders) {
        switch name {
        case "wide": XCTAssertGreaterThan(rgb[2] - rgb[0], 25, "Expected blue sky")
        case "portrait": XCTAssertGreaterThan(rgb[0] - rgb[2], 80, "Expected red sky")
        case "square":
          XCTAssertGreaterThan(rgb[1], 165)
          XCTAssertGreaterThan(rgb[1] - rgb[2], 25, "Expected gold sun")
        default: XCTAssertEqual(rgb, placeholder, "Invalid bytes should render the fallback")
        }
      }
      capture("art-" + name, app: app)
      app.buttons["Next artwork case"].tap()
    }
  }
  @MainActor func testCatalogErrorHasTruthfulRetry() throws {
    let app = launchFixture(transportArgument, "--catalog-error")
    XCTAssertTrue(app.buttons["Retry"].firstMatch.waitForExistence(timeout: 8))
    capture("dashboard-error", app: app)
    app.tabBars.buttons["Library"].tap()
    XCTAssertTrue(app.buttons["Retry"].waitForExistence(timeout: 5))
    let error = app.staticTexts["This music couldn’t load. Try again."]
    XCTAssertTrue(error.waitForExistence(timeout: 5))
    capture("music-error-retry", app: app)
    app.buttons["Retry"].tap()
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 5))
    XCTAssertTrue(error.waitForNonExistence(timeout: 3))
    openSearch(app)
    let field = app.textFields["global-search-field"].firstMatch
    field.typeText("North Window")
    XCTAssertTrue(
      app.staticTexts["Couldn’t load results. Try again."].firstMatch.waitForExistence(
        timeout: 5))
    app.scrollViews["music-collection"].coordinate(
      withNormalizedOffset: CGVector(dx: 0.985, dy: 0.6)
    ).tap()
    assertSearchKeyboardDismissed(app)
    XCTAssertEqual(field.value as? String, "North Window")
  }

  @MainActor func testTabletDarkLargeArtworkPlayer() throws {
    try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an actual iPad idiom")
    let app = launchFixture("--appearance-dark", "--large-text")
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
    XCTAssertTrue(app.buttons["player-queue"].isHittable)
    XCTAssertLessThanOrEqual(app.buttons["player-open-album"].frame.maxX, app.frame.maxX)
    capture("tablet-player-dark-large-controls", app: app)
    let toggle = app.buttons["player-toggle"]
    if toggle.label == "Pause" { toggle.tap() }
    let title = currentPlayerTitle(app)
    let list = openFullQueue(app)
    let current = list.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    XCTAssertTrue(current.waitForExistence(timeout: 3))
    XCTAssertEqual(current.value as? String, "Paused")
    XCTAssertTrue(current.isHittable)
    XCTAssertTrue(app.frame.contains(current.frame))
    XCTAssertGreaterThanOrEqual(current.frame.height, 44)
    capture("tablet-queue-dark-large", app: app)
    app.buttons["queue-history"].tap()
    XCTAssertTrue(app.buttons["queue-history"].wait(for: \.isSelected, toEqual: false, timeout: 3))
    XCTAssertTrue(app.buttons["close-player"].waitForExistence(timeout: 3))
    XCTAssertEqual(toggle.label, "Play")
  }

  @MainActor func testDarkLargeTextAlbum() throws {
    let app = launchFixture("--appearance-dark", "--large-text")
    openQuietHours(app)
    XCTAssertTrue(app.buttons["Play First light"].waitForExistence(timeout: 5))
    capture("album-dark-large-text", app: app)
    let frame = app.buttons["Play album"].frame
    XCTAssertGreaterThanOrEqual(frame.height, 44)
    XCTAssertLessThanOrEqual(frame.maxX, app.frame.maxX)
  }
}
