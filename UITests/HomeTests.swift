import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor private var localDevice: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

  @MainActor func testMusicHomeTitlesOpenTheirShelfDestinations() throws {
    let app = launchFixture(transportArgument, "--long-album", "--appearance-dark", "--home-history")
    let home = app.scrollViews["home-scroll"]
    let recent = home.buttons["home-heading-recent"]
    let gems = home.buttons["home-gems"]
    for (button, title) in [(recent, "Recently played"), (gems, "Hidden gems")] {
      let frame = try visibleFrame(button, timeout: 8)
      XCTAssertEqual(button.label, title)
      XCTAssertGreaterThanOrEqual(frame.height, 44)
      XCTAssertGreaterThanOrEqual(frame.width, 44)
      XCTAssertLessThan(frame.width, app.frame.width * 0.6)
    }
    let greeting = home.buttons["music-discovery"]
    let bar = home.buttons["discovery-pair"]
    let subtitle = home.staticTexts["Albums you’ve played at most once"]
    XCTAssertTrue(subtitle.appears(within: 5))
    XCTAssertTrue(bar.label.contains("Up next: "), bar.label)
    capture("music-home-titles", app: app)
    let root = app.coordinate(withNormalizedOffset: .zero)
    func checkGap(_ point: CGPoint) {
      root.withOffset(CGVector(dx: point.x, dy: point.y)).tap()
      XCTAssertTrue(greeting.isHittable)
      XCTAssertTrue(app.browseTabButtons["Home"].isSelected)
      XCTAssertFalse(app.navigationBars["For You"].exists)
    }
    for button in [recent, greeting, gems] {
      checkGap(CGPoint(x: app.frame.width * 0.72, y: button.frame.midY))
    }
    let titleGap = subtitle.frame.minY - gems.frame.maxY
    checkGap(CGPoint(x: greeting.frame.midX, y: greeting.frame.maxY + 8))
    checkGap(CGPoint(x: greeting.frame.midX, y: greeting.frame.maxY + titleGap + 8))
    checkGap(CGPoint(x: subtitle.frame.midX, y: subtitle.frame.midY))
    XCTAssertEqual(titleGap, 4, accuracy: 1)
    let first = home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recommended-album-'")).firstMatch
    XCTAssertEqual(first.frame.minY - subtitle.frame.maxY, 12, accuracy: 1)
    XCTAssertTrue(bar.isHittable)
    gems.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    XCTAssertTrue(app.staticTexts["Hidden gems"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    let rediscovered = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Explore album '"))
    let firstRecord = rediscovered["Explore album Soft geometry"]
    let secondRecord = rediscovered["Explore album Small hours, wide skies"]
    let firstFrame = try visibleFrame(firstRecord, timeout: 5)
    let secondFrame = try visibleFrame(secondRecord, timeout: 5)
    XCTAssertEqual(secondFrame.minY - firstFrame.maxY, 32, accuracy: 1)
    capture("music-home-gems", app: app)
    tapControl(app.navigationBars.buttons["Back"].firstMatch)
    XCTAssertTrue(recent.wait(for: \.isHittable, toEqual: true, timeout: 5))
    recent.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
    XCTAssertTrue(app.buttons["music-category-Recent"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    capture("music-home-recent", app: app)
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
  }

  @MainActor func testHomeReselectionScrollsToTop() throws {
    let app = launchFixture(transportArgument, "--long-album", "--appearance-dark", "--home-history")
    let home = app.scrollViews["home-scroll"]
    let overview = app.browseTabButtons["Home"]
    let recent = home.buttons["home-heading-recent"]
    let gems = home.buttons["home-gems"]
    XCTAssertTrue(gems.wait(for: \.isHittable, toEqual: true, timeout: 8))
    let top = try visibleFrame(recent, timeout: 5).minY
    let initial = gems.frame.minY
    dragBrowsePage(app, points: -230)
    let scrolled = gems.frame.minY
    XCTAssertLessThan(scrolled, initial - 150)
    tapControl(app.browseTabButtons["Library"])
    tapControl(overview)
    XCTAssertTrue(gems.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(gems.frame.minY, scrolled, accuracy: 2)
    capture("home-before-reselect", app: app)
    tapControl(overview)
    XCTAssertTrue(recent.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(recent.frame.minY, top, accuracy: 2)
    XCTAssertEqual(gems.frame.minY, initial, accuracy: 2)
    XCTAssertTrue(overview.isSelected)
    capture("home-after-reselect", app: app)
    tapControl(overview)
    XCTAssertEqual(recent.frame.minY, top, accuracy: 2)
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
  }

  @MainActor func testBooksHomeReselectionScrollsToTop() throws {
    let app = launchFixture("--single-library", "--appearance-dark", transportArgument)
    openCollection("Books", app: app)
    let read = app.buttons["book-continue"]
    let recordings = app.buttons["media-all-recordings"]
    let top = try visibleFrame(read, timeout: 8).midY
    let shelf = try visibleFrame(recordings, timeout: 8).midY
    capture("books-before-scroll", app: app)
    dragBrowsePage(app, points: -190)
    capture("books-before-reselect", app: app)
    XCTAssertLessThan(try visibleFrame(recordings, timeout: 5).midY, shelf - 100)
    tapControl(app.browseTabButtons["Home"])
    XCTAssertTrue(read.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(read.frame.midY, top, accuracy: 2)
    XCTAssertEqual(recordings.frame.midY, shelf, accuracy: 2)
    capture("books-after-reselect", app: app)
  }

  @MainActor func testCompactPairDragHandoff() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let home = app.scrollViews["home-scroll"]
    let pair = home.buttons["discovery-pair"]
    let play = home.buttons["discovery-play-both"]
    tapControl(play)
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 8))
    tapControl(play)
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Resume", timeout: 5))
    let art = home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recommended-album-'")).firstMatch
    XCTAssertTrue(art.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let rect = art.frame
    let before = pair.frame.minY
    capture("drag-start", app: app)
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: rect.midX, dy: rect.midY))
    start.press(forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -140)),
      withVelocity: .slow, thenHoldForDuration: 0.18)
    capture("drag-art", app: app)
    XCTAssertFalse(app.staticTexts["album-heading"].exists)
    XCTAssertTrue(home.isHittable)
    XCTAssertLessThan(pair.frame.minY, before - 80)
    XCTAssertEqual(play.label, "Resume")
    let y = pair.frame.midY
    let target = pair.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    target.press(forDuration: 0.10, thenDragTo: target.withOffset(CGVector(dx: 0, dy: 120)),
      withVelocity: .slow, thenHoldForDuration: 0.18)
    capture("drag-pair", app: app)
    XCTAssertFalse(app.buttons["next-album-close"].exists)
    XCTAssertGreaterThan(pair.frame.midY, y + 70)
    XCTAssertEqual(play.label, "Resume")
  }

  @MainActor func testForYouMixAndListeningStayInHome() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--long-album", "--appearance-dark", "--home-history")
    let home = app.scrollViews["home-scroll"]
    XCTAssertTrue(home.appears(within: 8))
    let recent = home.buttons["home-heading-recent"]
    let top = try visibleFrame(recent, timeout: 8).minY
    let entry = home.buttons["music-discovery"].firstMatch
    XCTAssertTrue(entry.appears(within: 8))
    revealInBrowse(entry, app: app)
    capture("page-discovery-entry", app: app)
    let start = entry.frame.minY
    XCTAssertTrue(entry.label.hasPrefix("Good "), entry.label)
    entry.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.25)).tap()
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    XCTAssertTrue(app.staticTexts["discovery-heading"].appears(within: 5))
    XCTAssertFalse(app.buttons.matching(identifier: "music-discovery").allElementsBoundByIndex.contains { $0.isHittable })
    let play = app.buttons["daily-play"]
    XCTAssertTrue(play.appears(within: 6))
    XCTAssertTrue(play.isEnabled)
    XCTAssertTrue(app.staticTexts["On repeat"].exists)
    XCTAssertTrue(app.staticTexts["Albums on repeat"].exists)
    capture("page-discovery", app: app)
    XCTAssertFalse(app.segmentedControls.buttons["Listening"].exists)
    revealInBrowse(app.buttons["daily-tracks"], app: app)
    app.buttons["daily-tracks"].tap()
    let rows = app.buttons.matching(songPlayButton)
    let second = rows.element(boundBy: 1)
    XCTAssertTrue(second.appears(within: 5))
    let song = try second.snapshot()
    let title = String(song.label.dropFirst("Play ".count))
    let details = try XCTUnwrap(song.value as? String)
    let current = app.staticTexts["mini-title"]
    func playingButton(_ identifier: String, _ label: String) -> XCUIElement {
      app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", identifier, label)).firstMatch
    }
    let toggle = app.buttons["mini-toggle"]
    let pause = playingButton("mini-toggle", "Pause")
    func pauseAndVerifySelectedSong(using button: XCUIElement) {
      XCTAssertTrue(pause.appears(within: 5))
      XCTAssertEqual(current.label, title)
      tapControl(button)
      XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
      XCTAssertEqual(current.label, title)
      let artist = app.staticTexts["mini-artist"].label
      XCTAssertTrue(details.hasPrefix(artist + ", "), "Expected \(details), playing \(artist)")
    }
    revealInBrowse(second, app: app)
    capture("page-daily-tracks", app: app)
    second.tap()
    XCTAssertTrue(current.appears(within: 6))
    XCTAssertTrue(playingButton("daily-play", "Pause daily mix").appears(within: 5))
    capture("page-daily-playing", app: app)
    pauseAndVerifySelectedSong(using: toggle)
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Resume daily mix", timeout: 5))
    revealInBrowse(play, app: app, up: false)
    tapControl(play)
    pauseAndVerifySelectedSong(using: play)
    revealInBrowse(app.buttons["daily-tracks"], app: app, up: false)
    app.buttons["daily-tracks"].tap()
    app.swipeUp()
    app.swipeUp()
    let captions = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'album-caption-'"))
    let middle = app.frame.midX
    let leading = captions.allElementsBoundByIndex.map { (button: $0, bounds: $0.frame) }
      .filter { $0.bounds.minX > 0 && $0.bounds.minX < middle }
    let last = try XCTUnwrap(leading.max { $0.bounds.maxY < $1.bounds.maxY })
    let player = app.buttons["Open now playing"]
    XCTAssertGreaterThanOrEqual(player.frame.minY - last.bounds.maxY, 8)
    XCTAssertTrue(last.button.isHittable)
    capture("page-daily-end", app: app)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    XCTAssertTrue(entry.appears(within: 6))
    capture("page-discovery-return", app: app)
    XCTAssertEqual(try visibleFrame(recent, timeout: 5).minY, top, accuracy: 2)
    XCTAssertEqual(entry.frame.minY, start, accuracy: 2)
    let listening = home.buttons["home-listening"]
    XCTAssertTrue(listening.appears(within: 5))
    revealInBrowse(listening, app: app)
    XCTAssertTrue(listening.isHittable)
    let listeningFrame = listening.frame
    XCTAssertGreaterThanOrEqual(listeningFrame.height + 0.01, 44)
    XCTAssertGreaterThan(listeningFrame.minY, recent.frame.maxY)
    XCTAssertGreaterThan(listeningFrame.minY, home.buttons["home-heading-genres"].frame.maxY)
    capture("home-listening", app: app)
    listening.tap()
    XCTAssertTrue(app.buttons["Previous week"].appears(within: 5))
    XCTAssertTrue(app.navigationBars["Listening"].exists)
    XCTAssertTrue(app.staticTexts["On this \(localDevice)"].appears(within: 5))
    XCTAssertFalse(app.buttons["daily-play"].exists)
    capture("page-listening", app: app)
    app.navigationBars.buttons["Back"].firstMatch.tap()
  }

  @MainActor private func openPair(
    _ app: XCUIApplication, from page: XCUIElement? = nil, preview: Bool = true
  ) throws -> [String] {
    let bar = (page ?? app.scrollViews["home-scroll"]).buttons["discovery-pair"]
    XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 6))
    let order = bar.label
    tapControl(bar)
    let action = app.buttons[preview ? "next-album-play" : "next-album-view"]
    XCTAssertTrue(waitForButton(action, in: app, timeout: 5), "Next Album action: \(action.debugDescription)")
    let covers = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'next-album-cover-'"))
      .allElementsBoundByIndex.filter(\.isHittable)
    XCTAssertEqual(covers.count, 2)
    XCTAssertTrue(try XCTUnwrap(covers.first).label.hasPrefix(preview ? "First, " : "Current album, "))
    let second = try XCTUnwrap(covers.last).label
    let prefix = preview ? "Next, " : "Queued next, "
    XCTAssertTrue(second.hasPrefix(prefix))
    XCTAssertTrue(order.contains("Up next: \(second.dropFirst(prefix.count))"), order)
    return covers.map { String($0.identifier.dropFirst("next-album-cover-".count)) }
  }

  @MainActor private func closePair(_ app: XCUIApplication) {
    let close = app.buttons["next-album-close"]
    tapControl(close)
    XCTAssertTrue(close.waitForNonExistence(timeout: 5))
  }

  @MainActor func testAlbumDiscoveryKeepsSelectionsAndPlaysAnOrderedPair() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let home = app.scrollViews["home-scroll"]
    XCTAssertTrue(home.appears(within: 8))
    let entry = home.buttons["music-discovery"].firstMatch
    XCTAssertTrue(entry.appears(within: 8))
    XCTAssertFalse(app.buttons["music-library-picker"].exists)
    let artist = app.buttons["discovery-topic-artist"]
    XCTAssertTrue(artist.appears(within: 5))
    XCTAssertGreaterThanOrEqual(artist.frame.height + 0.01, 44)
    let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'featured-album-'"))
    revealInBrowse(entry, app: app)
    let bar = home.buttons["discovery-pair"]
    let frame = try visibleFrame(bar, timeout: 5)
    XCTAssertGreaterThan(frame.width, home.frame.width * 0.8)
    XCTAssertEqual(frame.height, 112, accuracy: 1)
    XCTAssertTrue(home.frame.contains(frame))
    XCTAssertLessThanOrEqual(frame.maxY, artist.frame.minY)
    XCTAssertEqual(frame.minX, entry.frame.minX, accuracy: 1)
    XCTAssertFalse(rows.allElementsBoundByIndex.contains { $0.isHittable })
    capture("home-mix-pair", app: app)
    let initial = try openPair(app)
    XCTAssertNotEqual(initial[0], initial[1])
    let playBoth = app.buttons["next-album-play"]
    let queueBoth = app.buttons["next-album-queue"]
    XCTAssertEqual(playBoth.label, "Play both")
    XCTAssertEqual(queueBoth.label, "Queue both")
    XCTAssertTrue(playBoth.isHittable && queueBoth.isHittable)
    let left = playBoth.frame
    let right = queueBoth.frame
    XCTAssertEqual(left.midY, right.midY, accuracy: 1)
    XCTAssertEqual(left.width, right.width, accuracy: 1)
    XCTAssertGreaterThanOrEqual(left.height, 44)
    XCTAssertGreaterThanOrEqual(right.height, 44)
    XCTAssertLessThanOrEqual(left.maxX, right.minX)
    capture("home-pair-preview", app: app)
    closePair(app)
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    let daypart = home.buttons["discovery-topic-time"]
    XCTAssertTrue(daypart.isSelected)
    XCTAssertEqual(entry.label, "Good " + daypart.label.lowercased())
    let minutes = Int((Double(pairQueueSongs(initial).count) * 18 / 60).rounded())
    XCTAssertEqual(entry.value as? String, "2 albums · \(minutes) min")
    XCTAssertFalse(initial.contains("fixture-album-4"))
    XCTAssertEqual(daypart.frame.midY, artist.frame.midY, accuracy: 1)
    XCTAssertGreaterThanOrEqual(daypart.frame.width, 44)
    XCTAssertGreaterThanOrEqual(daypart.frame.height, 44)
    XCTAssertGreaterThanOrEqual(daypart.frame.minX, frame.minX)
    let playFrame = home.buttons["discovery-play-both"].frame
    XCTAssertGreaterThanOrEqual(playFrame.width + 0.01, 44)
    XCTAssertGreaterThanOrEqual(playFrame.height + 0.01, 44)
    XCTAssertLessThanOrEqual(playFrame.maxY, frame.minY)
    XCTAssertGreaterThanOrEqual(entry.frame.height + 0.01, 44)
    XCTAssertLessThan(entry.frame.width, home.frame.width * 0.65)
    XCTAssertLessThanOrEqual(entry.frame.maxX, playFrame.minX)
    XCTAssertLessThanOrEqual(entry.frame.maxY, playFrame.maxY)
    XCTAssertEqual(home.buttons.matching(identifier: "music-discovery").count, 1)
    XCTAssertTrue(artist.isHittable)
    let oldLabel = bar.label
    bar.press(forDuration: 0.85)
    let replacements = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Replace “'"))
    XCTAssertTrue(replacements.element(boundBy: 1).wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertTrue(app.buttons["New pair"].isHittable)
    assertPairMenu(app)
    capture("home-featured-album-menu", app: app, screen: true)
    replacements.element(boundBy: 1).tap()
    XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let replaced = try openPair(app)
    XCTAssertEqual(replaced[0], initial[0])
    XCTAssertNotEqual(replaced[1], initial[1])
    let second = app.buttons["next-album-cover-" + replaced[1]]
    let choice = second.label
    tapControl(second)
    let albumTitle = app.staticTexts["album-heading"]
    XCTAssertTrue(albumTitle.appears(within: 5))
    XCTAssertTrue(choice.hasPrefix("Next, \(albumTitle.label), "))
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertNotEqual(bar.label, oldLabel)
    assertSameBounds(bar.frame, frame)
    XCTAssertFalse(app.buttons["Open now playing"].exists)
    let gems = home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recommended-album-'"))
    let original = gems.allElementsBoundByIndex.map(\.identifier)
    XCTAssertFalse(original.isEmpty)
    tapControl(artist)
    XCTAssertTrue(artist.wait(for: \.isSelected, toEqual: true, timeout: 4))
    XCTAssertFalse(daypart.isSelected)
    XCTAssertEqual(gems.allElementsBoundByIndex.map(\.identifier), original)
    XCTAssertTrue(entry.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let selected = entry.label
    let selectedPair = bar.label
    capture("home-artist-spotlight", app: app)
    entry.tap()
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    let page = app.scrollViews.containing(.staticText, identifier: "discovery-heading").firstMatch
    let heading = page.staticTexts["discovery-heading"]
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(heading.label, selected)
    capture("discovery-opened-artist", app: app)
    let pair = page.buttons["discovery-pair"]
    func previewPair(changedFrom previous: String? = nil) throws -> [String] {
      if let previous {
        let changed = XCTNSPredicateExpectation(
          predicate: NSPredicate(format: "exists == YES AND label != %@", previous), object: pair)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
      }
      let albums = try openPair(app, from: page)
      closePair(app)
      return albums
    }
    XCTAssertTrue(pair.wait(for: \.label, toEqual: selectedPair, timeout: 5))
    XCTAssertEqual(pair.frame.height, frame.height, accuracy: 1)
    XCTAssertFalse(rows.allElementsBoundByIndex.contains { $0.isHittable })
    let artistPair = try previewPair()
    XCTAssertEqual(artistPair.count, 2)
    tapControl(app.buttons["discovery-view-artist"])
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    app.navigationBars.buttons.firstMatch.tap()
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    XCTAssertTrue(artist.appears(within: 4))
    XCTAssertTrue(artist.isSelected)
    XCTAssertTrue(pair.wait(for: \.label, toEqual: selectedPair, timeout: 5))
    let focus = app.buttons["discovery-topic-focus"]
    revealInBrowse(focus, app: app)
    focus.tap()
    XCTAssertTrue(focus.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(heading.wait(for: \.label, toEqual: "Quiet hours", timeout: 5))
    let firstPair = try previewPair()
    XCTAssertEqual(firstPair.count, 2)
    let firstLabel = pair.label
    let options = app.buttons["discovery-options"]
    XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertGreaterThanOrEqual(options.frame.width + 0.01, 44)
    XCTAssertGreaterThanOrEqual(options.frame.height + 0.01, 44)
    options.tap()
    let shuffle = app.buttons["New pair"]
    XCTAssertTrue(shuffle.wait(for: \.isHittable, toEqual: true, timeout: 5))
    shuffle.tap()
    let shuffled = try previewPair(changedFrom: firstLabel)
    XCTAssertEqual(shuffled.count, 2)
    XCTAssertTrue(Set(firstPair).isDisjoint(with: shuffled))
    let shuffledLabel = pair.label
    XCTAssertTrue(pair.wait(for: \.isHittable, toEqual: true, timeout: 5))
    pair.press(forDuration: 0.85)
    XCTAssertTrue(replacements.element(boundBy: 1).wait(for: \.isHittable, toEqual: true, timeout: 5))
    assertPairMenu(app)
    tapControl(replacements.element(boundBy: 0))
    let nextPair = try previewPair(changedFrom: shuffledLabel)
    XCTAssertEqual(nextPair.count, 2)
    XCTAssertNotEqual(nextPair[0], shuffled[0])
    XCTAssertEqual(nextPair[1], shuffled[1])
    XCTAssertFalse(app.buttons["Open now playing"].exists)
    let beforePlayback = pair.label
    XCTAssertTrue(beforePlayback.contains("Up next: "), beforePlayback)
    capture("discovery-fresh-pair", app: app)
    let play = page.buttons["discovery-play-both"]
    tapControl(play)
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 8))
    play.tap()
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Resume", timeout: 6))
    let title = app.staticTexts["mini-title"].label
    let queue = openPlayerQueue(app)
    assertPairQueue(nextPair, in: queue)
    closePlayerQueue(app)
    XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    revealInBrowse(bar, app: app)
    XCTAssertTrue(focus.isSelected)
    XCTAssertFalse(home.buttons["next-album"].exists)
    XCTAssertEqual(bar.label, beforePlayback)
    capture("home-pair-playing", app: app)
    XCTAssertEqual(try openPair(app, preview: false), nextPair)
    let viewQueue = app.buttons["next-album-view"]
    XCTAssertTrue(waitForButton(viewQueue, in: app, timeout: 5))
    XCTAssertEqual(viewQueue.label, "View queue")
    XCTAssertFalse(app.buttons["next-album-apply"].exists)
    XCTAssertFalse(app.buttons["next-album-stop"].exists)
    XCTAssertFalse(app.staticTexts["next-album-outcome"].exists)
    for album in nextPair {
      XCTAssertTrue(app.buttons["next-album-cover-" + album].isHittable)
    }
    capture("album-boundary", app: app)
    viewQueue.tap()
    XCTAssertTrue(app.buttons["player-queue"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertTrue(app.buttons["queue-upcoming-1"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("album-pair-queue", app: app)
    closePlayerQueue(app)
    let singles = app.buttons["home-standalone"]
    revealInBrowse(singles, app: app)
    singles.tap()
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    let track = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'standalone-play-'")).firstMatch
    XCTAssertTrue(track.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    capture("discovery-standalone", app: app)
    let song = app.descendants(matching: .any)
      .matching(identifier: track.identifier.replacingOccurrences(of: "standalone-play-", with: "standalone-song-"))
      .firstMatch
    XCTAssertTrue(song.wait(for: \.isHittable, toEqual: true, timeout: 5))
    song.press(forDuration: 0.85)
    XCTAssertTrue(app.buttons["Play next"].wait(for: \.isHittable, toEqual: true, timeout: 4))
    XCTAssertFalse(app.buttons["Play album"].exists)
    capture("home-standalone-song-menu", app: app, screen: true)
  }

  @MainActor private func assertPairMenu(_ app: XCUIApplication) {
    let play = app.buttons.matching(NSPredicate(
      format: "label == 'Play both' AND identifier != 'discovery-play-both'")).firstMatch
    XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 4))
    for title in ["Add both to queue", "Play both next", "Add both to playlist"] {
      XCTAssertTrue(app.buttons[title].wait(for: \.isHittable, toEqual: true, timeout: 4), title)
    }
  }

  private func pairQueueSongs(_ pair: [String]) -> [String] {
    pair.flatMap { album in
      let count = album == "fixture-album-3" ? 18 : 4
      let prefix = album == "fixture-album" ? "fixture" : album
      return (0..<count).map { "queue-song-\(prefix)-track-\($0)" }
    }
  }

  @MainActor private func assertPairQueue(_ pair: [String], in queue: XCUIElement) {
    let expected = pairQueueSongs(pair)
    let summary = queue.descendants(matching: .any)["queue-summary"].firstMatch
    XCTAssertTrue(summary.appears(within: 5))
    XCTAssertTrue(summary.label.contains("Song 1 of \(expected.count)"), summary.label)
    let songs = queue.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'queue-song-'"))
    var ordered: [String] = []
    for _ in expected {
      let page = songs.allElementsBoundByIndex.map(\.identifier)
      let extra = page.filter { !ordered.contains($0) }
      guard !extra.isEmpty else { break }
      ordered += extra
      if ordered.count >= expected.count { break }
      let start = queue.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.73))
      start.press(forDuration: 0.05,
        thenDragTo: queue.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    XCTAssertEqual(ordered, expected)
  }

  @MainActor func testCompactPairAdaptsToLargeTextWithoutStartingPlayback() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--large-text", "--appearance-dark")
    let home = app.scrollViews["home-scroll"]
    let pair = home.buttons["discovery-pair"]
    let play = home.buttons["discovery-play-both"]
    let heading = home.buttons["music-discovery"]
    XCTAssertTrue(pair.wait(for: \.isHittable, toEqual: true, timeout: 8))
    let frame = try visibleFrame(pair, timeout: 6)
    XCTAssertTrue(home.frame.contains(frame))
    XCTAssertGreaterThan(frame.height, 112)
    XCTAssertLessThanOrEqual(play.frame.maxY, frame.minY)
    XCTAssertLessThanOrEqual(heading.frame.maxY, frame.minY)
    XCTAssertLessThanOrEqual(frame.maxY, home.buttons["discovery-topic-time"].frame.minY)
    let mediaTitle = try assertHomeTitle("Music", in: app)
    XCTAssertGreaterThan(mediaTitle.minX, app.buttons["Accounts"].frame.maxX)
    XCTAssertLessThan(mediaTitle.maxX, app.buttons["home-customize"].frame.minX)
    capture("home-pair-accessibility", app: app)
    pair.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.50)).tap()
    XCTAssertTrue(app.buttons["next-album-close"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    let first = app.buttons["next-album-play"]
    let second = app.buttons["next-album-queue"]
    XCTAssertTrue(second.appears(within: 5))
    XCTAssertLessThanOrEqual(first.frame.maxY, second.frame.minY)
    capture("home-pair-drawer-accessibility", app: app)
    closePair(app)
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    XCTAssertEqual(play.label, "Play both")
  }

  @MainActor func testFeaturedPairMenuQueuesBothAlbumsInOrder() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let home = app.scrollViews["home-scroll"]
    let play = home.buttons["discovery-play-both"]
    XCTAssertTrue(play.wait(for: \.isHittable, toEqual: true, timeout: 8))
    let bar = home.buttons["discovery-pair"]
    let label = bar.label
    let pair = try openPair(app)
    closePair(app)
    play.press(forDuration: 0.85)
    XCTAssertTrue(app.buttons["Add both to playlist"].wait(for: \.isHittable, toEqual: true, timeout: 5))
    assertPairMenu(app)
    capture("home-pair-play-menu", app: app, screen: true)
    tapControl(app.buttons["Add both to playlist"])
    let picker = app.buttons["playlist-destination-fixture-playlist-morning"]
    XCTAssertTrue(picker.appears(within: 5))
    tapControl(app.buttons["Cancel"])
    XCTAssertTrue(picker.waitForNonExistence(timeout: 5))
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    XCTAssertTrue(bar.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
    let outside = app.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.11))
    start.press(forDuration: 0.85, thenDragTo: outside, withVelocity: .slow, thenHoldForDuration: 0)
    let append = app.buttons["Add both to queue"]
    if append.exists { outside.tap() }
    XCTAssertTrue(append.waitForNonExistence(timeout: 4))
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
    XCTAssertFalse(app.buttons["next-album-close"].exists)
    start.press(forDuration: 0.85)
    XCTAssertTrue(append.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let target = append.frame
    outside.tap()
    XCTAssertTrue(append.waitForNonExistence(timeout: 4))
    let release = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: target.midX - app.frame.minX, dy: target.midY - app.frame.minY))
    start.press(forDuration: 0.8, thenDragTo: release, withVelocity: .default, thenHoldForDuration: 0)
    XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.label, toEqual: "Play", timeout: 8))
    XCTAssertFalse(app.staticTexts["album-heading"].exists)
    XCTAssertEqual(bar.label, label)
    let queue = openPlayerQueue(app)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("home-pair-queued", app: app)
    assertPairQueue(pair, in: queue)
  }

  @MainActor func testForYouChangesRelatedAlbumsWithoutStartingPlayback() throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let entry = app.scrollViews["home-scroll"].buttons["music-discovery"].firstMatch
    XCTAssertTrue(entry.appears(within: 8))
    tapControl(entry)
    let options = app.buttons["related-options"]
    XCTAssertTrue(options.wait(for: \.isHittable, toEqual: true, timeout: 6))
    capture("related-before", app: app)
    let before = options.label
    let position = options.frame.minY
    let recommendations = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recommended-album-'"))
    let first = try XCTUnwrap(recommendations.allElementsBoundByIndex.first?.identifier)
    let heading = try visibleFrame(app.staticTexts["discovery-heading"], timeout: 5)
    let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: heading.midX, dy: heading.midY))
    origin.press(forDuration: 0.08, thenDragTo: origin.withOffset(CGVector(dx: 0, dy: app.frame.height * 0.4)),
      withVelocity: XCUIGestureVelocity(rawValue: 350), thenHoldForDuration: 0.2)
    let updated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      MainActor.assumeIsolated {
        options.isHittable && abs(options.frame.minY - position) <= 2
          && (options.label != before || recommendations.firstMatch.identifier != first)
      }
    }, object: options)
    let result = XCTWaiter.wait(for: [updated], timeout: 8)
    capture("related-refreshed", app: app)
    XCTAssertEqual(result, .completed,
      "Before \(before) \(position) \(first). After \(options.label) \(options.frame.minY) \(recommendations.firstMatch.identifier)")
    tapControl(options)
    XCTAssertTrue(app.buttons["Refresh suggestions"].exists || app.buttons.matching(
      NSPredicate(format: "label CONTAINS ' · '")).allElementsBoundByIndex.contains { $0.isHittable })
    capture("related-sources", app: app, screen: true)
    XCTAssertFalse(app.buttons["mini-toggle"].exists)
  }

  @MainActor func testAlbumDetailResumesTheSecondTrackWithoutReplacingThePair() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let home = app.scrollViews["home-scroll"]
    let play = home.buttons["discovery-play-both"]
    XCTAssertTrue(play.appears(within: 8))
    let albums = try openPair(app)
    let first = try XCTUnwrap(albums.first)
    let total = albums.contains("fixture-album-3") ? 22 : 8
    tapControl(app.buttons["next-album-play"])
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 8))
    tapControl(app.buttons["Next track"])
    let song = app.staticTexts["mini-title"]
    XCTAssertTrue(song.wait(for: \.label, toEqual: "A place to return", timeout: 6))
    tapControl(play)
    XCTAssertTrue(play.wait(for: \.label, toEqual: "Resume", timeout: 5))
    XCTAssertEqual(try openPair(app, preview: false), albums)
    tapControl(app.buttons["next-album-cover-" + first])
    let detail = app.scrollViews["album-scroll"].buttons["album-play"]
    XCTAssertTrue(detail.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    XCTAssertEqual(detail.value as? String, "Resume")
    capture("album-detail-pair-paused", app: app)
    tapControl(detail)
    XCTAssertTrue(detail.wait(for: \.label, toEqual: "Pause album", timeout: 5))
    XCTAssertEqual(song.label, "A place to return")
    tapControl(detail)
    XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.label, toEqual: "Play", timeout: 5))
    let queue = openPlayerQueue(app)
    let summary = queue.descendants(matching: .any)["queue-summary"].firstMatch
    XCTAssertTrue(summary.appears(within: 5))
    XCTAssertTrue(summary.label.contains("Song 2 of \(total)"), summary.label)
  }

  @MainActor func testHomeKeepsThePlayingGemInPlaceAndResumesTheCurrentSong() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let home = app.scrollViews["home-scroll"]
    let covers = home.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recommended-album-'"))
    XCTAssertTrue(covers.firstMatch.appears(within: 8))
    let initial = covers.allElementsBoundByIndex.map(\.identifier)
    let chosen = try XCTUnwrap(initial.first)
    let cover = home.buttons[chosen].firstMatch
    let title = String(cover.label.dropFirst("Explore album ".count))
    let id = String(chosen.dropFirst("recommended-album-".count))
    let transport = home.buttons["recommended-transport-" + id].firstMatch
    revealInBrowse(transport, app: app)
    XCTAssertEqual(transport.label, "Play " + title)
    XCTAssertGreaterThanOrEqual(transport.frame.width + 0.01, 44)
    XCTAssertGreaterThanOrEqual(transport.frame.height + 0.01, 44)
    tapControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause " + title, timeout: 8))
    XCTAssertEqual(covers.allElementsBoundByIndex.map(\.identifier), initial)
    tapControl(app.buttons["Next track"])
    let current = app.staticTexts["mini-title"]
    XCTAssertTrue(current.wait(for: \.label, toEqual: "A place to return", timeout: 6))
    XCTAssertTrue(transport.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let caption = home.buttons["recommended-caption-" + id].firstMatch
    XCTAssertLessThanOrEqual(caption.frame.maxY, app.buttons["mini-toggle"].frame.minY + 1)
    tapControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Resume " + title, timeout: 5))
    XCTAssertEqual(current.label, "A place to return")
    XCTAssertEqual(covers.allElementsBoundByIndex.map(\.identifier), initial)
    let position = cover.frame
    capture("home-gem-paused", app: app)
    tapControl(transport)
    XCTAssertTrue(transport.wait(for: \.label, toEqual: "Pause " + title, timeout: 5))
    XCTAssertEqual(current.label, "A place to return")
    XCTAssertEqual(cover.frame, position)
    tapControl(transport)
    XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.label, toEqual: "Play", timeout: 5))
    tapControl(cover)
    XCTAssertTrue(app.staticTexts["album-heading"].wait(for: \.label, toEqual: title, timeout: 5))
    XCTAssertEqual(current.label, "A place to return")
  }

  @MainActor func testAlbumMenusOnHomeAndInLibrary() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    func menu(_ cover: XCUIElement, captureName: String, command: String = "Play album") {
      XCTAssertTrue(cover.wait(for: \.isHittable, toEqual: true, timeout: 6))
      cover.press(forDuration: 0.85)
      for action in [command, "Play next", "Add to queue", "Add to playlist"] {
        XCTAssertTrue(app.buttons[action].wait(for: \.isHittable, toEqual: true, timeout: 4), action)
      }
      XCTAssertFalse(app.staticTexts["album-heading"].exists)
      XCTAssertFalse(app.buttons["Replace album"].exists)
      capture(captureName, app: app, screen: true)
    }

    tapControl(app.browseTabButtons["Library"])
    let library = app.collectionViews["music-collection"]
    menu(library.buttons["Open The quiet hours"], captureName: "library-album-menu")
    XCTAssertFalse(app.buttons["Open now playing"].exists)
    app.buttons["Play album"].tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5))
    toggle.tap()
    XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5))
    tapControl(app.browseTabButtons["Home"])

    let recent = app.buttons["Open recent album The quiet hours"]
    menu(recent, captureName: "home-recent-album-menu", command: "Resume album")
    let next = app.buttons["Play next"].frame
    app.buttons["Add to playlist"].tap()
    let destination = app.buttons["playlist-destination-fixture-playlist-morning"]
    XCTAssertTrue(destination.appears(within: 5))
    tapControl(app.buttons["Cancel"])
    XCTAssertTrue(destination.waitForNonExistence(timeout: 5))
    XCTAssertTrue(recent.wait(for: \.isHittable, toEqual: true, timeout: 5))
    let target = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: next.midX - app.frame.minX, dy: next.midY - app.frame.minY))
    recent.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      .press(forDuration: 0.7, thenDragTo: target, withVelocity: .default, thenHoldForDuration: 0)
    let undo = app.buttons["queue-undo"]
    tapControl(undo)
    XCTAssertTrue(undo.waitForNonExistence(timeout: 3))

    let favorites = app.scrollViews["home-rail-favorites"]
    let favorite = favorites.buttons["Open A field guide to distant weather"]
    revealInBrowse(favorite, app: app)
    menu(favorite, captureName: "home-favorite-album-menu")
    app.buttons["Add to queue"].tap()
    XCTAssertTrue(undo.appears(within: 4))
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertEqual(app.staticTexts["mini-title"].label, "First light")
    let queue = openPlayerQueue(app)
    let summary = queue.descendants(matching: .any)["queue-summary"].firstMatch
    XCTAssertTrue(summary.appears(within: 5))
    XCTAssertTrue(summary.label.contains("Song 1 of 8"), summary.label)
    XCTAssertTrue(queue.buttons["queue-song-fixture-album-1-track-0"].appears(within: 5))
  }

  @MainActor func testNextAlbumQueuesBothAfterThePausedRecord() throws {
    continueAfterFailure = false
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    loadPausedFixtureAlbum(app)
    let current = app.staticTexts["mini-title"].label
    let home = app.scrollViews["home-scroll"]
    revealInBrowse(home.buttons["discovery-pair"], app: app, up: false)
    XCTAssertFalse(home.buttons["next-album"].exists)
    let pair = try openPair(app)
    let append = app.buttons["next-album-queue"]
    capture("pair-add-to-queue", app: app)
    tapControl(append)
    XCTAssertTrue(append.waitForNonExistence(timeout: 5))
    XCTAssertEqual(app.staticTexts["mini-title"].label, current)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
    let queue = openPlayerQueue(app)
    let summary = queue.descendants(matching: .any)["queue-summary"].firstMatch
    let count = 4 + pairQueueSongs(pair).count
    XCTAssertTrue(summary.appears(within: 5))
    XCTAssertTrue(summary.label.contains("Song 1 of \(count)"), summary.label)
    XCTAssertEqual(app.buttons["player-toggle"].label, "Play")
    capture("pair-appended", app: app)
  }

  @MainActor func testForYouKeepsTitleAndOnePairAcrossTopics() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    loadPausedFixtureAlbum(app)
    let heading = app.scrollViews["home-scroll"].buttons["music-discovery"]
    revealInBrowse(heading, app: app, up: false)
    tapControl(heading)
    let nav = app.navigationBars["For You"]
    let title = nav.staticTexts["For You"]
    let page = app.scrollViews.containing(.staticText, identifier: "discovery-heading").firstMatch
    XCTAssertTrue(nav.appears(within: 5))
    for topic in ["artist", "focus", "artist", "time"] {
      let button = page.buttons["discovery-topic-" + topic]
      tapControl(button)
      XCTAssertTrue(button.wait(for: \.isSelected, toEqual: true, timeout: 4))
      let frame = try visibleFrame(title, timeout: 4)
      XCTAssertTrue(nav.frame.contains(frame))
      XCTAssertEqual(page.buttons.matching(identifier: "discovery-pair").count, 1)
      XCTAssertFalse(page.buttons["next-album"].exists)
    }
    capture("discovery-stable-title", app: app)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }

  @MainActor func testNextAlbumCoverFlowSelectsAndStops() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: false)
    loadPausedFixtureAlbum(app)
    let title = app.staticTexts["mini-title"].label
    let home = app.scrollViews["home-scroll"]
    let heading = home.buttons["music-discovery"]
    revealInBrowse(heading, app: app, up: false)
    XCTAssertFalse(home.buttons["next-album"].exists)
    tapControl(heading)
    XCTAssertTrue(app.navigationBars["For You"].appears(within: 5))
    let page = app.scrollViews.containing(.staticText, identifier: "discovery-heading").firstMatch
    let pair = page.buttons["discovery-pair"]
    XCTAssertTrue(pair.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(page.buttons["next-album"].exists)
    _ = try openPair(app, from: page)
    closePair(app)
    let mini = app.buttons["Open now playing"]
    let player = app.scrollViews["player-scroll"]
    let next = player.buttons["next-album"]
    func revealSuggestion() {
      XCTAssertTrue(app.buttons["player-cover"].wait(for: \.isSelected, toEqual: true, timeout: 5))
      XCTAssertTrue(next.appears(within: 5))
      app.otherElements["player-stage"].swipeUp()
      if !next.isHittable { player.swipeUp() }
      XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 5))
    }
    tapControl(mini)
    revealSuggestion()
    XCTAssertEqual(next.value as? String, "Choose")
    tapControl(next)
    let covers = app.scrollViews["next-album-covers"]
    XCTAssertTrue(covers.appears(within: 5))
    let dots = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'next-album-dot-'"))
    XCTAssertGreaterThanOrEqual(dots.count, 2)
    let first = dots.element(boundBy: 0)
    let second = dots.element(boundBy: 1)
    XCTAssertGreaterThanOrEqual(first.frame.width + 0.01, 44)
    XCTAssertGreaterThanOrEqual(first.frame.height + 0.01, 44)
    tapControl(first)
    XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 4))
    covers.swipeLeft(velocity: .slow)
    XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 4))
    let album = String(second.identifier.dropFirst("next-album-dot-".count))
    let cover = app.buttons["next-album-cover-" + album]
    XCTAssertTrue(cover.isSelected)
    XCTAssertEqual(cover.frame.midX, covers.frame.midX, accuracy: 2)
    let stop = app.buttons["next-album-stop"]
    let apply = app.buttons["next-album-apply"]
    capture("next-album-cover-flow", app: app)
    tapControl(stop)
    XCTAssertTrue(stop.isSelected)
    XCTAssertFalse(second.isSelected)
    XCTAssertEqual(apply.label, "Stop after this album")
    tapControl(second)
    XCTAssertFalse(stop.isSelected)
    XCTAssertEqual(apply.label, "Queue album")
    tapControl(apply)
    XCTAssertTrue(apply.waitForNonExistence(timeout: 8))
    XCTAssertTrue(app.buttons["next-album-close"].waitForNonExistence(timeout: 5))
    closePlayerQueue(app)
    XCTAssertTrue(pair.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(page.buttons["next-album"].exists)
    tapControl(mini)
    tapControl(app.buttons["player-queue"])
    let upcoming = app.descendants(matching: .any).matching(identifier: "queue-upcoming").firstMatch
    XCTAssertTrue(upcoming.appears(within: 5))
    let queued = upcoming.buttons["next-album"]
    if !queued.isHittable { upcoming.swipeUp(velocity: .slow) }
    XCTAssertTrue(upcoming.buttons["queue-expand-album"].appears(within: 5))
    tapControl(queued)
    XCTAssertTrue(cover.wait(for: \.isSelected, toEqual: true, timeout: 5))
    XCTAssertFalse(apply.exists)
    XCTAssertEqual(app.buttons["next-album-view"].label, "Open album")
    let caption = app.descendants(matching: .any).matching(identifier: "next-album-caption").firstMatch
    XCTAssertTrue(caption.appears(within: 5))
    XCTAssertTrue(caption.label.contains("Queued next"), caption.label)
    XCTAssertFalse(caption.label.contains("Playback stops"), caption.label)
    tapControl(stop)
    tapControl(apply)
    XCTAssertTrue(apply.waitForNonExistence(timeout: 5))
    XCTAssertTrue(app.buttons["next-album-close"].waitForNonExistence(timeout: 5))
    XCTAssertFalse(upcoming.buttons["queue-expand-album"].exists)
    tapControl(app.buttons["player-cover"])
    revealSuggestion()
    XCTAssertEqual(next.value as? String, "Change")
    closePlayerQueue(app)
    XCTAssertTrue(pair.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(page.buttons["next-album"].exists)
    tapControl(app.navigationBars.buttons["Back"].firstMatch)
    XCTAssertTrue(heading.wait(for: \.isHittable, toEqual: true, timeout: 5))
    XCTAssertFalse(home.buttons["next-album"].exists)
    XCTAssertEqual(app.staticTexts["mini-title"].label, title)
    XCTAssertEqual(app.buttons["mini-toggle"].label, "Play")
  }

  @MainActor func testHomeAndPlaylistPullToRefresh() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    func pull(
      _ marker: XCUIElement, in list: XCUIElement, below header: XCUIElement,
      name: String, from origin: XCUIElement? = nil
    ) throws {
      typealias Sample = (revision: String, frame: CGRect)
      func settled(after previous: Sample? = nil) throws -> Sample {
        var revision = "unobserved"
        var observedFrame = CGRect.null
        var lookupFailure: String?
        var frame: CGRect?
        var sample: Sample?
        let ready = NSPredicate { _, _ in
          MainActor.assumeIsolated {
            do {
              let status = try (origin ?? list).snapshot()
              observedFrame = status.frame
              revision = status.value as? String ?? "missing value"
              guard revision.hasPrefix("Revision "), revision != previous?.revision else { return false }
              let measured = try marker.snapshot().frame
              frame = measured
              guard !measured.isEmpty else { return false }
              if let previous, abs(measured.minY - previous.frame.minY) > 2 { return false }
              sample = (revision, measured)
              return true
            } catch {
              let failure = error as NSError
              lookupFailure = "\(failure.domain) \(failure.code)"
              return false
            }
          }
        }
        if !ready.evaluate(with: nil) {
          let wait = XCTNSPredicateExpectation(predicate: ready, object: nil)
          XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 12), .completed,
            "\(name) from \(String(describing: previous)) ended at \(revision), frame \(String(describing: frame)), "
            + "status at \(observedFrame), last lookup error \(lookupFailure ?? "none")")
        }
        return try XCTUnwrap(sample)
      }
      XCTAssertTrue((origin ?? marker).appears(within: 8), "\(name) pull origin missing")
      let before = try settled()
      let headerFrame = try header.snapshot().frame
      XCTAssertFalse(headerFrame.isEmpty, "\(name) header has no visible bounds")
      XCTAssertGreaterThanOrEqual(before.frame.minY, headerFrame.maxY)
      capture(name + "-before", app: app)
      if let origin {
        XCTAssertTrue(origin.wait(for: \.isHittable, toEqual: true, timeout: 5), "\(name) pull origin covered")
      }
      let anchor = try origin?.snapshot().frame ?? before.frame
      XCTAssertFalse(anchor.isEmpty, "\(name) pull origin empty")
      let window = app.frame
      let viewport = window.intersection(list.frame)
      let distance = min(window.height * 0.4, viewport.maxY - anchor.midY - 44)
      XCTAssertTrue(viewport.contains(CGPoint(x: anchor.midX, y: anchor.midY)) && distance > 0,
        "\(name) origin \(anchor), viewport \(viewport)")
      let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
        CGVector(dx: anchor.midX - window.minX, dy: anchor.midY - window.minY))
      start.press(
        forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
        withVelocity: XCUIGestureVelocity(rawValue: 350), thenHoldForDuration: 0.2)
      let after = try settled(after: before)
      XCTAssertEqual(after.frame.minY, before.frame.minY, accuracy: 2)
      capture(name + "-after", app: app)
    }
    let home = app.scrollViews["home-scroll"].firstMatch
    let greeting = home.buttons["music-discovery"].firstMatch
    XCTAssertTrue(greeting.appears(within: 8))
    XCTAssertFalse(home.buttons["home-heading-recent"].exists)
    try pull(greeting, in: home, below: app.buttons["Accounts"], name: "home")
    app.browseTabButtons["Library"].tap()
    let category = app.buttons["music-category-Playlists"]
    category.tap()
    let playlist = app.buttons["playlist-fixture-playlist-long"]
    try pull(playlist, in: app.scrollViews["playlist-collection"], below: category, name: "playlists")
    playlist.tap()
    let songs = app.descendants(matching: .any)["playlist-detail-songs"].firstMatch
    try pull(app.staticTexts["playlist-heading"], in: songs,
      below: app.navigationBars.firstMatch, name: "playlist-detail")
  }

  @MainActor func testFavoriteAlbumAppearsFirstOnHomeAndCanBeRemovedThere() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let favorites = app.scrollViews["home-rail-favorites"]
    let target = favorites.buttons["Open The quiet hours"]
    let original = favorites.buttons["Open A field guide to distant weather"]
    XCTAssertTrue(original.appears(within: 8))
    revealInBrowse(original, app: app)
    let leading = original.frame.minX
    XCTAssertFalse(target.exists)
    app.browseTabButtons["Library"].tap()
    let album = app.collectionViews["music-collection"].buttons["Open The quiet hours"]
    XCTAssertTrue(album.appears(within: 8))
    album.tap()
    let heart = app.buttons["album-favorite"]
    XCTAssertTrue(heart.wait(for: \.isEnabled, toEqual: true, timeout: 6))
    XCTAssertEqual(heart.label, "Add to favorites")
    heart.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(target.appears(within: 8))
    XCTAssertTrue(target.isHittable)
    XCTAssertEqual(target.frame.minX, leading, accuracy: 2)
    capture("home-album-favorited", app: app)
    target.tap()
    XCTAssertTrue(heart.wait(for: \.label, toEqual: "Remove from favorites", timeout: 6))
    heart.tap()
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(original.appears(within: 8))
    XCTAssertTrue(target.waitForNonExistence(timeout: 5))
    XCTAssertEqual(original.frame.minX, leading, accuracy: 2)
    capture("home-favorite-removed", app: app)
  }

  @MainActor func testHomeFavoritesFiltersTheRegularMusicLibrary() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let shortcut = app.buttons["home-heading-favorites"]
    XCTAssertTrue(shortcut.appears(within: 8))
    XCTAssertTrue(app.buttons["music-discovery"].appears(within: 8))
    XCTAssertEqual(shortcut.label, "View all favorites")
    revealInBrowse(shortcut, app: app)
    let before = shortcut.frame
    XCTAssertGreaterThanOrEqual(before.height + 0.01, 44)
    XCTAssertLessThan(before.width, app.frame.width * 0.5)
    app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: app.frame.width * 0.86, dy: before.midY)).tap()
    XCTAssertTrue(app.browseTabButtons["Home"].isSelected)
    tapControl(shortcut)

    let collection = app.collectionViews["music-collection"]
    let album = collection.buttons["Open A field guide to distant weather"]
    XCTAssertTrue(album.appears(within: 8))
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    XCTAssertTrue(app.buttons["music-category-Albums"].isSelected)
    XCTAssertFalse(app.navigationBars["Favorites"].exists)
    XCTAssertFalse(collection.buttons["Open The quiet hours"].exists)
    let heart = app.buttons["music-favorites"]
    XCTAssertTrue(heart.isSelected)
    XCTAssertTrue((app.buttons["music-sort-filter"].value as? String ?? "").contains("Favorites"))
    capture("library-favorites", app: app)
    app.buttons["music-category-Songs"].tap()
    XCTAssertTrue(collection.buttons["song-fixture-album-1-track-0"].appears(within: 6))
    XCTAssertTrue(heart.isSelected)
    heart.tap()
    XCTAssertTrue(collection.buttons["song-fixture-track-0"].appears(within: 6))
    XCTAssertFalse(heart.isSelected)
    tapControl(app.buttons["music-category-Albums"])
    XCTAssertTrue(collection.buttons["Open The quiet hours"].appears(within: 6))
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(shortcut.appears(within: 5))
    XCTAssertEqual(shortcut.frame.minY, before.minY, accuracy: 2)
    tapControl(shortcut)
    XCTAssertTrue(collection.buttons["song-fixture-album-1-track-0"].appears(within: 6))
    XCTAssertTrue(app.buttons["music-category-Songs"].isSelected)
    XCTAssertTrue(heart.isSelected)
    XCTAssertFalse(collection.buttons["song-fixture-track-0"].exists)
    capture("library-favorites-return", app: app)
  }

  @MainActor func testHomeShelfRefreshAndLibraryShortcut() throws {
    let app = launchPlaybackFixture()
    let home = app.scrollViews["home-scroll"]
    func pull(_ rail: XCUIElement, to x: CGFloat = 0.12) {
      let start = rail.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5))
      start.press(
        forDuration: 0.1, thenDragTo: rail.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)),
        withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    func checkRefresh(_ rail: XCUIElement, card: XCUIElement, name: String, title: String) {
      let heading = home.buttons["home-heading-" + name]
      if !heading.isHittable { revealInBrowse(heading, app: app, up: false) }
      XCTAssertTrue(heading.isHittable)
      XCTAssertTrue(card.isHittable)
      let position = card.frame
      let height = rail.frame.height
      let page = home.value as? String
      XCTAssertEqual(rail.value as? String, "Revision 0")
      pull(rail)
      XCTAssertEqual(rail.value as? String, "Revision 0")
      XCTAssertEqual(card.frame.minX, position.minX, accuracy: 2)
      heading.press(forDuration: 0.85)
      tapControl(app.buttons["Refresh " + title])
      XCTAssertTrue(hasValue("Revision 1", in: rail))
      XCTAssertEqual(home.value as? String, page)
      XCTAssertEqual(card.frame.minY, position.minY, accuracy: 2)
      XCTAssertEqual(card.frame.minX, position.minX, accuracy: 2)
      XCTAssertEqual(rail.frame.height, height, accuracy: 1)
      XCTAssertTrue(app.browseTabButtons["Home"].isSelected)
      capture("home-" + name + "-refreshed", app: app)
    }

    let favorites = home.scrollViews["home-rail-favorites"]
    let first = favorites.buttons["Open A field guide to distant weather"]
    XCTAssertTrue(first.appears(within: 8))
    revealInBrowse(first, app: app)
    let end = favorites.frame.maxX - (first.frame.minX - favorites.frame.minX)
    let cards = favorites.buttons.matching(
      NSPredicate(format: "label BEGINSWITH 'Open ' OR identifier BEGINSWITH 'home-song-'"))
    var trailing: XCUIElement?
    for _ in 0..<5 {
      pull(favorites)
      trailing = cards.allElementsBoundByIndex.last { abs($0.frame.maxX - end) < 2 }
      if trailing != nil { break }
    }
    let last = try XCTUnwrap(trailing, "The last favorite should align with the trailing page inset")
    XCTAssertEqual(last.frame.maxX, end, accuracy: 2)
    checkRefresh(favorites, card: last, name: "favorites", title: "Favorites")
    let lists = home.scrollViews["home-rail-playlists"]
    let rotation = lists.buttons["Open playlist Morning rotation"]
    revealInBrowse(rotation, app: app)
    checkRefresh(lists, card: rotation, name: "playlists", title: "Your playlists")

    let playlists = home.buttons["home-heading-playlists"]
    XCTAssertTrue(playlists.appears(within: 8))
    revealInBrowse(playlists, app: app)
    let before = playlists.frame.minY
    playlists.tap()
    let morning = app.descendants(matching: .any)["playlist-fixture-playlist-morning"].firstMatch
    XCTAssertTrue(morning.appears(within: 6))
    XCTAssertTrue(app.browseTabButtons["Library"].isSelected)
    XCTAssertTrue(app.buttons["music-category-Playlists"].isSelected)
    morning.tap()
    let detail = app.navigationBars["Morning rotation"]
    XCTAssertTrue(detail.appears(within: 5))
    detail.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(morning.appears(within: 5))
    app.browseTabButtons["Home"].tap()
    XCTAssertTrue(playlists.appears(within: 5))
    XCTAssertEqual(playlists.frame.minY, before, accuracy: 2)

    let rail = home.scrollViews["home-rail-genres"]
    let card = rail.buttons["Open genre Instrumental"]
    revealInBrowse(card, app: app)
    pull(rail, to: 0.8)
    XCTAssertEqual(rail.value as? String, "Revision 0")
    checkRefresh(rail, card: card, name: "genres", title: "Genres")
    let genres = home.buttons["home-heading-genres"]
    revealInBrowse(genres, app: app, up: false)
    genres.tap()
    let index = app.scrollViews["library-genres"]
    XCTAssertTrue(index.appears(within: 6))
    XCTAssertTrue(app.buttons["music-category-Genres"].isSelected)
    let instrumental = index.buttons["Instrumental"]
    let found = instrumental.waitForExistence(timeout: 6)
    capture("library-genres", app: app)
    XCTAssertTrue(found)
    instrumental.tap()
    XCTAssertTrue(app.navigationBars["Instrumental"].appears(within: 5))
  }

  @MainActor func testAlbumArtworkReturnsToShelfGridAndList() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    let title = "A field guide to distant weather"
    let heading = app.staticTexts["album-heading"]
    let favorites = app.scrollViews["home-rail-favorites"]
    let cover = favorites.buttons["Open " + title]
    XCTAssertTrue(cover.appears(within: 8))
    revealInBrowse(cover, app: app)
    revealInBrowse(favorites.buttons["Play " + title], app: app)
    let original = cover.frame
    let customize = app.buttons["home-customize"]
    XCTAssertTrue(customize.isHittable)
    let buttonFrame = customize.frame
    capture("album-origin", app: app)
    cover.tap()
    XCTAssertTrue(heading.wait(for: \.label, toEqual: title, timeout: 5))
    XCTAssertFalse(customize.exists && customize.isHittable)
    cancelAlbumReturn(app)
    capture("album-cancelled-return", app: app)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(cover.appears(within: 5))
    XCTAssertTrue(cover.isHittable)
    XCTAssertEqual(cover.frame, original)
    XCTAssertTrue(customize.isHittable)
    XCTAssertEqual(customize.frame, buttonFrame)
    XCTAssertTrue(favorites.buttons["Play " + title].isHittable)
    capture("album-returned", app: app)

    app.browseTabButtons["Library"].tap()
    let collection = app.collectionViews["music-collection"]
    for layout in ["Grid", "List"] {
      chooseBrowseLayout(app, layout)
      let target = collection.buttons["Open The quiet hours"]
      XCTAssertTrue(target.appears(within: 5))
      let before = target.frame
      target.tap()
      XCTAssertTrue(heading.wait(for: \.label, toEqual: "The quiet hours", timeout: 5))
      XCTAssertTrue(app.buttons["Play album"].wait(for: \.isHittable, toEqual: true, timeout: 5))
      XCTContext.runActivity(named: "Return from album to \(layout)") { _ in
        edgeBack(app, leaving: heading, returningTo: target)
      }
      XCTAssertEqual(target.frame.minY, before.minY, accuracy: 2)
      XCTAssertTrue(collection.buttons["Play The quiet hours"].isHittable)
      XCTAssertFalse(app.buttons["Open now playing"].exists, layout)
    }
    collection.buttons["Play The quiet hours"].tap()
    XCTAssertTrue(app.staticTexts["mini-title"].wait(for: \.label, toEqual: "First light", timeout: 5))
  }

  @MainActor private func cancelAlbumReturn(_ app: XCUIApplication) {
    let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.45))
    edge.press(
      forDuration: 0.08, thenDragTo: edge.withOffset(CGVector(dx: 38, dy: 0)),
      withVelocity: .slow, thenHoldForDuration: 0.3)
    XCTAssertTrue(app.buttons["Play album"].isHittable)
    XCTAssertFalse(app.buttons["Open now playing"].exists)
  }

  @MainActor func testRecentlyPlayedIsFirstAndOpensCanonicalAlbum() throws {
    let app = launchFixture(transportArgument)
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    XCTAssertFalse(app.staticTexts["Recently added"].exists)
    revealInBrowse(app.buttons["Open The quiet hours"], app: app)
    app.buttons["Open The quiet hours"].tap()
    XCTAssertTrue(app.buttons["Play album"].appears(within: 5))
    cancelAlbumReturn(app)
    app.buttons["Play album"].tap()
    XCTAssertTrue(app.buttons["mini-toggle"].wait(for: \.label, toEqual: "Pause", timeout: 5))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let recent = app.buttons["home-heading-recent"]
    XCTAssertTrue(recent.appears(within: 8))
    XCTAssertLessThan(recent.frame.minY, app.buttons["home-heading-discover"].frame.minY)
    revealInBrowse(app.buttons["Open recent album The quiet hours"], app: app, up: false)
    XCTAssertTrue(app.buttons["Open recent album The quiet hours"].isHittable)
    XCTAssertFalse(app.buttons["Play recent album The quiet hours"].exists)
    let toggle = app.buttons["mini-toggle"]
    if toggle.label == "Pause" { toggle.tap() }
    capture("home-recently-played", app: app)
    app.buttons["Open recent album The quiet hours"].tap()
    XCTAssertTrue(app.staticTexts["album-heading"].appears(within: 5))
    XCTAssertTrue(app.buttons["Play album"].exists)
    XCTAssertEqual(toggle.label, "Play")
    if app.buttons["mini-toggle"].label == "Pause" { app.buttons["mini-toggle"].tap() }
    app.buttons["North Window"].tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 5))
    capture("artist-shared-identity", app: app)
  }

  @MainActor func testRecentlyPlayedShowsSixAlbumsAsSingleNavigationTargets() throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: true)
    XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8))
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
    library.tap()
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: true, timeout: 5))
    let albums = [
      ("The quiet hours", "North Window"),
      ("A field guide to distant weather", "Mira Sol"),
      (
        "Tides and timber · Complete orchestral soundtrack and extended anniversary edition",
        "The Lantern Quartet"
      ),
      ("After the last train", "Étienne Marchand"),
      ("Soft geometry", "Aki Sato"),
      ("The river remembers", "Elena & the Satellites"),
      ("Small hours, wide skies", "North Window"),
    ]
    let toggle = app.buttons["mini-toggle"]
    let currentArtist = app.staticTexts["mini-artist"]
    let collection = app.collectionViews["music-collection"]
    XCTAssertTrue(collection.waitForExistence(timeout: 5))
    XCTAssertTrue(collection.buttons["Play The quiet hours"].appears(within: 5))
    for (title, artist) in albums {
      let play = collection.buttons["Play " + title]
      revealInBrowse(play, app: app)
      play.tap()
      XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Pause", timeout: 5), title)
      toggle.tap()
      XCTAssertTrue(toggle.wait(for: \.label, toEqual: "Play", timeout: 5), title)
      XCTAssertTrue(currentArtist.wait(for: \.label, toEqual: artist, timeout: 8), title)
    }
    app.browseTabButtons["Home"].tap()
    let recent = app.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", "Open recent album "))
    XCTAssertTrue(app.scrollViews["home-scroll"].appears(within: 8))
    XCTAssertTrue(recent.element(boundBy: 5).appears(within: 5))
    XCTAssertEqual(recent.count, 6)
    XCTAssertFalse(app.buttons["Open recent album The quiet hours"].exists)
    XCTAssertEqual(recent.element(boundBy: 0).label, "Open recent album Small hours, wide skies")
    for index in 0..<recent.count { XCTAssertTrue(recent.element(boundBy: index).isHittable) }
    XCTAssertEqual(
      app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Play recent album ")).count,
      0)
    capture("home-six-recent-albums", app: app)
  }

  @MainActor func showsFixturePlaylistArtwork(_ card: XCUIElement) -> Bool {
    guard let image = card.screenshot().image.cgImage else { return false }
    let side = min(image.width, image.height)
    guard side > 32, let cover = image.cropping(to: CGRect(x: 0, y: 0, width: side, height: side))
    else { return false }
    var rgba = [UInt8](repeating: 0, count: 24 * 24 * 4)
    return rgba.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: 24, height: 24,
          bitsPerComponent: 8, bytesPerRow: 96, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(cover, in: CGRect(x: 0, y: 0, width: 24, height: 24))
      var blue = 0
      var gold = 0
      for i in stride(from: 0, to: buffer.count, by: 4) {
        let r = Int(buffer[i])
        let g = Int(buffer[i + 1])
        let b = Int(buffer[i + 2])
        if r < 120, b > r + 20, g > r + 8 { blue += 1 }
        if r > 165, g > 145, r > b + 30, g > b + 15 { gold += 1 }
      }
      return blue > 100 && gold > 12
    }
  }

  @MainActor func testHomeGlassShelvesResumeBothAxesAfterAlbumBack() throws {
    let app = launchPlaybackFixture()
    let scroll = app.scrollViews["home-scroll"]
    XCTAssertTrue(scroll.appears(within: 8))
    let play = scroll.buttons["Play The quiet hours"]
    XCTAssertTrue(scroll.buttons["music-discovery"].appears(within: 5))
    XCTAssertFalse(scroll.buttons["home-heading-recent"].exists)
    capture("home-glass-overview", app: app)
    revealInBrowse(play, app: app)
    play.tap()
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.appears(within: 6))
    XCTAssertTrue(scroll.buttons["home-heading-recent"].appears(within: 5))
    let toggle = app.buttons["mini-toggle"]
    if toggle.label == "Pause" { toggle.tap() }
    let rail = scroll.scrollViews["home-rail-discover"]
    revealInBrowse(rail, app: app)
    XCTAssertEqual(scroll.frame.minY, app.frame.minY, accuracy: 1)
    XCTAssertEqual(scroll.frame.maxY, app.frame.maxY, accuracy: 1)
    let railCenter = rail.frame.midY
    let start = app.coordinate(withNormalizedOffset: .zero).withOffset(
      CGVector(dx: app.frame.width * 0.85, dy: railCenter))
    start.press(
      forDuration: 0.10, thenDragTo: start.withOffset(CGVector(dx: -app.frame.width * 0.62, dy: 0)),
      withVelocity: .slow, thenHoldForDuration: 0.25)
    let bounds = app.frame
    let upper = app.navigationBars.firstMatch.frame.maxY
    let lower = mini.frame.minY
    let selected = try XCTUnwrap(
      try browseRows(rail).first { row in
        row.label.hasPrefix("Open ") && row.label != "Open The quiet hours"
          && !row.frame.isEmpty && row.frame.minX >= bounds.minX && row.frame.maxX <= bounds.maxX
          && row.frame.midY > upper && row.frame.midY < lower
      }?.label)
    let open = rail.buttons[selected]
    XCTAssertTrue(open.isHittable)
    let before = open.frame
    open.tap()
    let heading = app.staticTexts["album-heading"]
    XCTAssertTrue(heading.appears(within: 5))
    XCTAssertEqual(heading.label, String(selected.dropFirst(5)))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let returned = rail.buttons[selected]
    XCTAssertTrue(returned.appears(within: 5))
    let after = returned.frame
    XCTContext.runActivity(
      named: "Home Back x=\(before.minX),\(after.minX) y=\(before.minY),\(after.minY)"
    ) { _ in }
    XCTAssertEqual(before.minX, after.minX, accuracy: 2)
    XCTAssertEqual(before.minY, after.minY, accuracy: 2)
    XCTAssertTrue(returned.isHittable)
    var underHeader = false
    var underPlayer = false
    for step in 0..<12 {
      let rails = ["favorites", "playlists", "discover", "artists", "genres"].map {
        scroll.scrollViews["home-rail-" + $0]
      }
      for visible in rails where visible.exists {
        let rect = visible.frame
        if rect.height > 24 {
          underHeader = underHeader || (rect.minY < upper - 5 && rect.maxY > upper + 5)
          underPlayer = underPlayer || (rect.minY < lower - 5 && rect.maxY > lower + 5)
        }
      }
      if underHeader && underPlayer { break }
      dragBrowsePage(app, points: step < 6 ? -82 : 89)
    }
    XCTAssertTrue(underHeader)
    XCTAssertTrue(underPlayer)
    XCTAssertEqual(toggle.label, "Play")
    capture("home-glass-shelves", app: app)
  }

  @MainActor func testHomeReordersHidesAndRestoresSections() throws {
    let app = launchPlaybackFixture()
    let editor = app.buttons["home-customize"]
    XCTAssertTrue(editor.appears(within: 8))
    editor.tap()
    let titles = [
      "Recently played", "For You", "Favorites", "Your playlists", "Songs on their own",
      "Discover", "Artists", "Genres", "Listening",
    ]
    let order = titles.map { app.buttons["Move " + $0] }
    XCTAssertTrue(order.last!.appears(within: 5))
    for (earlier, later) in zip(order, order.dropFirst()) {
      XCTAssertLessThan(earlier.frame.midY, later.frame.midY)
    }
    app.buttons["Move Your playlists"].tap()
    app.buttons["Move earlier"].tap()
    app.buttons["Hide Discover"].tap()
    XCTAssertTrue(app.buttons["Show Discover"].exists)
    app.buttons["Done"].tap()
    let favorites = app.buttons["home-heading-favorites"]
    let playlists = app.buttons["home-heading-playlists"]
    XCTAssertTrue(playlists.appears(within: 5))
    XCTAssertLessThan(playlists.frame.minY, favorites.frame.minY)
    XCTAssertFalse(app.buttons["home-heading-discover"].exists)
    revealInBrowse(app.buttons["home-listening"], app: app)
    app.buttons["home-listening"].tap()
    XCTAssertTrue(app.navigationBars["Listening"].appears(within: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.browseTabButtons["Library"].tap()
    app.browseTabButtons["Home"].tap()
    editor.tap()
    XCTAssertTrue(app.buttons["Show Discover"].exists)
    XCTAssertLessThan(
      app.buttons["Move Your playlists"].frame.midY, app.buttons["Move Favorites"].frame.midY)
    app.buttons["Restore default layout"].tap()
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["home-heading-discover"].appears(within: 5))
    XCTAssertLessThan(favorites.frame.minY, playlists.frame.minY)
  }

  @MainActor func testHomeOpensPlaylistArtistAndPagedGenreAlbums() throws {
    let app = launchPlaybackFixture()
    let home = app.scrollViews["home-scroll"]
    XCTAssertTrue(home.appears(within: 8))
    let playlists = home.scrollViews["home-rail-playlists"]
    revealInBrowse(playlists, app: app)
    let playlist = playlists.buttons.firstMatch
    XCTAssertTrue(playlist.appears(within: 5))
    let title = String(playlist.label.dropFirst("Open playlist ".count))
    playlist.tap()
    XCTAssertTrue(app.navigationBars[title].appears(within: 5))
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let artist = home.buttons["Open North Window"].firstMatch
    revealInBrowse(artist, app: app)
    artist.tap()
    XCTAssertTrue(app.staticTexts["artist-heading"].appears(within: 5))
    XCTAssertEqual(app.staticTexts["artist-heading"].label, "North Window")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    let genre = home.buttons["Open genre Instrumental"]
    revealInBrowse(genre, app: app)
    genre.press(forDuration: 0.4)
    XCTAssertTrue(app.navigationBars["Instrumental"].appears(within: 5))
    func page(_ label: String) {
      let button = app.buttons[label]
      let bottom = app.browseTabs.frame.minY
      for _ in 0..<12 {
        if button.exists, button.frame.maxY <= bottom, button.isHittable {
          XCTAssertGreaterThanOrEqual(button.frame.height, 44)
          button.tap()
          return
        }
        app.swipeUp(velocity: .fast)
      }
      let frame = try? button.snapshot().frame
      XCTFail("Could not reveal \(label) above the navigation at \(bottom). Last frame \(String(describing: frame))")
    }
    let album = app.buttons["Open The quiet hours"]
    XCTAssertTrue(album.appears(within: 5))
    page("More albums")
    let later = app.buttons["Open The quiet hours · Volume 6"]
    XCTAssertTrue(later.appears(within: 5))
    XCTAssertFalse(album.exists)
    let retained = try visibleFrame(later, timeout: 5)
    later.tap()
    let albumTitle = app.staticTexts["album-heading"]
    XCTAssertTrue(albumTitle.appears(within: 5))
    edgeBack(app, leaving: albumTitle, returningTo: later)
    XCTAssertEqual(try visibleFrame(later, timeout: 5).midY, retained.midY, accuracy: 2)
    XCTAssertFalse(album.exists)
    page("Previous albums")
    XCTAssertTrue(later.waitForNonExistence(timeout: 5))
    _ = try visibleFrame(album, timeout: 5)
    XCTAssertTrue(album.wait(for: \.isHittable, toEqual: true, timeout: 5))
    album.tap()
    XCTAssertTrue(app.staticTexts["album-heading"].appears(within: 5))
    XCTAssertEqual(app.staticTexts["album-heading"].label, "The quiet hours")
  }

  @MainActor func testDashboardLoadingCardGeometry() throws {
    continueAfterFailure = false
    let app = makeApp()
    defer { if app.state != .notRunning { app.terminate() } }
    for large in [false, true] {
      app.launchArguments = heldHomeArguments + (large ? ["--large-text", "--appearance-dark"] : [])
      app.launch()
      XCTAssertTrue(app.buttons["music-discovery"].appears(within: 8))
      XCTAssertFalse(app.buttons["home-heading-recent"].exists)
      let headings = ["music-discovery", "home-heading-favorites", "home-heading-playlists"].map { app.buttons[$0] }
      let before = try headings.map { try visibleFrame($0, timeout: 5) }
      let listening = app.buttons["home-listening"]
      let placeholder = try visibleFrame(listening, timeout: 5)
      XCTAssertFalse(app.buttons["Open The quiet hours"].exists)
      capture(large ? "dashboard-loading-accessibility" : "dashboard-loading", app: app)
      releaseListing(in: app)
      XCTAssertTrue(app.buttons["Open The quiet hours"].appears(within: 8),
        "Held dashboard did not load")
      for (heading, reserved) in zip(headings + [listening], before + [placeholder]) {
        let loaded = heading.frame
        XCTAssertGreaterThanOrEqual(reserved.height + 0.01, 44)
        XCTAssertEqual(loaded.minY, reserved.minY, accuracy: 0.01)
        XCTAssertEqual(loaded.maxY, reserved.maxY, accuracy: 0.01)
        XCTAssertEqual(loaded.minX, reserved.minX, accuracy: 0.01)
        XCTAssertEqual(loaded.maxX, reserved.maxX, accuracy: 0.01)
      }
      let favorites = app.scrollViews["home-rail-favorites"]
      let playlists = app.scrollViews["home-rail-playlists"]
      XCTAssertTrue(favorites.buttons.firstMatch.appears(within: 6))
      XCTAssertTrue(playlists.buttons.firstMatch.appears(within: 6))
      let first = favorites.buttons.firstMatch.frame
      let playlist = playlists.buttons.firstMatch.frame
      XCTAssertEqual(first.minX, before[1].minX, accuracy: 0.5)
      XCTAssertEqual(playlist.minX, before[2].minX, accuracy: 0.5)
      XCTAssertEqual(first.minY, before[1].maxY, accuracy: 0.5)
      XCTAssertEqual(playlist.minY, before[2].maxY, accuracy: 0.5)
      XCTAssertEqual(first.width, playlist.width, accuracy: 0.5)
      let shortCaption = app.buttons["album-caption-fixture-album"]
      let longCaption = app.buttons["album-caption-fixture-album-2"]
      XCTAssertTrue(shortCaption.exists)
      XCTAssertTrue(longCaption.exists)
      XCTAssertEqual(shortCaption.frame.height, longCaption.frame.height, accuracy: 0)
      capture(large ? "dashboard-ready-accessibility" : "dashboard-ready", app: app)
      app.terminate()
    }
  }
}

