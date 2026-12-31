import UIKit
import XCTest

final class JukeboxUITests: XCTestCase {
  #if LIVE_MUSIC_ACCEPTANCE && AUDIO_CLOCK_ACCEPTANCE
    @MainActor func testColdSavedQueueResumeMeasurements() throws {
      executionTimeAllowance = 1200
      let env = ProcessInfo.processInfo.environment
      let run = try XCTUnwrap(env["JUKEBOX_QUEUE_RUN"].flatMap(UUID.init(uuidString:)))
      let deadline = try XCTUnwrap(env["JUKEBOX_QUEUE_DEADLINE"].flatMap(Double.init))
      let app = XCUIApplication()
      app.launchArguments = ["--fixture", "--muted", "--transport-ui=" + run.uuidString]
      app.launchEnvironment["JUKEBOX_QUEUE_DEADLINE"] = String(deadline)
      func invoke(_ step: String, timeout: TimeInterval) throws -> (result: String, observedMS: Int)
      {
        guard deadline - Date.now.timeIntervalSince1970 > timeout + 8 else {
          throw URLError(.timedOut)
        }
        app.launchEnvironment["JUKEBOX_QUEUE_SAMPLE"] = run.uuidString + ":" + step
        let start = ProcessInfo.processInfo.systemUptime
        app.launch()
        defer { app.terminate() }
        let result = app.staticTexts["queue-resume-result"].firstMatch
        guard result.waitForExistence(timeout: timeout) else { throw URLError(.timedOut) }
        let value = result.label
        return (value, Int(((ProcessInfo.processInfo.systemUptime - start) * 1_000).rounded()))
      }
      defer {
        XCTAssertEqual(
          try? invoke("cleanup", timeout: 10).result, "clean", "Queue sample cleanup failed")
      }
      let preparation = try invoke("prepare", timeout: 120).result
      guard preparation == "prepared" else {
        XCTFail(preparation)
        return
      }
      var processes = Set<Int>()
      for pair in 0..<30 {
        let order = pair.isMultiple(of: 2) ? ["one", "many"] : ["many", "one"]
        for size in order {
          let (response, observed) = try invoke(size, timeout: 40)
          let columns = response.split(separator: " ")
          guard columns.count == 5, columns.first == "ok",
            let ready = Int(columns[1]), let decoded = Int(columns[2]), let clock = Int(columns[3]),
            let pid = Int(columns[4]), processes.insert(pid).inserted, ready > 0, ready <= decoded,
            ready <= clock, observed >= max(decoded, clock)
          else {
            XCTFail("Queue sample \(pair) \(size) returned \(response)")
            return
          }
          XCTContext.runActivity(
            named:
              "QueueResume pair=\(pair) size=\(size) ready_ms=\(ready) decoded_ms=\(decoded) clock_ms=\(clock) pid=\(pid) observed_ms=\(observed)"
          ) { _ in }
        }
      }
      XCTAssertEqual(processes.count, 60)
    }
  #endif
  @MainActor func capture(
    _ name: String, app: XCUIApplication, screen: Bool = false
  ) {
    #if !JUKEBOX_CI
      let attachment = XCTAttachment(
        screenshot: screen ? XCUIScreen.main.screenshot() : app.screenshot())
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    #endif
  }
  func assertSameBounds(
    _ actual: CGRect, _ expected: CGRect, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.01, file: file, line: line)
    XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.01, file: file, line: line)
    XCTAssertEqual(actual.width, expected.width, accuracy: 0.01, file: file, line: line)
    XCTAssertEqual(actual.height, expected.height, accuracy: 0.01, file: file, line: line)
  }

  @MainActor func visibleFrame(
    _ element: XCUIElement, timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line
  ) throws -> CGRect {
    var reserved: CGRect?
    let visible = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        guard let frame = try? element.snapshot().frame, !frame.isEmpty else { return false }
        reserved = frame
        return true
      }
    }
    if !visible.evaluate(with: nil) {
      let ready = XCTNSPredicateExpectation(predicate: visible, object: nil)
      _ = XCTWaiter.wait(for: [ready], timeout: timeout)
    }
    return try XCTUnwrap(reserved, "Element had no visible frame", file: file, line: line)
  }
  @MainActor func waitForButton(
    _ button: XCUIElement, in app: XCUIApplication, timeout: TimeInterval,
    onTimeout: (String) -> Void = { _ in }
  ) -> Bool {
    let start = ProcessInfo.processInfo.systemUptime
    var samples = 0
    var last = ""
    let ready = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        samples += 1
        do {
          let frame = try button.snapshot().frame
          guard frame.width >= 44, frame.height >= 44 else {
            last = "small frame \(frame)"
            return false
          }
          let window = app.frame
          guard window.contains(frame) else {
            last = "frame \(frame) outside \(window)"
            return false
          }
          guard button.isHittable else {
            last = "unhittable frame \(frame)"
            return false
          }
          return true
        } catch {
          last = "snapshot error \((error as NSError).code)"
          return false
        }
      }
    }
    if ready.evaluate(with: nil) { return true }
    let remaining = timeout - (ProcessInfo.processInfo.systemUptime - start)
    if remaining > 0 {
      let expectation = XCTNSPredicateExpectation(predicate: ready, object: nil)
      if XCTWaiter.wait(for: [expectation], timeout: remaining) == .completed { return true }
    }
    let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1_000)
    onTimeout("\(samples) samples in \(elapsed)ms, last \(last)")
    return false
  }
  @MainActor func edgeBack(
    _ app: XCUIApplication, leaving marker: XCUIElement? = nil, from bar: XCUIElement? = nil,
    returningTo destination: XCUIElement, file: StaticString = #filePath, line: UInt = #line
  ) {
    let source = marker ?? bar
    let back = bar?.buttons["BackButton"] ?? app.navigationBars.buttons.element(boundBy: 0)
    guard waitForButton(back, in: app, timeout: bar == nil ? 5 : 4) else {
      return XCTFail("Navigation bar was not ready for a back swipe", file: file, line: line)
    }
    if let source, !source.exists {
      return XCTFail("Source missing before back swipe", file: file, line: line)
    }
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
    start.press(
      forDuration: 0.12,
      thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.45)),
      withVelocity: .fast, thenHoldForDuration: 0)
    if let source, source.exists, !source.waitForNonExistence(timeout: 5) {
      return XCTFail("Back swipe did not leave \(source.identifier)", file: file, line: line)
    }
    guard destination.appears(within: 5) else {
      return XCTFail("Previous view missing after back swipe: \(destination)", file: file, line: line)
    }
    XCTAssertTrue(
      destination.isHittable || destination.wait(for: \.isHittable, toEqual: true, timeout: 5),
      "Back did not reach \(destination.identifier)", file: file, line: line)
  }

  @MainActor func tapVisible(
    _ element: XCUIElement, in app: XCUIApplication,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    guard let frame = try? visibleFrame(element, timeout: 5, file: file, line: line) else { return }
    let window = app.frame
    let visible = frame.intersection(window)
    guard !visible.isEmpty, element.isEnabled,
      window.contains(frame) ? element.isHittable : (visible.width >= 44 && visible.height >= 44)
    else {
      return XCTFail("Control not reachable in the app window", file: file, line: line)
    }
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: visible.midX - window.minX, dy: visible.midY - window.minY)
    ).tap()
  }

  @MainActor func hasValue(_ expected: String, in element: XCUIElement) -> Bool {
    if element.value as? String == expected { return true }
    let matches = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == %@", expected), object: element)
    return XCTWaiter.wait(for: [matches], timeout: 4) == .completed
      || element.value as? String == expected
  }

  @MainActor func enterText(
    _ text: String, into field: XCUIElement, in app: XCUIApplication,
    expecting value: String? = nil,
    verticalOffset: CGFloat? = nil, requiredKey: String? = nil,
    file: StaticString = #filePath, line: UInt = #line
  ) async throws {
    if let verticalOffset {
      try await tapSettledField(field, in: app, verticalOffset: verticalOffset)
    } else {
      XCTAssertTrue(
        field.wait(for: \.isHittable, toEqual: true, timeout: 5), file: file, line: line)
      field.tap()
    }
    guard app.waitForKeyboard(visible: true, timeout: 8) else {
      return XCTFail("The keyboard did not open for the tapped field", file: file, line: line)
    }
    if let requiredKey,
      !app.keys[requiredKey].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 20)
    {
      return XCTFail("Keyboard appeared but its \(requiredKey) key is blocked", file: file, line: line)
    }
    if verticalOffset != nil {
      _ = try await settledControlFrame(field, in: app)
    }
    field.typeText(text)
    if let value, !hasValue(value, in: field) {
      let actual = field.value as? String
      let empty = actual == nil || actual == field.placeholderValue
      let reason = empty ? "Field still empty" : "Expected \(value.count) characters, received \(actual?.count ?? 0)"
      XCTFail(
        "\(reason) after typing. Keyboard visible \(app.isKeyboardVisible)", file: file, line: line)
    }
  }

  @MainActor func tapSettledField(
    _ field: XCUIElement, in app: XCUIApplication, verticalOffset: CGFloat
  ) async throws {
    let frame = try await settledControlFrame(field, in: app)
    let point = CGPoint(x: frame.midX, y: frame.midY + verticalOffset)
    guard frame.contains(point) else {
      return XCTFail("Tap outside the text field. Point: \(point), field: \(frame)")
    }
    let window = app.frame
    app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: point.x - window.minX, dy: point.y - window.minY)
    ).tap()
  }

  @MainActor func settledControlFrame(
    _ control: XCUIElement, in app: XCUIApplication, timeout: TimeInterval = 15
  ) async throws -> CGRect {
    let window = app.frame
    var previousFrame = (try? control.snapshot().frame) ?? .null
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .seconds(timeout))
    repeat {
      try await Task.sleep(for: .milliseconds(100))
      let frame = (try? control.snapshot().frame) ?? .null
      if !frame.isEmpty, window.contains(frame), frame == previousFrame, control.isHittable {
        return frame
      }
      previousFrame = frame
    } while clock.now < deadline
    XCTContext.runActivity(named: "Last control frame: \(previousFrame), window: \(window)") { _ in
      XCTFail("The control did not settle inside the app window")
    }
    throw URLError(.timedOut)
  }

  @MainActor func showSearchField(_ app: XCUIApplication) -> XCUIElement {
    app.browseTabButtons["Search"].tap()
    let field = app.textFields["global-search-field"].firstMatch
    XCTAssertTrue(field.appears(within: 3))
    return field
  }
  @MainActor func openSearch(_ app: XCUIApplication) {
    showSearchField(app).tap()
  }
  @MainActor func currentPlayerTitle(_ app: XCUIApplication) -> String {
    let link = app.buttons["player-open-album"]
    XCTAssertTrue(link.appears(within: 4))
    let prefix = "Open album for "
    let label = link.label
    XCTAssertTrue(label.hasPrefix(prefix))
    return String(label.dropFirst(prefix.count))
  }

  @MainActor func openPlayerQueue(_ app: XCUIApplication) -> XCUIElement {
    app.buttons["Open now playing"].tap()
    return openFullQueue(app)
  }

  @MainActor func openFullQueue(_ app: XCUIApplication) -> XCUIElement {
    let queue = app.buttons["player-queue"]
    XCTAssertTrue(waitForButton(queue, in: app, timeout: 5))
    XCTAssertGreaterThanOrEqual(queue.frame.height + 1e-9, 44)
    queue.tap()
    return showQueueHistory(app)
  }

  @MainActor func chooseQueueAction(
    _ title: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    tapControl(app.buttons["queue-actions"], timeout: 5, file: file, line: line)
    tapControl(app.buttons[title], timeout: 5, file: file, line: line)
  }

  @MainActor func showQueueHistory(_ app: XCUIApplication) -> XCUIElement {
    let actions = app.buttons["queue-actions"]
    XCTAssertTrue(actions.wait(for: \.label, toEqual: "Up next", timeout: 5))
    chooseQueueAction("Show all songs", in: app)
    XCTAssertTrue(actions.wait(for: \.label, toEqual: "All songs", timeout: 4))
    let list = app.descendants(matching: .any).matching(identifier: "queue-list").firstMatch
    XCTAssertTrue(list.appears(within: 5))
    XCTAssertTrue(app.buttons["player-queue"].isSelected)
    XCTAssertFalse(app.navigationBars["Queue"].exists)
    return list
  }

  @MainActor func closePlayerQueue(_ app: XCUIApplication) {
    let close = app.buttons["close-player"]
    XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertGreaterThanOrEqual(close.frame.height + 1e-9, 44)
    close.tap()
  }
  @MainActor func openMusicLibraries(_ app: XCUIApplication) {
    let picker = app.buttons["media-picker"]
    XCTAssertTrue(picker.appears(within: 3))
    XCTAssertGreaterThanOrEqual(picker.frame.height, 44)
    picker.mediaButtonCenter.press(forDuration: 0.85)
    let sources = app.buttons["collection-music"]
    XCTAssertTrue(sources.appears(within: 3))
    sources.tap()
    XCTAssertTrue(app.buttons["Live recordings"].appears(within: 3))
  }

  @MainActor func selectMusicLibrary(_ title: String, in app: XCUIApplication) {
    openMusicLibraries(app)
    let option = app.buttons[title]
    XCTAssertTrue(option.appears(within: 3))
    option.tap()
  }

  @MainActor func assertContinuousBrowseCanvas(
    _ app: XCUIApplication, controls: XCUIElement, viewport: XCUIElement
  ) throws {
    let account = app.buttons["Accounts"]
    let image = try XCTUnwrap(app.screenshot().image.cgImage)
    let window = app.frame
    let header = controls.frame
    func color(_ y: CGFloat) throws -> [Int] {
      try screenColor(image, screen: window, y: y)
    }
    let canvas = try color(max(viewport.frame.minY, header.maxY) + 18)
    for sample in [try color(account.frame.midY), try color(header.midY)] {
      for channel in 0..<3 {
        XCTAssertLessThanOrEqual(
          abs(sample[channel] - canvas[channel]), 3,
          "Header and content should share the canvas color")
      }
    }
  }

  @MainActor func screenColor(
    _ image: CGImage, screen: CGRect, xOffset: CGFloat = 6, y: CGFloat
  )
    throws
    -> [Int]
  {
    let scale = CGFloat(image.width) / screen.width
    let rect = CGRect(
      x: (xOffset - 1) * scale, y: (y - screen.minY - 1) * scale,
      width: 2 * scale, height: 2 * scale
    ).integral
    let sample = try XCTUnwrap(image.cropping(to: rect))
    var rgba = [UInt8](repeating: 0, count: 4)
    try rgba.withUnsafeMutableBytes { bytes in
      let context = try XCTUnwrap(
        CGContext(
          data: bytes.baseAddress, width: 1, height: 1,
          bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return rgba.prefix(3).map(Int.init)
  }

  @MainActor func makeApp() -> XCUIApplication {
    XCUIApplication(bundleIdentifier: "dev.jukebox.ios")
  }

  var transportArgument: String { "--transport-ui=" + UUID().uuidString }

  @MainActor private func fixtureApplication() -> XCUIApplication {
    let app = makeApp()
    addTeardownBlock {
      MainActor.assumeIsolated {
        let state = app.state
        if state != .notRunning && state != .unknown { app.terminate() }
      }
    }
    return app
  }

  @MainActor func launchFixture(_ options: String...) -> XCUIApplication {
    let app = fixtureApplication()
    app.launchArguments = ["--fixture", "--muted"] + options
    app.launch()
    return app
  }

  var heldLibraryArguments: [String] {
    ["--fixture", "--muted", transportArgument, "--hold-library"]
  }

  var heldHomeArguments: [String] {
    ["--fixture", "--muted", transportArgument, "--hold-home"]
  }

  var songPlayButton: NSPredicate {
    NSPredicate(
      format: "identifier BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)", "song-",
      "song-actions-")
  }

  @MainActor func launchPlaybackFixture(
    slow: Bool = false, longAlbum: Bool = false, dark: Bool? = nil
  )
    -> XCUIApplication
  {
    continueAfterFailure = false
    XCTAssert(dark == nil || (longAlbum && !slow), "A fixed appearance requires the standard long-album fixture.")
    let app = fixtureApplication()
    app.launchArguments = ["--fixture", "--muted", transportArgument]
    if slow { app.launchArguments.append("--slow-fixture") }
    if longAlbum { app.launchArguments.append("--long-album") }
    if let dark { app.launchArguments.append(dark ? "--appearance-dark" : "--appearance-light") }
    app.launch()
    return app
  }

  @MainActor func swipeFeaturedCardLeft(_ app: XCUIApplication, frame: CGRect) {
    let line = frame.midY / app.frame.height
    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.83, dy: line))
    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: line))
    start.press(forDuration: 0.08, thenDragTo: end)
  }

  @MainActor func dragBrowsePage(_ app: XCUIApplication, points: CGFloat) {
    let start = app.coordinate(
      withNormalizedOffset: CGVector(dx: 0.48, dy: points < 0 ? 0.71 : 0.34))
    start.press(
      forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: 0, dy: points)),
      withVelocity: .slow, thenHoldForDuration: 0.18)
  }

  @MainActor func selectLibraryTab(
    _ tab: XCUIElement, in app: XCUIApplication, strip identifier: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let strip = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    guard strip.waitForExistence(timeout: 5), tab.waitForExistence(timeout: 5) else {
      return XCTFail("Missing category in \(identifier)", file: file, line: line)
    }
    for _ in 0...5 {
      let frame = tab.frame
      let bounds = strip.frame.intersection(app.frame)
      let target = frame.intersection(bounds)
      if min(target.width, target.height) + 1e-6 >= 44 {
        XCTAssertTrue(tab.isEnabled, file: file, line: line)
        let point = CGVector(dx: target.midX - app.frame.minX, dy: target.midY - app.frame.minY)
        app.coordinate(withNormalizedOffset: .zero).withOffset(point).tap()
        XCTAssertTrue(tab.wait(for: \.isSelected, toEqual: true, timeout: 4),
          "Tap on \(tab.identifier) at \(point) did not select it", file: file, line: line)
        return
      }
      let forward = frame.midX > bounds.midX
      let from = strip.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.82 : 0.18, dy: 0.5))
      let to = strip.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.18 : 0.82, dy: 0.5))
      from.press(forDuration: 0.08, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    XCTFail("Could not expose a 44 pt target for \(tab.identifier) in \(strip.frame)", file: file, line: line)
  }

  @MainActor func revealInBrowse(
    _ element: XCUIElement, app: XCUIApplication, up: Bool = true
  ) {
    let bar = app.navigationBars.firstMatch
    let rail = app.buttons.matching(
      NSPredicate(format: "identifier IN %@", ["music-category-Albums", "book-tab-All", "photo-tab-All"]))
    let header = bar.exists ? bar : rail.firstMatch
    guard let frame = try? header.snapshot().frame, !frame.isEmpty else {
      return XCTFail("Missing the navigation bar or Library controls above the scroll view")
    }
    let top = frame.maxY
    let mini = app.buttons["Open now playing"]
    let bottom = mini.exists ? mini.frame.minY : app.browseTabs.frame.minY
    lazy var step: CGFloat = (up ? -1 : 1) * min(240, app.frame.height * 0.28)
    for attempt in 0...12 {
      if element.exists {
        let frame = element.frame
        if !frame.isEmpty, frame.midY > top + 4, frame.midY < bottom - 4, element.isHittable {
          return
        }
      }
      if attempt == 12 { break }
      dragBrowsePage(app, points: step)
    }
    XCTFail("Scroll view did not reveal " + element.description)
  }

  @MainActor func loadPausedFixtureAlbum(_ app: XCUIApplication) {
    let play = app.buttons["Play The quiet hours"]
    revealInBrowse(play, app: app)
    XCTAssertTrue(play.appears(within: 8))
    play.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.appears(within: 5))
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 3))
  }

  @MainActor func tapControl(
    _ button: XCUIElement, _ message: String = "", timeout: TimeInterval = 8,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertTrue(
      button.wait(for: \.isHittable, toEqual: true, timeout: timeout), message, file: file, line: line)
    button.tap()
  }

  @MainActor func checkReaderChrome(
    _ app: XCUIApplication, content: XCUIElement, position: XCUIElement, captureName: String
  ) {
    let frame = content.frame
    let center = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    center.tap()
    XCTAssertTrue(position.waitForNonExistence(timeout: 4))
    capture(captureName, app: app)
    XCTAssertEqual(content.frame.minY, frame.minY, accuracy: 1)
    XCTAssertEqual(content.frame.width, frame.width, accuracy: 1)
    center.tap()
    XCTAssertTrue(position.appears(within: 4))
    XCTAssertEqual(content.frame.minY, frame.minY, accuracy: 1)
    XCTAssertEqual(content.frame.width, frame.width, accuracy: 1)
  }

  @MainActor func openSoundtrack(_ app: XCUIApplication, timeout: TimeInterval) {
    let title = "Open Tides and timber · Complete orchestral soundtrack and extended anniversary edition"
    let album = app.buttons[title]
    XCTAssertTrue(album.appears(within: timeout), title)
    album.tap()
  }

  @MainActor func openQuietHours(_ app: XCUIApplication, timeout: TimeInterval = 8) {
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.appears(within: timeout))
    album.tap()
  }

  @MainActor func playQuietHours(_ app: XCUIApplication) {
    openQuietHours(app)
    tapControl(app.buttons["Play album"], timeout: 5)
  }
}

