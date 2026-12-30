import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor private func launchThemeFixture(largeText: Bool = false) -> XCUIApplication {
    continueAfterFailure = false
    let app = makeApp()
    app.launchArguments = ["--fixture", "--muted"]
      + (largeText ? ["--large-text"] : [transportArgument, "--paused-album"])
    app.launchEnvironment["JUKEBOX_THEME_FIXTURE"] = UUID().uuidString
    addTeardownBlock {
      MainActor.assumeIsolated {
        if app.state != .notRunning { app.terminate() }
      }
    }
    app.launch()
    tapControl(app.buttons["Accounts"])
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    let row = app.buttons["settings-theme"]
    revealThemeControl(row, in: app)
    XCTAssertTrue(hasValue("Jukebox", in: row))
    row.tap()
    XCTAssertTrue(app.navigationBars["Theme"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.segmentedControls.buttons["System"].isSelected)
    XCTAssertFalse(app.buttons["Save theme"].exists)
    let gradient = app.switches["theme-mesh"].firstMatch
    XCTAssertTrue(gradient.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue("1", in: gradient))
    return app
  }

  @MainActor private func revealThemeControl(
    _ control: XCUIElement, in app: XCUIApplication, towardTop: Bool = false, line: UInt = #line
  ) {
    let top = app.navigationBars.firstMatch.frame.maxY
    let screen = app.frame
    for _ in 0..<5 {
      if control.exists && control.isHittable, (top..<screen.maxY).contains(control.frame.midY) { return }
      dragBrowsePage(app, points: screen.height * (towardTop ? 0.35 : -0.35))
    }
    XCTAssertTrue(control.isHittable, "Theme control out of reach: " + control.description, line: line)
  }

  @MainActor func testThemeFirstRowAfterScrollingAndChangingAppearance() throws {
    let app = launchThemeFixture()
    let preview = app.descendants(matching: .any)["theme-icon-preview"]
    let first = app.buttons["theme-jukebox"]
    let next = app.buttons["theme-gruvbox"]

    func checkPrints() throws {
      revealThemeControl(first, in: app, towardTop: true)
      XCTAssertEqual(first.frame.minY, next.frame.minY, accuracy: 1)
      let screen = app.frame
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      func top(of button: XCUIElement) throws -> [Int] {
        let frame = button.frame
        return try screenColor(image, screen: screen,
          xOffset: frame.minX - screen.minX + 14, y: frame.minY + 4)
      }
      let colors = try zip(top(of: first), top(of: next))
      XCTAssertGreaterThan(colors.reduce(0) { $0 + abs($1.0 - $1.1) }, 120,
        "The top of both prints should show distinct artwork above their labels")
    }

    try checkPrints()
    XCTAssertTrue(hasValue("Jukebox", in: preview))
    XCTAssertEqual(preview.label, "App icon matches theme")
    let fourAcross = abs(first.frame.midY - app.buttons["theme-nocturne"].frame.midY) < 2
    capture("theme-grid-first", app: app)
    tapControl(app.segmentedControls.buttons["Dark"])
    let mochi = app.buttons["theme-mochi"]
    revealThemeControl(mochi, in: app)
    tapControl(mochi)
    XCTAssertTrue(mochi.isSelected)
    dragBrowsePage(app, points: -app.frame.height * 0.25)
    try checkPrints()
    capture("theme-grid-mochi", app: app)
    let last = app.buttons["theme-eclipse"]
    revealThemeControl(last, in: app)
    XCTAssertTrue(last.isHittable)
    if fourAcross {
      for name in ["terrazzo", "meadow", "cherry"] {
        XCTAssertEqual(app.buttons["theme-" + name].frame.midY, last.frame.midY, accuracy: 2)
      }
    }
    capture("theme-grid-last-row", app: app)
    revealThemeControl(app.segmentedControls.buttons["Dark"], in: app, towardTop: true)
    try checkPrints()
    XCTAssertTrue(mochi.isSelected)
    XCTAssertTrue(hasValue("Mochi", in: preview))
    capture("theme-grid-return", app: app)
  }

  @MainActor func testThemeCollectionAndMixer() throws {
    let app = launchThemeFixture()
    let appearance = app.segmentedControls.buttons
    let gruvbox = app.buttons["theme-gruvbox"]
    let gradient = app.switches["theme-mesh"].firstMatch
    let mixer = app.buttons["theme-mixer"]
    let point = app.buttons["theme-point-0"]
    let intensity = app.sliders["theme-intensity"]
    let albumColors = app.switches["theme-album-colors"].firstMatch
    let row = app.buttons["settings-theme"]

    func galleryEdge() throws -> [Int] {
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      let inset = app.navigationBars["Theme"].frame.minX - app.frame.minX + 6
      return try screenColor(image, screen: app.frame, xOffset: inset, y: appearance["System"].frame.midY)
    }

    func checkDarkCanvas() throws {
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      let edge = try screenColor(image, screen: app.frame, y: app.buttons["Accounts"].frame.midY)
      XCTAssertLessThan(edge.reduce(0, +), 3 * 128, "Expected a dark canvas at the header edge")
    }

    func openMixer() {
      revealThemeControl(gradient, in: app, towardTop: true)
      XCTAssertTrue(hasValue("1", in: gradient))
      revealThemeControl(mixer, in: app)
      mixer.tap()
      XCTAssertTrue(app.navigationBars["Mixer"].waitForExistence(timeout: 5))
      XCTAssertTrue(point.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }

    let jukebox = app.buttons["theme-jukebox"]
    XCTAssertTrue(jukebox.isSelected)
    XCTAssertTrue(hasValue("1", in: albumColors))
    XCTAssertTrue(intensity.waitForExistence(timeout: 4))
    XCTAssertEqual(intensity.normalizedSliderPosition, 0.1, accuracy: 0.01)
    if app.navigationBars["Theme"].frame.width >= 390 {
      let fourth = app.buttons["theme-nocturne"]
      XCTAssertEqual(fourth.frame.midY, jukebox.frame.midY, accuracy: 2)
      XCTAssertGreaterThanOrEqual(fourth.frame.width, 44)
    }
    capture("theme-gallery-default", app: app)
    let initial = try galleryEdge()
    let modes = initial.reduce(0, +) < 3 * 128 ? ["Dark", "Light"] : ["Light", "Dark"]
    for name in modes {
      tapControl(appearance[name])
      XCTAssertTrue(appearance[name].isSelected)
      XCTAssertEqual(try galleryEdge().reduce(0, +) < 3 * 128, name == "Dark")
      tapControl(appearance["System"])
      XCTAssertTrue(appearance["System"].isSelected)
      for (channel, expected) in zip(try galleryEdge(), initial) {
        XCTAssertEqual(channel, expected, accuracy: 5)
      }
    }
    capture("theme-gallery-system-restored", app: app)
    tapControl(appearance["Dark"])
    revealThemeControl(gruvbox, in: app)
    tapControl(gruvbox)
    XCTAssertTrue(gruvbox.wait(for: \.isSelected, toEqual: true, timeout: 4))
    XCTAssertTrue(appearance["Dark"].isSelected)
    capture("theme-gallery-gruvbox", app: app)
    revealThemeControl(intensity, in: app, towardTop: true)
    func dragIntensity(from start: CGFloat, to end: CGFloat) {
      let thumb = intensity.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
      let edge = intensity.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
      thumb.press(forDuration: 0.12, thenDragTo: edge, withVelocity: .slow, thenHoldForDuration: 0.12)
    }
    dragIntensity(from: 0.16, to: -0.1)
    XCTAssertTrue(hasValue("0 percent", in: intensity))
    XCTAssertEqual(intensity.normalizedSliderPosition, 0)
    XCTAssertTrue(hasValue("1", in: gradient))
    dragIntensity(from: 0.1, to: 1.1)
    XCTAssertTrue(hasValue("100 percent", in: intensity))
    XCTAssertEqual(intensity.normalizedSliderPosition, 1)
    capture("theme-intensity-maximum", app: app)
    dragIntensity(from: 0.9, to: 0.62)
    let saved = intensity.normalizedSliderPosition
    XCTAssertEqual(saved, 0.65, accuracy: 0.08)
    XCTAssertTrue(hasValue("\(Int((saved * 100).rounded())) percent", in: intensity))
    albumColors.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    XCTAssertTrue(hasValue("0", in: albumColors))
    openMixer()
    XCTAssertFalse(intensity.exists)
    let initialX = point.frame.midX
    func movePoint() {
      let start = point.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      start.press(forDuration: 0.12, thenDragTo: start.withOffset(CGVector(dx: 48, dy: 0)),
        withVelocity: .slow, thenHoldForDuration: 0.15)
      XCTAssertGreaterThan(point.frame.midX, initialX + 10)
    }
    movePoint()
    tapControl(app.buttons["theme-restore-mix"])
    XCTAssertEqual(point.frame.midX, initialX, accuracy: 2)
    movePoint()
    let movedX = point.frame.midX
    capture("theme-mixer", app: app)
    tapControl(app.navigationBars["Mixer"].buttons["BackButton"])
    XCTAssertEqual(intensity.normalizedSliderPosition, saved, accuracy: 0.03)
    returnToSettings(in: app)
    XCTAssertTrue(hasValue("Gruvbox", in: row))
    capture("theme-settings", app: app)
    closeSettings(in: app)

    XCTAssertTrue(app.browseTabButtons["Home"].isSelected)
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.wait(for: \.isHittable, toEqual: true, timeout: 6))
    try checkDarkCanvas()
    capture("theme-home", app: app)
    tapControl(app.browseTabButtons["Library"])
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 6))
    try checkDarkCanvas()
    capture("theme-library", app: app)
    openCollection("Books", app: app)
    XCTAssertTrue(app.buttons["media-item-coast"].firstMatch.waitForExistence(timeout: 6))
    capture("theme-books", app: app)

    app.terminate()
    app.launch()
    XCTAssertTrue(app.buttons["Accounts"].waitForExistence(timeout: 8))
    try checkDarkCanvas()
    tapControl(mini)
    XCTAssertTrue(app.buttons["player-toggle"].wait(for: \.label, toEqual: "Play", timeout: 5))
    capture("theme-player", app: app)
    tapControl(app.buttons["close-player"])

    openAccountAction("settings-theme", in: app)
    XCTAssertTrue(gruvbox.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(appearance["Dark"].isSelected)
    XCTAssertTrue(hasValue("0", in: albumColors))
    XCTAssertEqual(intensity.normalizedSliderPosition, saved, accuracy: 0.03)
    openMixer()
    XCTAssertEqual(point.frame.midX, movedX, accuracy: 2)
    tapControl(app.navigationBars["Mixer"].buttons["BackButton"])
    let nord = app.buttons["theme-nord"]
    revealThemeControl(nord, in: app)
    tapControl(nord)
    XCTAssertTrue(nord.isSelected)
    revealThemeControl(appearance["Dark"], in: app, towardTop: true)
    XCTAssertTrue(appearance["Dark"].isSelected)
    XCTAssertEqual(intensity.normalizedSliderPosition, saved, accuracy: 0.03)
    openMixer()
    XCTAssertEqual(point.frame.midX, initialX, accuracy: 2)
    capture("theme-mixer-nord", app: app)
    tapControl(app.navigationBars["Mixer"].buttons["BackButton"])
    gradient.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    XCTAssertTrue(hasValue("0", in: gradient))
    XCTAssertFalse(intensity.exists)
    tapControl(app.buttons["theme-reset"])
    tapControl(app.buttons["Reset Theme"])
    XCTAssertTrue(jukebox.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(hasValue("Jukebox", in: app.descendants(matching: .any)["theme-icon-preview"]))
    XCTAssertTrue(appearance["System"].isSelected)
    XCTAssertTrue(hasValue("1", in: gradient))
    XCTAssertTrue(hasValue("1", in: albumColors))
    XCTAssertEqual(intensity.normalizedSliderPosition, 0.1, accuracy: 0.01)
    capture("theme-gallery-reset", app: app)
    tapControl(gruvbox)
    openMixer()
    XCTAssertEqual(point.frame.midX, initialX, accuracy: 2)
  }

  @MainActor func testThemePalettesAndFlatBackground() throws {
    let app = launchThemeFixture()
    let light = app.segmentedControls.buttons["Light"]
    let gradient = app.switches["theme-mesh"].firstMatch
    let row = app.buttons["settings-theme"]

    func selectPalette(_ name: String) {
      let tile = app.buttons["theme-" + name]
      revealThemeControl(tile, in: app)
      tapControl(tile)
      XCTAssertTrue(tile.isSelected)
    }

    func checkFlatLightAppearance() {
      XCTAssertTrue(light.wait(for: \.isSelected, toEqual: true, timeout: 5))
      XCTAssertTrue(hasValue("0", in: gradient))
      XCTAssertFalse(app.buttons["theme-mixer"].exists)
    }

    tapControl(light)
    selectPalette("nord")
    capture("theme-gallery-nord", app: app)
    selectPalette("nocturne")
    capture("theme-gallery-nocturne", app: app)
    selectPalette("lagoon")
    capture("theme-gallery-lagoon", app: app)
    selectPalette("mochi")
    capture("theme-gallery-mochi", app: app)
    let sleep = app.buttons["Let Mochi sleep"]
    revealThemeControl(sleep, in: app, towardTop: true)
    tapControl(sleep)
    XCTAssertTrue(app.buttons["Wake Mochi"].exists)
    revealThemeControl(gradient, in: app, towardTop: true)
    gradient.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    XCTAssertTrue(hasValue("0", in: gradient))
    XCTAssertFalse(app.buttons["theme-mixer"].exists)
    returnToSettings(in: app)
    XCTAssertTrue(hasValue("Mochi", in: row))
    closeSettings(in: app)
    app.terminate()
    app.launch()
    tapControl(app.browseTabButtons["Library"])
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 6))
    capture("theme-flat-library", app: app)
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let screen = app.frame
    for fraction in [0.28, 0.47, 0.66] {
      let pixel = try screenColor(image, screen: screen, xOffset: 3, y: screen.height * fraction)
      for (channel, expected) in zip(pixel, [255, 242, 241]) {
        XCTAssertEqual(channel, expected, accuracy: 5)
      }
    }

    openAccountAction("settings-theme", in: app)
    checkFlatLightAppearance()
    let mochi = app.buttons["theme-mochi"]
    revealThemeControl(mochi, in: app)
    XCTAssertTrue(mochi.isSelected)
    for name in [
      "espresso", "matcha", "indigo", "ember", "rosewater", "alpine", "aurora",
      "solstice", "plum", "graphite", "arcade", "orchard", "twilight", "haze", "terrazzo",
      "meadow", "cherry", "eclipse",
    ] {
      let tile = app.buttons["theme-" + name]
      revealThemeControl(tile, in: app)
      XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
      if name == "aurora" {
        capture("theme-gallery-more", app: app)
        let indigo = app.buttons["theme-indigo"]
        if indigo.exists { XCTAssertFalse(indigo.isSelected, "A drag through the grid cannot change the palette") }
      }
    }
    let eclipse = app.buttons["theme-eclipse"]
    tapControl(eclipse)
    XCTAssertTrue(eclipse.isSelected)
    capture("theme-gallery-eclipse", app: app)
    returnToSettings(in: app)
    XCTAssertTrue(hasValue("Eclipse", in: row))
    tapControl(row)
    checkFlatLightAppearance()
    capture("theme-gallery-flat-eclipse", app: app)
  }

  @MainActor func testThemeCollectionLargeText() {
    let app = launchThemeFixture(largeText: true)
    let light = app.segmentedControls.buttons["Light"]
    tapControl(light)
    XCTAssertTrue(light.isSelected)
    let mixer = app.buttons["theme-mixer"]
    revealThemeControl(mixer, in: app)
    capture("theme-mesh-large", app: app)
    mixer.tap()
    XCTAssertTrue(app.navigationBars["Mixer"].waitForExistence(timeout: 5))
    for index in 0...2 {
      let point = app.buttons["theme-point-\(index)"]
      XCTAssertTrue(point.wait(for: \.isHittable, toEqual: true, timeout: 4))
      let frame = point.frame
      XCTAssertGreaterThanOrEqual(min(frame.width, frame.height) + 1e-6, 44)
    }
    capture("theme-mixer-large", app: app)
    tapControl(app.navigationBars["Mixer"].buttons["BackButton"])
    for name in ["jukebox", "gruvbox", "nord", "nocturne", "lagoon", "mochi", "espresso", "matcha"] {
      let choice = app.buttons["theme-" + name]
      revealThemeControl(choice, in: app)
      XCTAssertGreaterThanOrEqual(choice.frame.height, 44)
      XCTAssertLessThanOrEqual(choice.frame.maxX, app.frame.maxX)
      if name == "jukebox" {
        let albumColors = app.switches["theme-album-colors"].firstMatch
        XCTAssertTrue(albumColors.exists)
        let gap = choice.frame.minY - albumColors.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 160, "Only the selected theme header should separate controls and themes")
        capture("theme-icon-large", app: app)
      }
    }
    capture("theme-gallery-large", app: app)
    returnToSettings(in: app)
    XCTAssertTrue(hasValue("Jukebox", in: app.buttons["settings-theme"]), "Scrolling must never select a cover")
  }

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

  @MainActor func assertHomeTitle(_ name: String, in app: XCUIApplication) throws -> CGRect {
    let title = app.staticTexts["home-collection-title"]
    let box = try visibleFrame(title, timeout: 3)
    XCTAssertEqual(title.label, name)
    // UIKit can expose the correct label while compressing the rendered text to zero width.
    let screen = app.frame
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let samples = try stride(from: box.minX + 1, through: box.maxX - 1, by: 2).map { x in
      try screenColor(image, screen: screen, xOffset: x - screen.minX, y: box.midY).reduce(0, +)
    }
    let range = try XCTUnwrap(samples.max()) - XCTUnwrap(samples.min())
    XCTAssertGreaterThan(range, 3 * 48, "The collection name must be visible against the Home background")
    return box
  }

  @MainActor func testRootHeaderNativeEdgesAndMenus() throws {
    let app = launchPlaybackFixture()
    let tabs = app.browseTabButtons
    XCTAssertTrue(tabs["Home"].waitForExistence(timeout: 8))
    let media = app.buttons["media-picker"]
    let account = app.buttons["Accounts"]
    let customize = app.buttons["home-customize"]
    for destination in ["Home", "Search", "Library"] {
      let tab = tabs[destination]
      XCTAssertEqual(tab.identifier, destination)
      XCTAssertEqual(tab.label, destination == "Home" ? "Music overview" : destination)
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
      XCTAssertFalse(app.navigationBars.buttons["media-picker"].exists)
      XCTAssertLessThanOrEqual(profile.frame.minX - window.minX, 24)
      XCTAssertGreaterThan(picker.frame.minX, tabs["Library"].frame.maxX)
      XCTAssertEqual(picker.frame.midY, tab.frame.midY, accuracy: 2)
      if destination == "Home" {
        let frame = checkedControl(customize).frame
        let title = try assertHomeTitle("Music", in: app)
        XCTAssertGreaterThan(title.minX, profile.frame.maxX)
        XCTAssertLessThan(title.maxX, frame.minX)
        XCTAssertEqual(title.midY, profile.frame.midY, accuracy: 2)
        XCTAssertEqual(profile.frame.midX - window.minX, window.maxX - frame.midX, accuracy: 2)
        XCTAssertLessThanOrEqual(profile.frame.maxX, frame.minX + 2)
        XCTAssertLessThanOrEqual(window.maxX - frame.maxX, 24)
        XCTAssertEqual(frame.midY, profile.frame.midY, accuracy: 2)
      } else {
        XCTAssertFalse(customize.exists)
        XCTAssertFalse(app.staticTexts["home-collection-title"].exists)
        XCTAssertFalse(app.staticTexts[destination].exists)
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
      media.mediaButtonCenter.tap()
      let movies = app.buttons["collection-movies"]
      XCTAssertTrue(movies.waitForExistence(timeout: 3))
      XCTAssertTrue(media.isSelected)
      XCTAssertFalse(app.buttons["Search music"].exists)
      media.mediaButtonCenter.tap()
      XCTAssertTrue(movies.waitForNonExistence(timeout: 3))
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
      XCTAssertTrue(tabs[destination].isSelected)
      if destination == "Search" {
        let field = app.textFields["global-search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        let query = "header-fixture-no-match"
        let root = media.value as? String
        field.tap()
        field.typeText(query)
        let empty = app.staticTexts["No matches"]
        XCTAssertTrue(empty.waitForExistence(timeout: 6))
        media.mediaButtonCenter.tap()
        XCTAssertTrue(movies.waitForExistence(timeout: 3))
        media.mediaButtonCenter.tap()
        XCTAssertTrue(movies.waitForNonExistence(timeout: 3))
        openMusicLibraries(app)
        XCTAssertTrue(selectedLibrary.waitForExistence(timeout: 3))
        selectedLibrary.tap()
        XCTAssertTrue(selectedLibrary.waitForNonExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, query)
        XCTAssertEqual(media.value as? String, root)
        if !searchKeyboard(app).exists { field.tap() }
        tapVisibleSearchGap(app, anchor: empty, trailing: true)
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
    XCTAssertTrue(available.appears(within: 8))
    capture("covers-initial", app: app)
    app.buttons["Load 80 more covers"].tap()
    XCTAssertTrue(app.buttons["80 covers added, first evicted"].appears(within: 12))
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
    app.browseTabButtons["Library"].tap()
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
    tapVisibleSearchGap(app, anchor: app.buttons["Retry"].firstMatch, trailing: true)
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
    chooseQueueAction("Show up next", in: app)
    XCTAssertTrue(app.buttons["queue-actions"].wait(for: \.label, toEqual: "Up next", timeout: 3))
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
