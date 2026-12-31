import UIKit
import Vision
import XCTest

extension JukeboxUITests {
  #if targetEnvironment(simulator)
    @MainActor func testAirPlayFromLeadingLabel() throws {
      continueAfterFailure = false
      let app = launchFixture(transportArgument, "--transfer-fixture")
      pairDesktop(in: app)
      let here = app.buttons["output-phone"]
      XCTAssertTrue(here.wait(for: \.isHittable, toEqual: true, timeout: 6))
      here.tap()
      XCTAssertTrue(here.waitForNonExistence(timeout: 10))
      returnToSettings(in: app)
      closeSettings(in: app)
      let mini = app.buttons["Open now playing"]
      XCTAssertTrue(mini.waitForExistence(timeout: 6))
      mini.tap()
      app.buttons["player-devices"].tap()
      let row = app.descendants(matching: .any).matching(identifier: "player-route").firstMatch
      XCTAssertTrue(row.waitForExistence(timeout: 5))
      capture("airplay-ready", app: app)
      let presenting = XCTDarwinNotificationExpectation(
        notificationName: "dev.jukebox.ios.fixture.presenting-routes")
      row.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.5)).tap()
      wait(for: [presenting], timeout: 5)
      capture("airplay-tapped", app: app, screen: true)
    }
  #endif

  @MainActor func testPlayHereMovesTheSameSongInBothDirections() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--transfer-fixture")
    pairDesktop(in: app)
    let here = app.buttons["output-phone"]
    XCTAssertTrue(here.waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["output-desktop"].wait(for: \.isSelected, toEqual: true, timeout: 6))
    XCTAssertFalse(app.staticTexts["Up next"].exists)
    XCTAssertFalse(app.staticTexts["Playing here"].exists)
    XCTAssertTrue(app.buttons["output-desktop"].isHittable)
    capture("Playback devices — Mac selected", app: app)
    here.tap()
    XCTAssertTrue(!here.exists || here.waitForNonExistence(timeout: 10))
    returnToSettings(in: app)
    closeSettings(in: app)
    let miniToggle = app.buttons["mini-toggle"]
    XCTAssertTrue((miniToggle.exists && miniToggle.label == "Pause")
      || miniToggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    miniToggle.tap()
    XCTAssertTrue(miniToggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    let title = app.staticTexts["mini-title"]
    XCTAssertTrue(title.waitForExistence(timeout: 6))
    XCTAssertEqual(title.label, "First light")
    title.tap()
    let devices = app.buttons["player-devices"]
    XCTAssertTrue(devices.waitForExistence(timeout: 4))
    let toggle = app.buttons["player-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    let localName = UIDevice.current.userInterfaceIdiom == .pad ? "This iPad" : "This iPhone"
    XCTAssertTrue(hasValue(localName, in: devices))
    XCTAssertEqual(currentPlayerTitle(app), "First light")
    devices.tap()
    let mac = app.buttons["output-desktop"]
    XCTAssertTrue(mac.waitForExistence(timeout: 4))
    XCTAssertTrue(mac.isEnabled)
    XCTAssertTrue(app.buttons["output-phone"].isSelected)
    XCTAssertEqual(app.buttons["output-phone"].label, localName)
    let airPlay = app.descendants(matching: .any).matching(identifier: "player-route").firstMatch
    XCTAssertTrue(airPlay.waitForExistence(timeout: 4))
    XCTAssertEqual(airPlay.frame.width, mac.frame.width, accuracy: 4)
    capture("player-devices-airplay", app: app)
    mac.tap()
    XCTAssertTrue(mac.waitForNonExistence(timeout: 10))
    XCTAssertTrue(hasValue("Studio", in: devices))
    XCTAssertEqual(toggle.label, "Play")
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    let destination = XCTAttachment(screenshot: app.screenshot())
    destination.name = "Now Playing — on a Mac"
    destination.lifetime = .keepAlways
    add(destination)
    app.buttons["close-player"].tap()
    XCTAssertTrue(app.staticTexts["mini-title"].wait(for: \.label, toEqual: "First light", timeout: 5))
    XCTAssertTrue(miniToggle.wait(for: \.label, toEqual: "Pause on Studio", timeout: 5))
    let mini = app.otherElements["mini-player"]
    let center = mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.press(
      forDuration: 0.08, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 62)),
      withVelocity: .fast, thenHoldForDuration: 0)
    let cover = app.buttons["Open now playing"]
    XCTAssertTrue(cover.waitForExistence(timeout: 4))
    XCTAssertTrue(try XCTUnwrap(cover.value as? String).contains("Studio"))
    for button in [cover, miniToggle] {
      XCTAssertTrue(button.isHittable)
      XCTAssertGreaterThanOrEqual(button.frame.width, 44)
      XCTAssertGreaterThanOrEqual(button.frame.height, 44)
    }
    XCTAssertTrue(cover.frame.intersection(miniToggle.frame).isEmpty)
    XCTAssertEqual(miniToggle.label, "Pause on Studio")
    capture("Compact player — controlling Studio", app: app)
    miniToggle.tap()
    XCTAssertTrue(miniToggle.wait(for: \.label, toEqual: "Play on Studio", timeout: 5))
    let start = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -78)),
      withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(title.waitForExistence(timeout: 4))
    XCTAssertEqual(title.label, "First light")
  }

  @MainActor private func pairDesktop(in app: XCUIApplication, history: Bool = true) {
    openSettings(in: app)
    openMusicSettings(in: app)
    app.buttons["Playback devices"].tap()
    let scan = app.buttons["desktop-scan"].firstMatch
    let connect = app.buttons["desktop-pair"].firstMatch
    XCTAssertTrue(scan.waitForExistence(timeout: 6))
    XCTAssertFalse(connect.exists)
    XCTAssertFalse(app.secureTextFields["desktop-invitation"].exists)
    XCTAssertGreaterThanOrEqual(scan.frame.height, 44)
    capture("Pair a Mac — scan or paste", app: app)
    scan.tap()
    let host = app.staticTexts["desktop-host"].firstMatch
    XCTAssertTrue(host.waitForExistence(timeout: 6))
    XCTAssertEqual(host.label, "example.test:8443")
    XCTAssertFalse(app.keyboards.firstMatch.exists)
    XCTAssertFalse(scan.exists)
    XCTAssertFalse(app.buttons["output-desktop"].exists)
    let choice = app.switches["listening-share"].firstMatch
    XCTAssertTrue(choice.waitForExistence(timeout: 4))
    XCTAssertTrue(hasValue("1", in: choice))
    if !history {
      choice.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
      XCTAssertTrue(hasValue("0", in: choice))
    }
    XCTAssertGreaterThanOrEqual(connect.frame.height, 44)
    capture("Pair a Mac — confirm address", app: app)
    if !connect.isHittable { app.swipeUp() }
    XCTAssertTrue(connect.isHittable)
    connect.tap()
  }

  @MainActor func testOfflineMacReconnectsWithoutPrompting() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--desktop-fixture", "--desktop-offline-once")
    pairDesktop(in: app)
    let mac = app.buttons["output-desktop"]
    XCTAssertTrue(hasValue("Offline", in: mac))
    XCTAssertFalse(mac.isEnabled)
    XCTAssertFalse(app.buttons["Try again"].exists)
    XCTAssertFalse(app.descendants(matching: .any)["desktop-notice"].exists)
    let frame = mac.frame
    capture("devices-automatic-retry", app: app)
    XCTAssertTrue(mac.wait(for: \.isSelected, toEqual: true, timeout: 20))
    XCTAssertTrue(mac.isEnabled)
    XCTAssertEqual(mac.frame, frame)
    capture("devices-automatic-return", app: app)
  }

  @MainActor func testPairMacRecoversFromRevocationAtLargeType() throws {
    continueAfterFailure = false
    let app = launchFixture(
      transportArgument, "--desktop-fixture", "--desktop-revoked", "--large-text", "--appearance-dark")
    pairDesktop(in: app)
    let notice = app.descendants(matching: .any)["desktop-notice"].firstMatch
    XCTAssertTrue(notice.waitForExistence(timeout: 8))
    XCTAssertGreaterThan(app.staticTexts["Pair a Mac"].frame.height, 32)
    let scan = app.buttons["desktop-scan"]
    XCTAssertTrue(scan.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(app.frame.contains(scan.frame))
    capture("Pair a Mac — disconnected", app: app)
    scan.tap()
    let restart = app.buttons["Start over"]
    XCTAssertTrue(restart.waitForExistence(timeout: 5))
    XCTAssertFalse(notice.exists)
    if !restart.isHittable { app.swipeUp() }
    restart.tap()
    XCTAssertTrue(scan.waitForExistence(timeout: 5))
    let pair = app.buttons["desktop-pair"]
    XCTAssertFalse(pair.exists)
    if !scan.isHittable { app.swipeUp() }
    scan.tap()
    XCTAssertTrue(pair.waitForExistence(timeout: 5))
    if !pair.isHittable { app.swipeUp() }
    pair.tap()
    let mac = app.buttons["output-desktop"]
    XCTAssertTrue(mac.wait(for: \.isSelected, toEqual: true, timeout: 8))
    XCTAssertTrue(mac.isHittable)
    XCTAssertTrue(app.buttons["output-phone"].isHittable)
    XCTAssertFalse(notice.exists)
    capture("Playback devices — large text", app: app)
  }

  @MainActor func testDesktopInvitationRequiresConfirmationAndKeepsQueueSeparate() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--desktop-fixture")
    pairDesktop(in: app)
    let phone = app.buttons["output-phone"]
    XCTAssertTrue(phone.waitForExistence(timeout: 6))
    XCTAssertTrue(app.buttons["output-desktop"].wait(for: \.isSelected, toEqual: true, timeout: 6))
    XCTAssertFalse(app.staticTexts["Up next"].exists)
    XCTAssertFalse(app.buttons["desktop-next-0"].exists)
    XCTAssertTrue(hasValue("1", in: app.switches["listening-share"].firstMatch))
    returnToMusicSettings(in: app)
    returnToSettings(in: app)
    closeSettings(in: app)
    let title = app.staticTexts["mini-title"]
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(title.label, "First light")
    XCTAssertFalse(app.buttons["home-desktop"].exists)
    title.tap()
    let toggle = app.buttons["player-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 4))
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(queue.isHittable)
    XCTAssertLessThanOrEqual(queue.frame.maxY, app.frame.maxY)
    queue.tap()
    let list = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    let repeated = list.buttons["desktop-next-1"]
    XCTAssertTrue(repeated.waitForExistence(timeout: 5))
    XCTAssertTrue(repeated.label.contains("First light"))
    XCTAssertEqual(list.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First light")).count, 1)
    let link = app.buttons["player-open-album"]
    let current = link.exists ? link : app.staticTexts["player-title"]
    XCTAssertTrue(current.label.contains("First light"))
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertTrue(queue.isSelected)
    XCTAssertFalse(app.buttons["queue-history"].exists)
    XCTAssertFalse(app.buttons["queue-search"].exists)
    XCTAssertTrue(app.buttons["player-cover"].isHittable)
    let next = list.buttons["desktop-next-0"]
    XCTAssertTrue(next.label.contains("A place to return"))
    XCTAssertTrue(next.label.contains("Duration: 0:18"))
    XCTAssertEqual(repeated.value as? String, "Queued")
    XCTAssertGreaterThanOrEqual(repeated.frame.height, 44)
    XCTAssertEqual(next.frame.minX, repeated.frame.minX, accuracy: 1)
    XCTAssertEqual(next.frame.height, repeated.frame.height, accuracy: 1)
    XCTAssertFalse(app.buttons["Save to playlist"].exists)
    let after = XCTAttachment(screenshot: app.screenshot())
    after.name = "Mac queue with repeated song"
    after.lifetime = .keepAlways
    add(after)
    repeated.tap()
    XCTAssertTrue(repeated.waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.buttons["desktop-next-0"].exists)
    app.buttons["player-cover"].tap()
    XCTAssertTrue(toggle.waitForExistence(timeout: 6))
    XCTAssertEqual(toggle.label, "Pause")
    app.buttons["player-devices"].tap()
    let menu = app.buttons["Device options"]
    XCTAssertTrue(menu.waitForExistence(timeout: 5))
    menu.tap()
    app.buttons["Unpair Mac"].tap()
    app.alerts.buttons["Unpair"].tap()
    XCTAssertTrue(app.buttons["desktop-scan"].waitForExistence(timeout: 6))
    app.buttons["Done"].tap()
    XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
  }

  @MainActor func testTotalsOnlyPairingAndListeningUseOneSetting() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--desktop-fixture")
    func drawerTop(_ title: String) throws -> CGFloat {
      try visibleFrame(app.navigationBars[title], timeout: 5).minY
    }
    pairDesktop(in: app, history: false)
    let view = app.buttons["view-listening"]
    let sharing = app.switches["listening-share"].firstMatch
    XCTAssertTrue(view.waitForExistence(timeout: 8))
    XCTAssertTrue(hasValue("0", in: sharing))
    let explanation = app.staticTexts["listening-sharing-detail"]
    XCTAssertTrue(explanation.appears(within: 4))
    XCTAssertTrue(explanation.label.contains("daily totals"))
    capture("devices-totals-only", app: app)
    view.tap()
    let sources = app.buttons["listening-sources"]
    XCTAssertTrue(sources.waitForExistence(timeout: 8))
    sources.tap()
    let status = app.buttons["listening-sync"]
    XCTAssertTrue(waitForButton(status, in: app, timeout: 8))
    let sourcesTop = try drawerTop("Listening sources")
    status.tap()
    XCTAssertTrue(sharing.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue("0", in: sharing))
    XCTAssertFalse(view.exists)
    XCTAssertEqual(try drawerTop("Playback devices"), sourcesTop, accuracy: 2)
    if UIDevice.current.userInterfaceIdiom == .phone {
      XCTAssertTrue(explanation.appears(within: 4))
      capture("devices-listening-fitted", app: app)
      if !sharing.isHittable || !app.frame.contains(explanation.frame) {
        app.buttons["output-desktop"].swipeUp()
      }
      XCTAssertTrue(app.frame.contains(explanation.frame))
    }
    XCTAssertTrue(sharing.wait(for: \.isHittable, toEqual: true, timeout: 5))
    sharing.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    XCTAssertTrue(hasValue("1", in: sharing))
    let devicesTop = try drawerTop("Playback devices")
    backToDrawerRow("listening-sync", in: app)
    XCTAssertEqual(try drawerTop("Listening sources"), devicesTop, accuracy: 2)
    tapControl(app.buttons["listening-sources-close"])
    app.navigationBars.buttons["Back"].firstMatch.tap()
    openSettings(in: app)
    let settingsTop = try drawerTop("Settings")
    if UIDevice.current.userInterfaceIdiom == .phone {
      XCTAssertLessThan(settingsTop, app.frame.minY + app.frame.height * 0.2)
    }
    capture("settings-paired", app: app)
    openMusicSettings(in: app)
    let devices = app.buttons["Playback devices"]
    XCTAssertTrue(waitForButton(devices, in: app, timeout: 5))
    let musicRow = devices.frame
    XCTAssertEqual(try drawerTop("Music"), settingsTop, accuracy: 2)
    capture("settings-music-full", app: app)
    devices.tap()
    XCTAssertTrue(sharing.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue("1", in: sharing))
    XCTAssertTrue(explanation.appears(within: 4))
    XCTAssertTrue(explanation.label.contains("combined rankings"))
    XCTAssertTrue(waitForButton(view, in: app, timeout: 5))
    XCTAssertEqual(try drawerTop("Playback devices"), settingsTop, accuracy: 2)
    XCTAssertTrue(app.frame.contains(app.buttons["output-phone"].frame))
    capture("devices-history-on", app: app)
    XCTAssertFalse(app.buttons["close-devices"].exists)
    returnToMusicSettings(in: app)
    XCTAssertTrue(waitForButton(devices, in: app, timeout: 5))
    XCTAssertEqual(try drawerTop("Music"), settingsTop, accuracy: 2)
    XCTAssertEqual(devices.frame.midY, musicRow.midY, accuracy: 2)
    returnToSettings(in: app)
    XCTAssertEqual(try drawerTop("Settings"), settingsTop, accuracy: 2)
  }

  @MainActor func testAccountHapticsDefaultOnAndPersistAcrossTabs() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--single-library", "--appearance-dark")
    let setting = app.switches["account-haptics"].firstMatch
    openSettings(in: app)
    XCTAssertTrue(setting.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue("1", in: setting))
    let done = app.buttons["account-settings-done"]
    XCTAssertEqual(done.label, "Close settings")
    XCTAssertGreaterThanOrEqual(done.frame.height, 44)
    capture("account-haptics", app: app)
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let bounds = setting.frame
    let screen = app.frame
    let rowEdge = bounds.maxX - screen.minX
    func brightness(_ inset: Int) throws -> Int {
      try screenColor(image, screen: screen, xOffset: rowEdge - CGFloat(inset), y: bounds.midY)[1]
    }
    let thumbEdge = try XCTUnwrap(
      (1...32).first { try brightness($0) > 230 }, "Missing white switch thumb at the end of \(bounds)")
    func median(_ offsets: ClosedRange<Int>) throws -> Int {
      let values = try offsets.map { try brightness(thumbEdge + $0) }
      return values.sorted()[values.count / 2]
    }
    let thumb = try median(15...25)
    let track = try median(44...56)
    XCTAssertGreaterThan(thumb - track, 65, "Switch thumb \(thumb) must stand out against track \(track)")
    setting.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
    XCTAssertTrue(hasValue("0", in: setting))
    done.tap()
    XCTAssertTrue(setting.waitForNonExistence(timeout: 4))
    app.browseTabButtons["Library"].tap()
    openSettings(in: app)
    XCTAssertTrue(setting.waitForExistence(timeout: 5))
    XCTAssertTrue(hasValue("0", in: setting))
    let music = app.buttons["settings-music"]
    let books = app.buttons["settings-books"]
    XCTAssertTrue(music.isHittable && books.isHittable)
    XCTAssertEqual(books.frame.minX, music.frame.minX, accuracy: 1)
    XCTAssertEqual(books.frame.height, music.frame.height, accuracy: 1)
    XCTAssertTrue((0...10).contains(books.frame.minY - music.frame.maxY))
    XCTAssertFalse(app.buttons["settings-player-appearance"].exists)
    books.tap()
    XCTAssertTrue(app.buttons["reader-theme-Paper"].waitForExistence(timeout: 6))
    returnToSettings(in: app)
    openMusicSettings(in: app)
    capture("settings-music", app: app)
    let refresh = app.buttons["settings-refresh-covers"]
    XCTAssertTrue(waitForButton(refresh, in: app, timeout: 5))
    XCTAssertEqual(refresh.label, "Refresh album covers")
    XCTAssertGreaterThanOrEqual(refresh.frame.height, 44)
    refresh.tap()
    XCTAssertTrue(hasValue("Up to date", in: refresh))
    XCTAssertTrue(refresh.isEnabled)
    capture("settings-music-covers-checked", app: app)
    app.buttons["settings-customize-home"].tap()
    let gems = app.buttons["Hide Hidden gems"]
    XCTAssertTrue(gems.waitForExistence(timeout: 5))
    gems.tap()
    XCTAssertTrue(app.buttons["Show Hidden gems"].waitForExistence(timeout: 3))
    XCTAssertTrue(app.buttons["Hide For You"].exists)
    capture("home-editor-via-settings", app: app)
    returnToMusicSettings(in: app)
    returnToSettings(in: app)
    XCTAssertTrue(hasValue("0", in: setting))
  }

  @MainActor func testAccountMenuReopensConnectionDetailsAcrossTabs() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument)
    let tabs = app.browseTabButtons
    for title in ["Home", "Library", "Search"] {
      let tab = tabs[title]
      XCTAssertTrue(tab.waitForExistence(timeout: 8))
      tab.tap()
      let settings = app.buttons["Accounts"]
      XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTAssertLessThan(settings.frame.midX, app.frame.midX)
      openAccountAction("Connection details", in: app)
      let address = app.staticTexts["connection-server-address"]
      XCTAssertTrue(address.waitForExistence(timeout: 4))
      XCTAssertEqual(address.label, "https://fixture.invalid")
      XCTAssertEqual(app.staticTexts["connection-username"].label, "Demo listener")
      returnToSettings(in: app)
      XCTAssertTrue(address.waitForNonExistence(timeout: 4))
      closeSettings(in: app)
      XCTAssertTrue(tab.isSelected)
    }
  }
  @MainActor private func openSettings(in app: XCUIApplication, timeout: TimeInterval = 8) {
    let profile = app.buttons["Accounts"]
    XCTAssertTrue(waitForButton(profile, in: app, timeout: timeout))
    profile.tap()
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
  }

  @MainActor func closeSettings(in app: XCUIApplication) {
    let close = app.buttons["account-settings-done"]
    XCTAssertTrue(close.appears(within: 5))
    close.tap()
    XCTAssertTrue(!close.exists || close.waitForNonExistence(timeout: 5))
  }

  @MainActor func openMusicSettings(in app: XCUIApplication) {
    let music = app.buttons["settings-music"]
    XCTAssertTrue(music.waitForExistence(timeout: 5))
    if !music.isHittable { app.swipeUp() }
    music.tap()
    XCTAssertTrue(app.buttons["settings-player-appearance"].waitForExistence(timeout: 5))
  }

  @MainActor func returnToMusicSettings(in app: XCUIApplication) {
    backToDrawerRow("settings-player-appearance", in: app)
  }

  @MainActor func returnToSettings(in app: XCUIApplication) {
    backToDrawerRow("account-settings-done", in: app)
  }

  @MainActor func backToDrawerRow(_ id: String, in app: XCUIApplication) {
    let bar = app.navigationBars.containing(.button, identifier: "BackButton").firstMatch
    let back = bar.buttons["BackButton"].firstMatch
    XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let frame = back.frame
    XCTAssertTrue(app.frame.contains(frame))
    let barScale = UIDevice.current.userInterfaceIdiom == .phone ? bar.frame.width / app.frame.width : 1
    XCTAssertGreaterThan(barScale, 0)
    XCTAssertGreaterThanOrEqual((min(frame.width, frame.height) / barScale).rounded(), 44)
    back.tap()
    let row = app.buttons[id]
    XCTAssertTrue((row.exists && row.isHittable) || row.wait(for: \.isHittable, toEqual: true, timeout: 5))
  }

  @MainActor func openAccountAction(
    _ title: String, in app: XCUIApplication, timeout: TimeInterval = 8
  ) {
    openSettings(in: app, timeout: timeout)
    let action = app.buttons[title]
    XCTAssertTrue(action.waitForExistence(timeout: 5), "Settings did not present \(title)")
    if !action.isHittable { app.swipeUp() }
    action.tap()
  }
  @MainActor private func checkForwardField(
    _ field: XCUIElement, arrow: XCUIElement, in app: XCUIApplication
  ) throws {
    let input = field.frame
    let button = arrow.frame
    XCTContext.runActivity(named: "Input and forward arrow \(input) \(button)") { _ in
      XCTAssertGreaterThanOrEqual(button.width, 44)
      XCTAssertLessThanOrEqual(button.width, 64)
      XCTAssertGreaterThanOrEqual(button.height, 48)
      XCTAssertEqual(button.midY, input.midY, accuracy: 2)
      XCTAssertGreaterThanOrEqual(button.minX, input.maxX - 1)
      XCTAssertGreaterThan(input.width, button.width * 2)
    }
    let screen = app.frame
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    for y in [button.minY + 2, button.maxY - 2] {
      let fill = try screenColor(image, screen: screen, xOffset: button.midX - screen.minX, y: y)
      let corner = try screenColor(image, screen: screen, xOffset: button.minX + 2 - screen.minX, y: y)
      XCTAssertLessThanOrEqual(fill.max()! - fill.min()!, 6, "The arrow background should be neutral")
      XCTAssertGreaterThan(abs(fill[1] - corner[1]), 48, "The circle must reach both field edges")
    }
  }

  @MainActor func testSampleLibraryIsSeparateFromSignIn() {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--quick-connect-fixture")
    let explore = app.buttons["sign-in-sample"]
    XCTAssertTrue(explore.waitForExistence(timeout: 10))
    if !explore.isHittable { app.swipeUp() }
    tapControl(explore)
    let exit = app.buttons["sample-exit"]
    XCTAssertTrue(exit.appears(within: 10))
    XCTAssertFalse(app.buttons["music-downloads"].exists)
    openCollection("Photos", app: app)
    XCTAssertTrue(app.buttons["photo-show-folders"].appears(within: 8))
    XCTAssertFalse(app.buttons["photo-add"].exists)
    capture("sample-photos", app: app)
    tapControl(exit)
    XCTAssertTrue(app.textFields["sign-in-server"].waitForExistence(timeout: 8))
    XCTAssertFalse(app.staticTexts["Saved accounts"].exists)
    XCTAssertFalse(app.buttons["Accounts"].exists)
  }

  @MainActor private func assertSignInWordmark(
    in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let bar = app.navigationBars.firstMatch
    let titles = bar.staticTexts.matching(NSPredicate(format: "label == 'Jukebox'"))
    XCTAssertEqual(titles.count, 1, bar.debugDescription, file: file, line: line)
    XCTAssertFalse(app.navigationBars["Jukebox"].exists, "Duplicate navigation title", file: file, line: line)
  }

  @MainActor func testQuickConnectSignInCancellationAndDeviceApproval() async throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--quick-connect-fixture")
    let address = app.textFields["sign-in-server"]
    let next = app.buttons["sign-in-continue"]
    let start = app.buttons["sign-in-show-code"]
    XCTAssertTrue(address.waitForExistence(timeout: 8))
    XCTAssertTrue(app.staticTexts["One place for your music, movies, photos and books."].exists)
    capture("sign-in-libraries", app: app)
    XCTAssertFalse(next.isEnabled)
    XCTAssertFalse(start.exists)
    XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    try checkForwardField(address, arrow: next, in: app)
    let url = "https://music.invalid/jellyfin"
    try await enterText(url, into: address, in: app, expecting: url, verticalOffset: -22, requiredKey: "/")
    next.tap()
    XCTAssertTrue(start.waitForExistence(timeout: 8))
    XCTAssertEqual(start.label, "Quick Connect")
    capture("sign-in-methods", app: app)
    assertSignInWordmark(in: app)
    XCTAssertGreaterThanOrEqual(start.frame.height, 44)
    XCTAssertTrue(app.buttons["sign-in-password-method"].exists)
    start.tap()
    let code = app.staticTexts["quick-connect-code"]
    XCTAssertTrue(code.waitForExistence(timeout: 5))
    XCTAssertEqual(code.value as? String, "1 2 0 0 0 1")
    capture("sign-in-code", app: app)
    assertSignInWordmark(in: app)
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(start.waitForExistence(timeout: 5))
    XCTAssertTrue(start.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    XCTAssertEqual(
      app.descendants(matching: .any).matching(identifier: "sign-in-method-server").firstMatch
        .label, url)
    start.tap()
    XCTAssertTrue(code.waitForExistence(timeout: 5))
    XCTAssertEqual(code.value as? String, "1 2 0 0 0 2")
    openAccountAction("Quick Connect", in: app, timeout: 22)
    let field = app.textFields["quick-connect-input"]
    let approve = app.buttons["quick-connect-submit"]
    XCTAssertTrue(field.waitForExistence(timeout: 5))
    XCTAssertEqual(approve.label, "Approve")
    XCTAssertGreaterThanOrEqual(approve.frame.height, 44)
    XCTAssertTrue(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "label CONTAINS %@ OR value == %@", "Demo listener", "Demo listener")
      ).firstMatch.exists)
    XCTAssertFalse(approve.isEnabled)
    try await enterText("999999", into: field, in: app, expecting: "999999")
    XCTAssertTrue(approve.isEnabled)
    approve.tap()
    let error = app.staticTexts["quick-connect-approval-error"].firstMatch
    XCTAssertTrue(error.waitForExistence(timeout: 5))
    XCTAssertTrue(error.label.contains("invalid or has expired"))
    let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6)
    try await enterText(clear + "246810", into: field, in: app, expecting: "246810")
    XCTAssertTrue(approve.isEnabled)
    let success = app.staticTexts["quick-connect-approved"].firstMatch
    XCTAssertFalse(success.exists)
    approve.tap()
    XCTAssertTrue(success.waitForExistence(timeout: 5))
    returnToSettings(in: app)
    closeSettings(in: app)
    XCTAssertTrue(waitForButton(app.buttons["Accounts"], in: app, timeout: 5))
  }
  @MainActor private func openPasswordFixture(
    url: String = "https://music.invalid/jellyfin"
  ) async throws -> (XCUIApplication, String) {
    continueAfterFailure = false
    let app = makeApp()
    addTeardownBlock { MainActor.assumeIsolated { app.terminate() } }
    app.launchArguments = [
      "--fixture", "--muted", transportArgument,
      "--quick-connect-fixture", "--codes-disabled",
    ]
    app.launch()
    let address = app.textFields["sign-in-server"]
    XCTAssertTrue(address.waitForExistence(timeout: 8))
    XCTAssertFalse(app.textFields["Username"].exists)
    XCTAssertTrue(app.staticTexts["One place for your music, movies, photos and books."].exists)
    try await enterText(url, into: address, in: app, expecting: url, verticalOffset: 22, requiredKey: "/")
    app.buttons["sign-in-continue"].tap()
    XCTAssertTrue(app.staticTexts["sign-in-codes-disabled"].waitForExistence(timeout: 6))
    XCTAssertFalse(app.buttons["sign-in-show-code"].exists)
    return (app, url)
  }

  @MainActor func testFirstDeviceSignsInWithPasswordWhenCodesAreDisabled() async throws {
    let (app, url) = try await openPasswordFixture()
    let username = app.textFields["sign-in-username"]
    let password = app.secureTextFields["sign-in-password"]
    let submit = app.buttons["sign-in-password-submit"]
    try checkForwardField(password, arrow: submit, in: app)
    XCTAssertEqual(password.frame.height, submit.frame.height, accuracy: 1)
    try await enterText(
      "Listener", into: username, in: app, expecting: "Listener", verticalOffset: 22)
    dismissCredentialSuggestions(in: app)
    password.tap()
    try recordPasswordFocus(password, in: app)
    password.typeText("fixture")
    XCTAssertTrue((username.value as? String) == "Listener", "Password input changed Username")
    submit.tap()
    assertPasswordFixtureAccount(in: app, server: url)
  }

  @MainActor private func recordPasswordFocus(
    _ password: XCUIElement, in app: XCUIApplication
  ) throws {
    let screen = app.frame
    let frame = password.frame
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let border = try screenColor(
      image, screen: screen, xOffset: frame.midX - screen.minX, y: frame.minY + 1)
    XCTContext.runActivity(named: "Password focus border \(border)") { _ in }
  }

  @MainActor private func dismissCredentialSuggestions(in app: XCUIApplication) {
    let bar = app.navigationBars.firstMatch
    XCTAssertTrue(bar.waitForExistence(timeout: 5))
    bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
  }

  @MainActor private func passwordEdgeColors(
    _ password: XCUIElement, in app: XCUIApplication
  ) throws -> [Int] {
    let screen = app.frame
    let frame = password.frame
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let fractions: [CGFloat] = [0.25, 0.5, 0.75]
    return try fractions.flatMap { fraction in
      try screenColor(
        image, screen: screen, xOffset: frame.minX - screen.minX + frame.width * fraction,
        y: frame.minY + 4)
    }
  }

  @MainActor func testPasswordCenterEdgeWithKeyboardAlreadyOpen() async throws {
    let (app, url) = try await openPasswordFixture()
    let username = app.textFields["sign-in-username"]
    let password = app.secureTextFields["sign-in-password"]
    try await tapSettledField(username, in: app, verticalOffset: 0)
    XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    let baseline = try passwordEdgeColors(password, in: app)
    username.typeText("Listener")
    XCTAssertEqual(username.value as? String, "Listener")
    dismissCredentialSuggestions(in: app)
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(4))
    var clearSamples = 0
    while clearSamples < 2, clock.now < deadline {
      let current = try passwordEdgeColors(password, in: app)
      clearSamples =
        zip(baseline, current).allSatisfy { abs($0.0 - $0.1) <= 3 } ? clearSamples + 1 : 0
      if clearSamples < 2 { try await Task.sleep(for: .milliseconds(150)) }
    }
    XCTAssertEqual(
      clearSamples, 2, "The upper edge stayed covered after dismissing the username suggestion")
    XCTAssertTrue(app.keyboards.firstMatch.exists)
    try await tapSettledField(password, in: app, verticalOffset: 4 - password.frame.height / 2)
    try recordPasswordFocus(password, in: app)
    password.typeText("fixture")
    dismissCredentialSuggestions(in: app)
    app.buttons["sign-in-password-submit"].tap()
    assertPasswordFixtureAccount(in: app, server: url)
  }

  @MainActor func testPasswordArrowSubmitsAfterDismissingSuggestions() async throws {
    let (app, url) = try await openPasswordFixture()
    let username = app.textFields["sign-in-username"]
    try await enterText("Listener", into: username, in: app, expecting: "Listener")
    username.typeText("\n")
    app.secureTextFields["sign-in-password"].typeText("fixture")
    dismissCredentialSuggestions(in: app)
    app.buttons["sign-in-password-submit"].tap()
    assertPasswordFixtureAccount(in: app, server: url)
  }

  @MainActor private func assertPasswordFixtureAccount(
    in app: XCUIApplication, server: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    openAccountAction("Connection details", in: app, timeout: 10)
    XCTAssertEqual(
      app.staticTexts["connection-username"].label, "Demo listener", file: file, line: line)
    XCTAssertEqual(
      app.staticTexts["connection-server-address"].label, server, file: file, line: line)
  }

  @MainActor private func submitFixturePassword(in app: XCUIApplication) async throws {
    let username = app.textFields["sign-in-username"]
    try await enterText("Listener", into: username, in: app, expecting: "Listener")
    username.typeText("\n")
    app.secureTextFields["sign-in-password"].typeText("fixture\n")
  }

  @MainActor func testPasswordSignInWithKeyboardNextAndGo() async throws {
    let (app, url) = try await openPasswordFixture()
    try await submitFixturePassword(in: app)
    assertPasswordFixtureAccount(in: app, server: url)
  }

  @MainActor func testBooksOnlyPasswordSignInOpensBooksLibrary() async throws {
    let (app, _) = try await openPasswordFixture(url: "https://books.invalid/jellyfin")
    try await submitFixturePassword(in: app)
    openCollection("Books", app: app)
    tapControl(app.browseTabButtons["Library"])
    XCTAssertTrue(app.buttons["book-tab-All"].appears(within: 8))
  }

  @MainActor func testQuickConnectSignsInAndOutOfAnIsolatedLiveAccount() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let input = environment["JUKEBOX_ACCOUNT_TEST_SERVER"] else {
      throw XCTSkip("Requires a designated HTTPS test server and disposable account")
    }
    continueAfterFailure = false
    let server = try XCTUnwrap(URLComponents(string: input))
    XCTAssertEqual(server.scheme, "https")
    XCTAssertNotNil(server.host)
    XCTAssertNil(server.user)
    XCTAssertNil(server.password)
    XCTAssertNil(server.query)
    XCTAssertNil(server.fragment)
    let expected = try XCTUnwrap(environment["JUKEBOX_ACCOUNT_TEST_USER"])
    let run = try XCTUnwrap(environment["JUKEBOX_ACCOUNT_TEST_RUN"].flatMap(UUID.init(uuidString:)))
    let app = makeApp()
    app.launchArguments = ["--transport-account-sign-in=" + run.uuidString, "--muted"]
    app.launch()
    defer { app.terminate() }
    let address = app.textFields["sign-in-server"]
    XCTAssertTrue(address.waitForExistence(timeout: 8))
    try await enterText(input, into: address, in: app, expecting: input)
    app.buttons["sign-in-continue"].tap()
    let show = app.buttons["sign-in-show-code"]
    XCTAssertTrue(show.waitForExistence(timeout: 15))
    show.tap()
    let display = app.staticTexts["quick-connect-code"]
    XCTAssertTrue(display.waitForExistence(timeout: 15))
    let digits = try XCTUnwrap(display.value as? String).filter { !$0.isWhitespace }
    XCTAssertEqual(digits.count, 6)
    XCTAssertTrue(digits.utf8.allSatisfy { (48...57).contains($0) })
    XCTContext.runActivity(named: "Approve Jukebox account check \(run.uuidString) \(digits)") {
      _ in
    }
    let accounts = app.descendants(matching: .any).matching(identifier: "Accounts").firstMatch
    XCTAssertTrue(accounts.waitForExistence(timeout: 70))
    openAccountAction("Connection details", in: app)
    let name = app.staticTexts["connection-username"]
    XCTAssertTrue(name.waitForExistence(timeout: 6))
    XCTAssertEqual(name.label, expected)
    XCTAssertEqual(app.staticTexts["connection-server-address"].label, input)
    returnToSettings(in: app)
    app.buttons["Sign out"].tap()
    let confirm = app.alerts["Sign out of Jukebox?"].buttons["Sign out"]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.tap()
    XCTAssertTrue(address.waitForExistence(timeout: 15))
    XCTAssertFalse(accounts.exists)
    XCTAssertFalse(app.buttons[expected].exists)
  }

  @MainActor func testSavedAccountLaunchToResponsive() throws {
    continueAfterFailure = false
    let options = XCTMeasureOptions()
    options.iterationCount = 8
    let app = savedConnectionsApp()
    let accounts = app.descendants(matching: .any).matching(identifier: "Accounts").firstMatch
    var homeMilliseconds: [Int] = []
    defer { app.terminate() }
    measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: options) {
      if app.state != .notRunning { app.terminate() }
      let start = ProcessInfo.processInfo.systemUptime
      app.launch()
      XCTAssertTrue(accounts.exists || accounts.waitForExistence(timeout: 10))
      homeMilliseconds.append(
        Int(((ProcessInfo.processInfo.systemUptime - start) * 1_000).rounded()))
      XCTAssertFalse(app.textFields["sign-in-server"].exists)
    }
    let measured = homeMilliseconds.suffix(options.iterationCount)
    XCTAssertEqual(measured.count, options.iterationCount)
    let values = measured.map(String.init).joined(separator: ",")
    XCTContext.runActivity(named: "Saved account Home milliseconds " + values) { _ in }
  }

  @MainActor func testReturningAccountShowsOpeningThenRetriesOfflineWithoutSignIn() throws {
    continueAfterFailure = false
    let app = savedConnectionsApp(extraArguments: ["--offline-first-reconnect"])
    app.launch()
    defer { app.terminate() }
    let opening = app.descendants(matching: .any).matching(identifier: "account-opening").firstMatch
    let reserved = try visibleFrame(opening, timeout: 4)
    XCTAssertGreaterThan(reserved.height, app.frame.height * 0.70)
    capture("account-opening", app: app)
    XCTAssertFalse(app.textFields["sign-in-server"].exists)
    opening.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    let reconnect = app.buttons["Reconnect"]
    XCTAssertTrue(reconnect.appears(within: 12))
    XCTAssertTrue(app.staticTexts["You’re still signed in"].appears(within: 5))
    XCTAssertFalse(app.textFields["sign-in-server"].exists)
    XCTAssertFalse(app.searchFields["Search downloads"].exists)
    XCTAssertEqual(app.buttons.matching(identifier: "Reconnect").count, 1)
    XCTAssertGreaterThanOrEqual(reconnect.frame.height, 44)
    XCTAssertLessThan(reconnect.frame.maxY, app.staticTexts["You’re still signed in"].frame.minY)
    capture("account-offline-without-downloads", app: app)
    openSettings(in: app)
    XCTAssertTrue(app.buttons["switch-account"].appears(within: 5))
    XCTAssertFalse(app.buttons["settings-downloads"].exists)
    closeSettings(in: app)
    tapControl(reconnect)
    XCTAssertTrue(app.browseTabButtons["Library"].appears(within: 10))
    XCTAssertFalse(reconnect.exists)
    XCTAssertFalse(app.textFields["sign-in-server"].exists)
    openAccountAction("settings-downloads", in: app)
    XCTAssertTrue(app.staticTexts["No downloads yet"].appears(within: 5))
    XCTAssertFalse(reconnect.exists)
  }

  @MainActor private func savedConnectionsApp(extraArguments: [String] = []) -> XCUIApplication {
    let app = makeApp()
    app.launchArguments =
      [
        "--fixture", "--muted", transportArgument,
        "--quick-connect-fixture", "--example-saved-connections",
      ] + extraArguments
    return app
  }

  @MainActor func testInspectCancelAndRemoveOneOfThreeSameNameConnections() throws {
    continueAfterFailure = false
    let app = savedConnectionsApp()
    app.launch()
    defer { app.terminate() }
    openSettings(in: app, timeout: 12)
    let menu = app.buttons["switch-account"]
    let rows = app.buttons.matching(
      NSPredicate(
        format: "identifier BEGINSWITH %@", "saved-connection-"))
    XCTAssertTrue(menu.waitForExistence(timeout: 12))
    menu.tap()
    XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 5))
    for (index, origin) in [
      "music.invalid · HTTPS", "music.invalid · HTTP", "offline.invalid",
    ].enumerated() {
      try assertMenuAddress(origin, on: rows.element(boundBy: index))
    }
    rows.element(boundBy: 1).tap()
    let address = app.staticTexts["connection-server-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 5))
    XCTAssertEqual(address.label, "http://music.invalid/jellyfin")
    XCTAssertFalse(app.buttons["Switch to this account"].exists)
    let remove = app.buttons["remove-saved-connection"]
    remove.tap()
    let confirmation = app.alerts["Remove this saved connection?"]
    XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
    capture("account-remove-confirmation", app: app)
    assertRemovalWarning(confirmation, server: "http://music.invalid/jellyfin")
    confirmation.buttons["Cancel"].tap()
    XCTAssertTrue(remove.waitForExistence(timeout: 4))
    remove.tap()
    confirmation.buttons["Remove"].tap()
    XCTAssertTrue(address.waitForNonExistence(timeout: 5))
    menu.tap()
    XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 4))
    XCTAssertEqual(rows.count, 2)
    rows.element(boundBy: 1).tap()
    XCTAssertTrue(address.waitForExistence(timeout: 4))
    XCTAssertEqual(address.label, "https://offline.invalid/jellyfin")
    app.buttons["Switch to this account"].tap()
    XCTAssertTrue(app.staticTexts["connection-action-error"].waitForExistence(timeout: 5))
    returnToSettings(in: app)
    app.buttons["Connection details"].tap()
    XCTAssertTrue(address.waitForExistence(timeout: 4))
    XCTAssertEqual(address.label, "https://music.invalid/jellyfin")
    XCTAssertTrue(app.staticTexts["Current account"].exists)
    XCTAssertFalse(remove.exists)
    for fact in ["Sample music server", "12.1.0"] {
      XCTAssertTrue(
        app.descendants(matching: .any).matching(
          NSPredicate(format: "label CONTAINS %@ OR value == %@", fact, fact)
        ).firstMatch.waitForExistence(timeout: 4))
    }
  }

  @MainActor private func assertMenuAddress(_ address: String, on row: XCUIElement) throws {
    func matches(_ text: String) -> Bool {
      let target = address.filter { !$0.isWhitespace }
      let compact = text.filter { !$0.isWhitespace }
      guard let range = compact.range(of: target) else { return false }
      return !target.hasSuffix("HTTP") || !compact[range.upperBound...].hasPrefix("S")
    }
    func containsAddress(_ element: XCUIElement) -> Bool {
      matches(element.label + (element.value as? String ?? ""))
    }
    if containsAddress(row) || row.descendants(matching: .any).allElementsBoundByIndex.contains(
      where: { containsAddress($0) })
    { return }
    let screenshot = row.screenshot()
    let attachment = XCTAttachment(screenshot: screenshot)
    attachment.name = "Sample saved connection row"
    add(attachment)
    let recognition = VNRecognizeTextRequest()
    recognition.recognitionLevel = .accurate
    recognition.usesLanguageCorrection = false
    let image = try XCTUnwrap(screenshot.image.cgImage)
    try VNImageRequestHandler(cgImage: image).perform([recognition])
    let visible = recognition.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
    XCTAssertTrue(matches(visible.joined()), "Expected \(address) in \(visible)")
  }

  @MainActor private func assertRemovalWarning(_ alert: XCUIElement, server: String) {
    let message = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", server)).firstMatch
    XCTAssertTrue(message.exists)
    let label = message.label
    for phrase in ["bookmarks", "reading lists", "listening history"] {
      XCTAssertTrue(label.contains(phrase), "Missing local data warning for \(phrase)")
    }
  }

  @MainActor func testAccountMenuQuickConnectAndSignOutAppearance() throws {
    continueAfterFailure = false
    let app = savedConnectionsApp()
    app.launch()
    defer { app.terminate() }
    let account = app.descendants(matching: .any).matching(identifier: "Accounts").firstMatch
    XCTAssertTrue(account.waitForExistence(timeout: 12))
    account.tap()
    let approve = app.buttons["Quick Connect"]
    let signOut = app.buttons["Sign out"]
    XCTAssertTrue(approve.waitForExistence(timeout: 5))
    XCTAssertTrue(signOut.isHittable)
    let signOutInk = try menuIconPosition(in: signOut, destructive: true)
    let regularInk = try menuIconPosition(in: approve, destructive: false)
    XCTAssertEqual(signOutInk, regularInk, accuracy: 3, "Menu symbols should share a center column")
    approve.tap()
    XCTAssertTrue(app.textFields["quick-connect-input"].waitForExistence(timeout: 6))
    returnToSettings(in: app)
    XCTAssertTrue(signOut.waitForExistence(timeout: 4))
    capture("account-before-sign-out", app: app)
    signOut.tap()
    let warning = app.alerts["Sign out of Jukebox?"]
    let presented = warning.waitForExistence(timeout: 5)
    capture("account-sign-out-confirmation", app: app)
    XCTAssertTrue(presented)
    assertRemovalWarning(warning, server: "https://music.invalid/jellyfin")
    warning.buttons["Cancel"].tap()
    XCTAssertTrue(warning.waitForNonExistence(timeout: 4))
    XCTAssertTrue(approve.isHittable)
    XCTAssertFalse(app.textFields["sign-in-server"].exists)
    signOut.tap()
    XCTAssertTrue(warning.waitForExistence(timeout: 5))
    warning.buttons["Sign out"].tap()
    XCTAssertTrue(app.textFields["sign-in-server"].waitForExistence(timeout: 8))
    XCTAssertEqual(
      app.buttons.matching(NSPredicate(format: "label == %@", "Demo listener")).count, 2)
  }

  @MainActor private func menuIconPosition(in row: XCUIElement, destructive: Bool) throws -> CGFloat
  {
    let image = try XCTUnwrap(row.screenshot().image.cgImage)
    let width = Int(row.frame.width.rounded())
    let height = Int(row.frame.height.rounded())
    XCTAssertTrue((60...700).contains(width) && (20...200).contains(height))
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    try rgba.withUnsafeMutableBytes { bytes in
      let context = try XCTUnwrap(
        CGContext(
          data: bytes.baseAddress, width: width, height: height,
          bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var iconColumns = IndexSet()
    var titlePixels = 0
    for y in 2..<(height - 2) {
      let background = Int(rgba[(y * width + 5) * 4 + 1])
      for x in 2..<(width - 2) {
        let i = (y * width + x) * 4
        let red = Int(rgba[i])
        let green = Int(rgba[i + 1])
        let blue = Int(rgba[i + 2])
        let matches =
          destructive
          ? red > 145 && red - green > 55 && red - blue > 40
          : max(red, green, blue) - min(red, green, blue) <= 12 && abs(green - background) > 85
        guard matches else { continue }
        if x < 45 { iconColumns.insert(x) } else if x > 48 { titlePixels += 1 }
      }
    }
    if destructive { XCTAssertGreaterThan(titlePixels, 8, "The Sign out text should be red") }
    let first = try XCTUnwrap(iconColumns.first, "Missing contrasting menu symbol")
    let last = try XCTUnwrap(iconColumns.last)
    XCTAssertGreaterThan(last - first, 6)
    return row.frame.minX + CGFloat(first + last) / 2
  }

  @MainActor func testSavedAccountDetailsOpenOffline() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--saved-account-fixture")
    let details = app.buttons["Connection details for Offline listener"]
    XCTAssertTrue(details.waitForExistence(timeout: 8))
    details.tap()
    let address = app.staticTexts["connection-server-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 4))
    XCTAssertEqual(address.label, "http://offline.invalid/music")
    XCTAssertEqual(app.staticTexts["connection-username"].label, "Offline listener")
    XCTAssertTrue(
      app.staticTexts["This saved address uses HTTP. Use your server’s HTTPS address to sign in."]
        .exists)
    XCTAssertTrue(app.buttons["Copy server address"].isHittable)
    XCTAssertFalse(app.buttons["transport-start"].exists)
    app.buttons["Done"].tap()
    XCTAssertTrue(details.waitForExistence(timeout: 4))
    app.buttons["Offline listener"].tap()
    let field = app.textFields["sign-in-server"]
    XCTAssertTrue(app.staticTexts["sign-in-insecure-address"].waitForExistence(timeout: 5))
    let prefilled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", "http://offline.invalid/music"), object: field)
    XCTAssertEqual(XCTWaiter.wait(for: [prefilled], timeout: 5), .completed)
    XCTAssertFalse(address.exists)
    XCTAssertFalse(app.textFields["Username"].exists)
    XCTAssertFalse(app.buttons["sign-in-continue"].isEnabled)
  }
  @MainActor func testPlaybackReportWithAPausedQueue() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    openAccountAction("Connection details", in: app)
    XCTAssertTrue(app.staticTexts["connection-server-address"].waitForExistence(timeout: 6))
    let copy = app.buttons["copy-playback-report"]
    if !copy.isHittable { app.swipeUp() }
    XCTAssertTrue(copy.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertGreaterThanOrEqual(copy.frame.height, 44)
    capture("playback-report", app: app)
    copy.tap()
    XCTAssertTrue(app.staticTexts["Copied for 10 minutes on this device."].waitForExistence(timeout: 4))
  }

  @MainActor func testActiveConnectionDetailsAtLargeText() throws {
    let app = launchFixture("--large-text")
    openAccountAction("Connection details", in: app)
    let address = app.staticTexts["connection-server-address"]
    XCTAssertTrue(address.waitForExistence(timeout: 3))
    XCTAssertEqual(address.label, "https://fixture.invalid")
    XCTAssertEqual(app.staticTexts["connection-username"].label, "Demo listener")
    XCTAssertLessThanOrEqual(address.frame.maxX, app.frame.maxX)
    XCTAssertTrue(app.buttons["Copy server address"].isHittable)
    capture("connection-large-text", app: app)
    returnToSettings(in: app)
    closeSettings(in: app)
    XCTAssertTrue(app.buttons["Open The quiet hours"].waitForExistence(timeout: 3))
  }
}