extension XCUIApplication {
  @MainActor private var keyboardSignal: XCUIElement {
    let signal = NSPredicate(
      format: "elementType IN %@ OR (elementType == %d AND (identifier == %@ OR label == %@))",
      [XCUIElement.ElementType.keyboard.rawValue, XCUIElement.ElementType.key.rawValue],
      XCUIElement.ElementType.button.rawValue, "Next keyboard", "Next keyboard")
    return descendants(matching: .any).matching(signal).firstMatch
  }

  @MainActor var isKeyboardVisible: Bool { keyboardSignal.exists }

  @MainActor func waitForKeyboard(visible: Bool, timeout: TimeInterval = 3) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    let signal = keyboardSignal
    if signal.exists == visible { return true }
    let remaining = deadline - ProcessInfo.processInfo.systemUptime
    guard remaining > 0 else { return false }
    return visible ? signal.waitForExistence(timeout: remaining) : signal.waitForNonExistence(timeout: remaining)
  }

  @MainActor var keyboardFrame: CGRect? {
    let system = keyboards.firstMatch
    if system.exists {
      let bounds = system.frame
      if !bounds.isEmpty { return bounds }
    }
    let switchKey = buttons["Next keyboard"].firstMatch
    if switchKey.exists {
      let top = frame.minY
      let key = switchKey.frame
      let panels = otherElements.containing(.button, identifier: "Next keyboard")
        .allElementsBoundByIndex.map(\.frame)
        .filter { $0.minY > top && $0.minY < key.minY && $0.contains(key) }
      if let panel = panels.min(by: { $0.minY < $1.minY }) {
        return panel
      }
    }
    guard let root = try? snapshot() else { return nil }
    func keyFrames(in node: any XCUIElementSnapshot) -> [CGRect] {
      if node.elementType == .key { return node.frame.isEmpty ? [] : [node.frame] }
      return node.children.flatMap { keyFrames(in: $0) }
    }
    let frames = keyFrames(in: root)
    guard frames.count > 1 else { return nil }
    return frames.reduce(CGRect.null) { $0.union($1) }
  }

  @MainActor var browseTabButtons: XCUIElementQuery {
    browseTabs.descendants(matching: .button)
  }

  @MainActor var browseTabs: XCUIElement {
    descendants(matching: .any).matching(identifier: "browse-tabs").firstMatch
  }
}

extension XCUIElement {
  @MainActor var mediaButtonCenter: XCUICoordinate {
    coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
  }
}
