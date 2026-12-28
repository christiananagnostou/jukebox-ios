import Network
import UIKit
import XCTest

extension JukeboxUITests {
  @MainActor func openDownloadFixtureAlbum(in app: XCUIApplication) {
    let shelf = app.scrollViews["home-rail-discover"]
    let album = shelf.buttons["Open The quiet hours"].firstMatch
    guard album.appears(within: 30) else {
      return XCTFail("Download fixture album missing on Home. Discover shelf present: \(shelf.exists)")
    }
    revealInBrowse(album, app: app)
    album.tap()
  }

  @MainActor func testOfflineDownloadsSurviveRelaunchAndPlayRepeatedSongs() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--download-library")
    func tap(_ id: String) { tapControl(app.buttons[id].firstMatch, id) }
    openDownloadFixtureAlbum(in: app)
    tap("album-actions")
    XCTAssertTrue(app.buttons["Download album"].waitForExistence(timeout: 4))
    capture("album-download", app: app, screen: true)
    tap("Download album")
    tap("song-actions-fixture-track-0")
    tap("Download for offline")
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 5))
    library.tap()
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: true, timeout: 5))
    let categories = app.descendants(matching: .any).matching(identifier: "music-category-tabs").firstMatch
    XCTAssertTrue(categories.buttons["music-category-Albums"].wait(for: \.isSelected, toEqual: true, timeout: 5))
    selectLibraryTab(categories.buttons["music-category-Playlists"], in: app, strip: "music-category-tabs")
    let playlist = app.descendants(matching: .any)["playlist-fixture-playlist-morning"].firstMatch
    XCTAssertTrue(playlist.waitForExistence(timeout: 6))
    playlist.tap()
    XCTAssertTrue(app.buttons["playlist-track-3"].waitForExistence(timeout: 6))
    tap("playlist-actions")
    tap("Download playlist")
    app.navigationBars["Morning rotation"].buttons.element(boundBy: 0).tap()
    tap("music-downloads")
    let saved = app.staticTexts.matching(
      NSPredicate(format: "label BEGINSWITH %@", "4 songs on this device")).firstMatch
    XCTAssertTrue(saved.waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["download-group-fixture-playlist-morning"].exists)
    XCTAssertTrue(app.buttons["download-group-fixture-album"].exists)
    XCTAssertTrue(app.buttons["download-group-fixture-track-0"].exists)
    capture("downloads-library", app: app, screen: true)
    app.terminate()
    app.launchArguments.append("--disconnected")
    app.launch()
    XCTAssertTrue(app.buttons["Reconnect"].waitForExistence(timeout: 8))
    XCTAssertTrue(saved.waitForExistence(timeout: 4))
    capture("downloads-offline", app: app, screen: true)
    tap("download-group-fixture-playlist-morning")
    let third = app.buttons["download-track-3"]
    XCTAssertTrue(third.waitForExistence(timeout: 4))
    XCTAssertEqual(app.buttons["download-track-1"].label, third.label)
    capture("downloads-track-list", app: app, screen: true)
    tap("download-track-2")
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    XCTAssertTrue((mini.value as? String)?.hasPrefix("A place to return,") == true)
    mini.tap()
    let elapsed = app.staticTexts["player-elapsed"]
    XCTAssertTrue(elapsed.waitForExistence(timeout: 4))
    let start = elapsed.label
    let advanced = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "label != %@ AND label != %@", start, "0:00"),
      object: elapsed)
    XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 6), .completed)
    tap("player-next")
    XCTAssertTrue(app.staticTexts["First light"].firstMatch.waitForExistence(timeout: 5))
    tap("player-toggle")
    XCTAssertTrue(app.buttons["player-toggle"].firstMatch.wait(for: \.label, toEqual: "Play", timeout: 5))
    let slider = app.sliders["Playback position"]
    slider.adjust(toNormalizedSliderPosition: 0.5)
    let midpoint = NSPredicate(format: "label IN %@", ["0:08", "0:09", "0:10"])
    XCTAssertTrue(
      midpoint.evaluate(with: elapsed) || XCTWaiter.wait(
        for: [XCTNSPredicateExpectation(predicate: midpoint, object: elapsed)], timeout: 5) == .completed,
      "After seeking a paused download, the clock showed \(elapsed.label)")
    capture("downloads-now-playing", app: app, screen: true)
    XCUIDevice.shared.press(.home)
    app.terminate()
    app.launch()
    tap("Open now playing")
    XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
    XCTAssertTrue(midpoint.evaluate(with: elapsed), elapsed.label)
    let queue = openFullQueue(app)
    let copies = queue.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First light"))
    XCTAssertEqual(copies.count, 2)
    XCTAssertEqual(copies.element(boundBy: 0).value as? String, "Queued")
    XCTAssertEqual(copies.element(boundBy: 1).value as? String, "Paused")
  }

  @MainActor func testBrowsePlaylistsAndPlayARepeatedSongOrAnotherList() throws {
    let app = launchPlaybackFixture()
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Playlists"].tap()
    let morning = app.descendants(matching: .any)["playlist-fixture-playlist-morning"].firstMatch
    XCTAssertTrue(morning.waitForExistence(timeout: 5))
    morning.tap()
    let first = app.buttons["playlist-track-1"]
    let third = app.buttons["playlist-track-3"]
    XCTAssertTrue(third.waitForExistence(timeout: 5))
    XCTAssertTrue(third.isHittable)
    XCTAssertEqual(first.label, third.label)
    XCTAssertTrue((third.value as? String)?.hasPrefix("Track 3 of 3") == true)
    let mini = app.buttons["Open now playing"]
    let toggle = app.buttons["mini-toggle"]
    third.tap()
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    XCTAssertEqual(toggle.label, "Pause")
    toggle.tap()
    XCTAssertEqual(toggle.label, "Play")
    XCTAssertTrue(mini.waitForExistence(timeout: 5))
    XCTAssertTrue((mini.value as? String)?.hasPrefix("First light,") == true)
    mini.tap()
    let queue = openFullQueue(app)
    let copies = queue.buttons.matching(NSPredicate(format: "label CONTAINS %@", "First light"))
    XCTAssertTrue(copies.element(boundBy: 1).waitForExistence(timeout: 5))
    XCTAssertEqual(copies.count, 2)
    XCTAssertEqual(copies.element(boundBy: 0).value as? String, "Queued")
    XCTAssertEqual(copies.element(boundBy: 1).value as? String, "Paused")
    closePlayerQueue(app)
    toggle.tap()
    XCTAssertEqual(toggle.label, "Pause")
    app.navigationBars["Morning rotation"].buttons.element(boundBy: 0).tap()
    XCTAssertTrue(app.buttons["music-category-Playlists"].isSelected)
    let evening = app.descendants(matching: .any)["playlist-fixture-playlist-evening"].firstMatch
    XCTAssertTrue(evening.waitForExistence(timeout: 5))
    evening.tap()
    let play = app.buttons["playlist-play"]
    XCTAssertTrue(play.waitForExistence(timeout: 5))
    XCTAssertEqual(play.label, "Play playlist")
    play.tap()
    let playing = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value BEGINSWITH %@", "A place to return,"), object: mini)
    XCTAssertEqual(XCTWaiter.wait(for: [playing], timeout: 5), .completed)
    XCTAssertEqual(toggle.label, "Pause")
  }

  @MainActor func testPlaylistDetailGlassAndLongList() throws {
    try verifyLongPlaylist(dark: false)
  }

  @MainActor func testPlaylistDetailGlassAndLongListInDarkAppearance() throws {
    try verifyLongPlaylist(dark: true)
  }

  @MainActor private func verifyLongPlaylist(dark: Bool) throws {
    let app = launchPlaybackFixture(longAlbum: true, dark: dark)
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Playlists"].tap()
    let card = app.buttons["playlist-fixture-playlist-long"]
    XCTAssertTrue(card.waitForExistence(timeout: 7))
    card.tap()
    let list = app.descendants(matching: .any)["playlist-detail-songs"].firstMatch
    let row = app.buttons["playlist-track-1"]
    XCTAssertTrue(row.waitForExistence(timeout: 6))
    XCTAssertTrue(
      (row.value as? String)?.hasPrefix("Track 1 of 7790") == true
        || (row.value as? String)?.hasPrefix("Track 1 of 7,790") == true)
    let screen = app.frame
    let viewport = list.frame
    XCTAssertEqual(viewport.minY, screen.minY, accuracy: 1)
    XCTAssertEqual(viewport.maxY, screen.maxY, accuracy: 1)
    let y = app.navigationBars.firstMatch.frame.maxY + 28
    let songY = row.frame.midY
    let deadline = Date().addingTimeInterval(5)
    var hero: [Int]
    var canvas: [Int]
    repeat {
      let image = try XCTUnwrap(app.screenshot().image.cgImage)
      hero = try screenColor(image, screen: screen, y: y)
      canvas = try screenColor(image, screen: screen, y: songY)
    } while hero[2] - hero[0] < 5 && Date() < deadline
    capture(dark ? "playlist-gradient-dark" : "playlist-gradient", app: app)
    let colors = "Playlist header \(hero), song canvas \(canvas)"
    XCTAssertGreaterThanOrEqual(hero[2] - hero[0], 5, colors)
    XCTAssertLessThanOrEqual(canvas.max()! - canvas.min()!, 3, colors)
    if dark {
      XCTAssertLessThan(canvas[0], 128, colors)
    } else {
      XCTAssertGreaterThan(canvas[0], 128, colors)
    }
    let difference = zip(hero, canvas).map { abs($0 - $1) }.max()!
    XCTAssertGreaterThanOrEqual(difference, 10, colors)
    row.tap()
    let toggle = app.buttons["mini-toggle"]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5))
    if toggle.label == "Pause" { toggle.tap() }
    let mini = app.buttons["Open now playing"]
    XCTAssertTrue(mini.exists)
    var top = false
    var bottom = false
    for _ in 0..<12 {
      let upper = app.navigationBars.firstMatch.frame.maxY
      let lower = mini.frame.minY
      let visible = try browseRows(list).filter { $0.id.hasPrefix("playlist-track-") }
      top = top || visible.contains { $0.frame.minY < upper - 1 && $0.frame.maxY > upper + 1 }
      bottom = bottom || visible.contains { $0.frame.minY < lower - 1 && $0.frame.maxY > lower + 1 }
      if top && bottom { break }
      dragBrowsePage(app, points: -113)
    }
    XCTAssertTrue(top)
    XCTAssertTrue(bottom)
    XCTAssertEqual(toggle.label, "Play")
    XCTContext.runActivity(
      named: "\(colors), viewport=\(viewport.minY),\(viewport.maxY)"
    ) { _ in }
  }
  @MainActor func testPlaylistLoadingReservesTheSongRowsAndCachedReturnIsPlayable() throws {
    continueAfterFailure = false
    let app = makeApp()
    app.launchArguments = heldLibraryArguments
    app.launch()
    defer { app.terminate() }
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Playlists"].tap()
    let playlist = app.buttons["playlist-fixture-playlist-morning"]
    XCTAssertTrue(playlist.waitForExistence(timeout: 12))
    playlist.tap()
    let loading = app.descendants(matching: .any)["playlist-detail-loading"].firstMatch
    let reserved = try visibleFrame(loading, timeout: 8)
    let menu = app.buttons["playlist-actions"]
    let menuFrame = menu.frame
    capture("playlist-songs-loading", app: app)
    XCTAssertTrue(menu.isHittable)
    releaseListing(in: app)
    let first = app.buttons["playlist-track-1"]
    let repeatRow = app.buttons["playlist-track-3"]
    XCTAssertTrue(repeatRow.waitForExistence(timeout: 10))
    XCTAssertEqual(first.label, repeatRow.label)
    XCTAssertEqual(first.frame.minY, reserved.minY, accuracy: 2)
    XCTAssertEqual(repeatRow.frame.maxY, reserved.maxY, accuracy: 2)
    XCTAssertEqual(menu.frame, menuFrame)
    capture("playlist-songs-ready", app: app)
    app.navigationBars.buttons.element(boundBy: 0).tap()
    playlist.tap()
    XCTAssertFalse(loading.exists)
    XCTAssertTrue(repeatRow.isHittable)
    repeatRow.tap()
    XCTAssertTrue(app.buttons["mini-toggle"].waitForExistence(timeout: 8))
  }

  @MainActor func testReadOnlyPlaylistOpensEditableCopyWithOriginalOrderAndRepeats() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--read-only-mix")
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.waitForExistence(timeout: 8))
    library.tap()
    app.buttons["music-category-Playlists"].tap()
    let list = app.buttons["playlist-fixture-playlist-morning"]
    XCTAssertTrue(list.waitForExistence(timeout: 6))
    list.tap()
    let heading = app.staticTexts["playlist-heading"]
    let actions = app.buttons["playlist-actions"]
    let rows = (1...3).map { app.buttons["playlist-track-" + String($0)] }
    XCTAssertTrue(rows[2].waitForExistence(timeout: 6))
    let original = rows.map(\.label)
    XCTAssertEqual(original[0], original[2])
    XCTAssertNotEqual(original[0], original[1])
    actions.tap()
    app.buttons["Make an editable copy"].tap()
    let name = app.textFields["playlist-name"]
    XCTAssertTrue(name.waitForExistence(timeout: 5))
    XCTAssertEqual(name.value as? String, "Morning rotation (Editable copy)")
    let cancel = app.buttons["Cancel"]
    let create = app.buttons["playlist-create-save"]
    XCTAssertEqual(create.label, "Create copy")
    for button in [cancel, create] {
      XCTAssertTrue(button.isHittable)
      XCTAssertLessThanOrEqual(button.frame.width, button.frame.height + 8)
    }
    capture("playlist-copy-toolbar", app: app)
    cancel.tap()
    XCTAssertTrue(actions.waitForExistence(timeout: 5))
    actions.tap()
    app.buttons["Edit playlist"].tap()
    let copy = app.buttons["playlist-readonly-copy"]
    XCTAssertTrue(copy.waitForExistence(timeout: 5))
    copy.tap()
    create.tap()
    XCTAssertTrue(
      heading.wait(for: \.label, toEqual: "Morning rotation (Editable copy)", timeout: 10))
    XCTAssertTrue(rows[2].waitForExistence(timeout: 5))
    XCTAssertEqual(rows.map(\.label), original)
    actions.tap()
    app.buttons["Edit playlist"].tap()
    let sharing = app.buttons["playlist-sharing"]
    XCTAssertTrue(sharing.waitForExistence(timeout: 5))
    sharing.tap()
    let visibility = app.switches["playlist-public"].firstMatch
    XCTAssertTrue(visibility.waitForExistence(timeout: 5))
    XCTAssertEqual(visibility.value as? String, "0")
    app.navigationBars["Sharing"].buttons["BackButton"].tap()
    app.buttons["playlist-edit-order"].tap()
    let orderBar = app.navigationBars["Song order"]
    let edit = orderBar.buttons["Edit"]
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    edit.tap()
    let done = orderBar.buttons["Done"]
    XCTAssertTrue(done.waitForExistence(timeout: 5))
    done.tap()
    XCTAssertTrue(edit.waitForExistence(timeout: 5))
    app.buttons["playlist-entry-3"].tap()
    app.buttons["Move up"].firstMatch.tap()
    orderBar.buttons["BackButton"].tap()
    app.buttons["playlist-editor-done"].tap()
    XCTAssertTrue(rows[2].waitForExistence(timeout: 5))
    XCTAssertTrue(rows[1].wait(for: \.label, toEqual: original[2], timeout: 5))
    XCTAssertEqual(rows.map(\.label), [original[0], original[2], original[1]])
    app.navigationBars["Morning rotation (Editable copy)"].buttons["BackButton"].tap()
    XCTAssertTrue(heading.wait(for: \.label, toEqual: "Morning rotation", timeout: 5))
    XCTAssertEqual(rows.map(\.label), original)
  }

  @MainActor func testPlaylistCreateAddRenameAndDelete() throws {
    continueAfterFailure = false
    let app = launchFixture(transportArgument, "--retry-song-page")
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Playlists"].tap()
    app.buttons["playlist-create"].tap()
    let name = app.textFields["playlist-name"]
    XCTAssertTrue(name.waitForExistence(timeout: 4))
    name.tap()
    name.typeText("Road mix")
    app.buttons["playlist-create-save"].tap()
    let actions = app.buttons["playlist-actions"]
    let edit = app.buttons["Edit playlist"]
    XCTAssertTrue(actions.waitForExistence(timeout: 6))
    XCTAssertEqual(app.staticTexts["playlist-heading"].label, "Road mix")
    actions.tap()
    edit.tap()
    let add = app.buttons["playlist-add-songs"]
    XCTAssertTrue(add.waitForExistence(timeout: 6))
    add.tap()
    let song = app.buttons.matching(
      NSPredicate(format: "identifier BEGINSWITH %@", "playlist-add-fixture")
    ).firstMatch
    XCTAssertTrue(song.waitForExistence(timeout: 6))
    for value in ["Added 1", "Added 2"] {
      song.tap()
      let saved = XCTNSPredicateExpectation(
        predicate: NSPredicate(format: "value == %@ AND enabled == true", value), object: song)
      XCTAssertEqual(XCTWaiter.wait(for: [saved], timeout: 6), .completed)
    }
    let search = app.searchFields["Search this library"]
    for label in ["More songs", "Retry"] {
      let button = app.buttons[label]
      for _ in 0..<9 {
        if button.isHittable, button.frame.maxY < search.frame.minY { break }
        app.swipeUp()
      }
      XCTAssertLessThan(button.frame.maxY, search.frame.minY, label)
      tapControl(button)
    }
    XCTAssertTrue(app.buttons["playlist-add-fixture-album-10-track-0"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["playlist-add-fixture-album-9-track-3"].exists)
    app.navigationBars.buttons["Back"].firstMatch.tap()
    name.tap()
    name.typeText(" two")
    app.buttons["Save name"].tap()
    app.buttons["playlist-editor-done"].tap()
    XCTAssertTrue(app.buttons["playlist-track-1"].waitForExistence(timeout: 5))
    XCTAssertEqual(app.buttons["playlist-track-1"].label, app.buttons["playlist-track-2"].label)
    XCTAssertEqual(app.staticTexts["playlist-heading"].label, "Road mix two")
    actions.tap()
    edit.tap()
    app.buttons["playlist-edit-order"].tap()
    app.buttons["playlist-entry-2"].tap()
    app.buttons["Remove song"].firstMatch.tap()
    let removal = app.sheets["Remove this copy from the playlist?"]
      .buttons["Remove song"].firstMatch
    XCTAssertTrue(removal.waitForExistence(timeout: 5))
    removal.tap()
    XCTAssertTrue(app.buttons["playlist-entry-1"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["playlist-entry-2"].waitForNonExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    let delete = app.buttons["Delete playlist"].firstMatch
    XCTAssertTrue(delete.waitForExistence(timeout: 5))
    if !delete.isHittable { app.swipeUp() }
    delete.tap()
    let confirm = app.sheets["Delete “Road mix two”?"].buttons["playlist-confirm-delete"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5))
    confirm.tap()
    XCTAssertTrue(app.buttons["playlist-create"].waitForExistence(timeout: 5))
    XCTAssertEqual(
      app.buttons.matching(NSPredicate(format: "label == %@", "Road mix two")).count, 0)
  }

  @MainActor func testPlaylistCoverSharingAndRepeatedEntryEdit() throws {
    let app = launchPlaybackFixture()
    app.browseTabButtons["Library"].tap()
    app.buttons["music-category-Playlists"].tap()
    let card = app.buttons["playlist-fixture-playlist-morning"]
    XCTAssertTrue(card.waitForExistence(timeout: 5))
    card.tap()
    app.buttons["playlist-actions"].tap()
    app.buttons["Edit playlist"].tap()
    let cover = app.buttons["playlist-track-cover"]
    XCTAssertTrue(cover.waitForExistence(timeout: 5))
    XCTAssertTrue(app.buttons["playlist-choose-cover"].exists)
    let removeCover = app.buttons["Remove cover"].firstMatch
    removeCover.tap()
    let removeConfirmation = app.sheets["Remove the playlist cover?"]
      .buttons["playlist-confirm-remove-cover"].firstMatch
    XCTAssertTrue(removeConfirmation.waitForExistence(timeout: 5))
    removeConfirmation.tap()
    XCTAssertTrue(removeCover.waitForNonExistence(timeout: 6))
    cover.tap()
    XCTAssertTrue(removeCover.waitForExistence(timeout: 6))
    let sharing = app.buttons["playlist-sharing"]
    XCTAssertTrue(sharing.waitForExistence(timeout: 5))
    sharing.tap()
    let access = app.switches["playlist-public"].firstMatch
    XCTAssertTrue(access.waitForExistence(timeout: 5))
    XCTAssertEqual(access.value as? String, "0")
    let control = access.switches.firstMatch
    (control.exists ? control : access).tap()
    let enabled = XCTNSPredicateExpectation(
      predicate: NSPredicate(format: "value == '1'"), object: access)
    XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
    let person = app.buttons["playlist-person-fixture-listener"].firstMatch
    person.tap()
    app.buttons["Can edit"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    sharing.tap()
    XCTAssertTrue(person.waitForExistence(timeout: 5))
    XCTAssertEqual(access.value as? String, "1")
    XCTAssertTrue(
      app.descendants(matching: .any).matching(
        NSPredicate(format: "label CONTAINS %@ OR value == %@", "Can edit", "Can edit")
      ).firstMatch.waitForExistence(timeout: 5))
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.buttons["playlist-edit-order"].tap()
    let entry = app.buttons["playlist-entry-3"]
    XCTAssertTrue(entry.waitForExistence(timeout: 5))
    entry.tap()
    app.buttons["Move up"].firstMatch.tap()
    app.navigationBars.buttons["Back"].firstMatch.tap()
    app.buttons["playlist-editor-done"].tap()
    XCTAssertEqual(app.buttons["playlist-track-1"].label, app.buttons["playlist-track-2"].label)
    XCTAssertNotEqual(app.buttons["playlist-track-1"].label, app.buttons["playlist-track-3"].label)
  }
}

@MainActor private final class DownloadOrigin {
  let listening = XCTestExpectation(description: "Listening on loopback")
  let requested = XCTestExpectation(description: "First request arrived")
  let delivered = XCTestExpectation(description: "All four files delivered")
  private let listener: NWListener
  private var held: [NWConnection] = []
  private var released = false
  private let tracks = Set((0..<4).map { "/fixture-track-\($0)" })
  private var requests = Set<String>()
  var port: UInt16? { listener.port?.rawValue }

  init() throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    parameters.requiredInterfaceType = .loopback
    listener = try NWListener(using: parameters)
    delivered.expectedFulfillmentCount = tracks.count
    listener.stateUpdateHandler = { [weak self] state in
      if case .ready = state { Task { @MainActor in self?.listening.fulfill() } }
    }
    listener.newConnectionHandler = { [weak self] connection in
      Task { @MainActor in
        guard let self else { connection.cancel(); return }
        connection.start(queue: .main)
        self.receive(connection)
      }
    }
    listener.start(queue: .main)
  }

  func release() {
    released = true
    for connection in held { send(connection) }
    held = []
  }

  func stop() {
    listener.cancel()
    for connection in held { connection.cancel() }
  }

  private func receive(_ connection: NWConnection, prefix: Data = Data()) {
    let limit = 8192
    connection.receive(minimumIncompleteLength: 1, maximumLength: limit - prefix.count) {
      [weak self] data, _, complete, error in
      Task { @MainActor in
        guard let self else { connection.cancel(); return }
        guard error == nil, let data, !data.isEmpty else {
          connection.cancel()
          XCTFail("Incomplete download request")
          return
        }
        let bytes = prefix + data
        if let end = bytes.range(of: Data("\r\n\r\n".utf8)) {
          self.validate(connection, header: String(decoding: bytes[..<end.lowerBound], as: UTF8.self))
        } else if complete || bytes.count >= limit {
          connection.cancel()
          XCTFail("Incomplete or oversized download headers")
        } else {
          self.receive(connection, prefix: bytes)
        }
      }
    }
  }

  private func validate(_ connection: NWConnection, header: String) {
    let lines = header.components(separatedBy: "\r\n")
    guard let request = lines.first?.split(separator: " "), request.count == 3,
      request[0] == "GET", request[2].hasPrefix("HTTP/1."),
      !header.lowercased().contains("authorization:"),
      tracks.contains(String(request[1])), requests.insert(String(request[1])).inserted
    else {
      connection.cancel()
      XCTFail("Expected one request per invented track without credentials")
      return
    }
    if requests.count == 1 { requested.fulfill() }
    if released { send(connection) } else { held.append(connection) }
  }

  private func send(_ connection: NWConnection) {
    let length = 32000
    var audio = Data("RIFF".utf8)
    func append(_ value: Int, bytes: Int) {
      var word = UInt32(value).littleEndian
      withUnsafeBytes(of: &word) { audio.append(contentsOf: $0.prefix(bytes)) }
    }
    append(36 + length, bytes: 4)
    audio.append(Data("WAVEfmt ".utf8))
    append(16, bytes: 4)
    for value in [1, 1] { append(value, bytes: 2) }
    for value in [8000, 16000] { append(value, bytes: 4) }
    for value in [2, 16] { append(value, bytes: 2) }
    audio.append(Data("data".utf8))
    append(length, bytes: 4)
    audio.append(Data(count: length))
    let header =
      "HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nContent-Length: \(audio.count)\r\nConnection: close\r\n\r\n"
    connection.send(
      content: Data(header.utf8) + audio,
      completion: .contentProcessed { [weak self] error in
        connection.cancel()
        if error == nil { Task { @MainActor in self?.delivered.fulfill() } }
      })
  }
}

extension JukeboxUITests {
  @MainActor func testAlbumDownloadsWhileAppIsInBackground() throws {
    continueAfterFailure = false
    let origin = try DownloadOrigin()
    defer { origin.stop() }
    wait(for: [origin.listening], timeout: 5)
    let app = makeApp()
    app.launchArguments = [
      "--fixture", "--muted", transportArgument, "--download-library",
    ]
    app.launchEnvironment["JUKEBOX_DOWNLOAD_PORT"] = String(try XCTUnwrap(origin.port))
    app.launch()
    defer { app.terminate() }
    openDownloadFixtureAlbum(in: app)
    for label in ["album-actions", "Download album"] {
      tapControl(app.buttons[label].firstMatch, label)
    }
    wait(for: [origin.requested], timeout: 30)
    XCUIDevice.shared.press(.home)
    let background = NSPredicate { _, _ in
      MainActor.assumeIsolated {
        let state = app.state
        return state == .runningBackground || state == .runningBackgroundSuspended
      }
    }
    if !background.evaluate(with: nil) {
      let transition = XCTNSPredicateExpectation(predicate: background, object: nil)
      guard XCTWaiter.wait(for: [transition], timeout: 15) == .completed else {
        return XCTFail("App did not enter the background after Home. State: \(app.state)")
      }
    }
    origin.release()
    wait(for: [origin.delivered], timeout: 50)
    XCTAssertTrue(background.evaluate(with: nil), "App left the background during delivery. State: \(app.state)")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    let library = app.browseTabButtons["Library"]
    XCTAssertTrue(library.wait(for: \.isHittable, toEqual: true, timeout: 8))
    library.tap()
    XCTAssertTrue(library.wait(for: \.isSelected, toEqual: true, timeout: 8))
    let downloads = app.buttons["music-downloads"]
    XCTAssertTrue(downloads.wait(for: \.isHittable, toEqual: true, timeout: 8))
    downloads.tap()
    XCTAssertTrue(
      app.staticTexts.matching(
        NSPredicate(format: "label BEGINSWITH %@", "4 songs on this device")
      ).firstMatch
        .waitForExistence(timeout: 12))
  }
}