extension JukeboxUITests {
  @MainActor func testListeningArtistPortraits() throws {
    let app = launchFixture("--listening-sample", "--appearance-dark")
    let artist = app.buttons["Open North Window"].firstMatch
    XCTAssertTrue(app.staticTexts["Artists"].firstMatch.waitForExistence(timeout: 10))
    for _ in 0..<5 {
      if artist.exists && artist.isHittable && artist.frame.maxY < app.frame.maxY { break }
      app.swipeUp()
    }
    XCTAssertTrue(artist.wait(for: \.isHittable, toEqual: true, timeout: 4))
    let ready = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        let slot = artist.frame
        guard let art = app.screenshot().image.cgImage else { return false }
        return [-12, 0, 12].contains { offset in
          let x = slot.minX - app.frame.minX + slot.height / 2 + CGFloat(offset)
          guard let color = try? self.screenColor(art, screen: app.frame, xOffset: x, y: slot.midY) else { return false }
          return (color.max() ?? 0) - (color.min() ?? 0) > 15
        }
      }
    }
    let portrait = XCTNSPredicateExpectation(predicate: ready, object: nil)
    XCTAssertEqual(XCTWaiter.wait(for: [portrait], timeout: 6), .completed,
      "Expected the fixture portrait instead of the neutral person placeholder")
    capture("listening-artists", app: app)
    let modes = app.segmentedControls["listening-artists"]
    modes.buttons["New"].tap()
    XCTAssertTrue(app.staticTexts["listening-first-heard"].waitForExistence(timeout: 5))
    XCTAssertFalse(artist.exists)
    XCTAssertTrue(app.buttons["Open Étienne Marchand"].exists)
    capture("listening-artists-new", app: app)
    modes.buttons["Top"].tap()
    XCTAssertTrue(artist.waitForExistence(timeout: 5))
  }

  @MainActor func testListeningDashboard() throws {
    let app = launchFixture("--listening-sample", "--appearance-dark")
    let mac = app.buttons["Mac"].firstMatch
    XCTAssertTrue(mac.appears(within: 10))
    XCTAssertTrue(app.buttons["Previous week"].exists)
    capture("listening-week", app: app)
    XCTAssertTrue(app.buttons["This \(localDevice)"].firstMatch.exists)
    XCTAssertTrue(app.staticTexts["Rankings from this \(localDevice)"].appears(within: 5))
    app.buttons["listening-period"].tap()
    app.buttons["Month"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Previous month"].appears(within: 5))
    let headline = app.staticTexts["listening-total"].firstMatch
    let total = headline.label
    XCTAssertFalse(total.isEmpty)
    capture("listening-month", app: app)
    app.buttons["listening-recap"].tap()
    let peak = app.buttons["listening-peak"]
    XCTAssertTrue(peak.waitForExistence(timeout: 5))
    peak.tap()
    XCTAssertTrue(app.staticTexts["listening-bucket"].firstMatch.appears(within: 4))
    capture("listening-day", app: app)
    app.buttons["listening-overview"].tap()
    XCTAssertEqual(headline.label, total)
    mac.tap()
    XCTAssertTrue(mac.isSelected)
    let source = app.buttons["listening-scope"]
    XCTAssertEqual(source.label, "Listening source")
    XCTAssertEqual(source.value as? String, "Mac")
    XCTAssertGreaterThanOrEqual(source.frame.width + 0.01, 44)
    XCTAssertFalse(app.staticTexts["On this \(localDevice)"].exists)
    XCTAssertTrue(app.staticTexts["Top days"].firstMatch.appears(within: 4))
    capture("listening-mac", app: app)
    mac.tap()
    XCTAssertFalse(mac.isSelected)
    XCTAssertEqual(headline.label, total)
    app.buttons["listening-recap"].tap()
    let close = app.buttons["listening-recap-close"]
    XCTAssertTrue(close.appears(within: 5))
    capture("listening-recap", app: app)
    close.tap()
    app.buttons["listening-sources"].tap()
    XCTAssertTrue(app.buttons["listening-sync"].waitForExistence(timeout: 5))
    capture("listening-sources", app: app)
    app.buttons["listening-sync"].tap()
    let sharing = app.switches["listening-share"].firstMatch
    XCTAssertTrue(sharing.appears(within: 4))
    XCTAssertEqual(sharing.value as? String, "0")
    capture("listening-sync", app: app)
    backToDrawerRow("listening-sync", in: app)
    tapControl(app.buttons["listening-sources-close"])
    app.buttons["listening-period"].tap()
    app.buttons["Year"].firstMatch.tap()
    XCTAssertTrue(app.buttons["Previous year"].appears(within: 4))
    capture("listening-year", app: app)
  }

  @MainActor func testListeningHomeSummaryMatchesTheWeekAcrossDevices() {
    continueAfterFailure = false
    let app = launchFixture("--listening-sample", "--listening-home", "--appearance-dark")
    let card = app.buttons["home-listening"]
    XCTAssertTrue(card.appears(within: 10))
    XCTAssertTrue(app.staticTexts["mini-title"].appears(within: 8))
    revealInBrowse(card, app: app)
    XCTAssertTrue(card.isHittable)
    capture("listening-home-paired", app: app)
    let detail = card.value as? String
    card.tap()
    XCTAssertTrue(app.buttons["Mac"].firstMatch.appears(within: 6))
    let headline = app.staticTexts["listening-total"].firstMatch
    XCTAssertEqual(detail, headline.label + " this week")
    capture("listening-week-paired", app: app)
  }

  @MainActor func testListeningScrub() {
    let app = launchFixture("--listening-sample", "--appearance-dark")
    XCTAssertTrue(app.buttons["Mac"].firstMatch.appears(within: 10))
    let next = app.buttons["Next week"]
    XCTAssertFalse(next.isEnabled)
    let headline = app.staticTexts["listening-total"].firstMatch
    let origin = app.coordinate(withNormalizedOffset: .zero)
    let y = app.buttons["listening-recap"].frame.minY - app.frame.minY - 80
    let start = origin.withOffset(CGVector(dx: app.frame.width * 0.21, dy: y))
    let end = origin.withOffset(CGVector(dx: app.frame.width * 0.65, dy: y))
    start.press(forDuration: 0.1, thenDragTo: end)
    XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 5))
    let total = headline.label
    let day = app.staticTexts["listening-bucket"].firstMatch
    XCTAssertFalse(day.exists)
    start.tap()
    XCTAssertTrue(day.appears(within: 5))
    let initial = day.label
    XCTAssertNotEqual(headline.label, total)
    start.press(forDuration: 0.15, thenDragTo: end)
    XCTAssertNotEqual(day.label, initial)
    capture("listening-scrub", app: app)
    let value = day.label
    let amount = headline.label
    let previousDay = app.buttons["listening-previous-bucket"]
    let nextDay = app.buttons["listening-next-bucket"]
    for control in [previousDay, nextDay] {
      XCTAssertTrue(control.isHittable)
      XCTAssertGreaterThanOrEqual(control.frame.height + 1e-9, 44)
      XCTAssertGreaterThanOrEqual(control.frame.width + 1e-9, 44)
    }
    previousDay.tap()
    XCTAssertNotEqual(day.label, value)
    nextDay.tap()
    XCTAssertEqual(day.label, value)
    XCTAssertEqual(headline.label, amount)
    end.press(forDuration: 0.15, thenDragTo: start)
    XCTAssertNotEqual(day.label, value)
    XCTAssertTrue(next.isEnabled)
    for _ in 0..<6 where previousDay.isEnabled { previousDay.tap() }
    XCTAssertFalse(previousDay.isEnabled)
    XCTAssertTrue(nextDay.isEnabled)
    app.buttons["listening-overview"].tap()
    XCTAssertFalse(day.exists)
    XCTAssertEqual(headline.label, total)
    end.press(forDuration: 0.1, thenDragTo: start)
    XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: false, timeout: 5))
  }

  @MainActor func testListeningLargeText() {
    let app = launchFixture("--listening-sample", "--appearance-light", "--large-text")
    XCTAssertTrue(app.buttons["listening-period"].appears(within: 10))
    let sources = app.buttons["listening-sources"]
    XCTAssertTrue(sources.appears(within: 10))
    capture("listening-large", app: app)
    sources.tap()
    XCTAssertTrue(app.buttons["listening-sync"].waitForExistence(timeout: 5))
    capture("listening-large-sources", app: app)
    app.buttons["listening-sources-close"].tap()
    app.swipeUp()
    capture("listening-large-artists", app: app)
  }
}
