#if STOCK_JELLYFIN_TEST && os(macOS)
  import AVFoundation
  import CoreGraphics
  import ImageIO
  import Synchronization
  import XCTest

  @testable import JukeboxCore

  @MainActor
  final class StockJellyfinTests: XCTestCase {
    private func signedIn() async throws -> (client: JellyfinClient, token: String) {
      let environment = ProcessInfo.processInfo.environment
      let port = try XCTUnwrap(environment["JUKEBOX_FIXTURE_PORT"].flatMap(UInt16.init))
      let password = try XCTUnwrap(environment["JUKEBOX_FIXTURE_PASSWORD"])
      let server = try ServerAddress("http://127.0.0.1:\(port)")
      let first = JellyfinAuthentication(server: server, deviceID: UUID().uuidString)
      let (owner, token) = try await first.password(username: "Listener", password: password)
      XCTAssertEqual(owner.username, "Listener")
      let version = try XCTUnwrap(owner.serverInfo?.version)
      XCTAssertTrue(ServerCompatibility.accepts(version, families: ["12.4"]))
      return (try JellyfinClient(connection: owner, token: token, deviceID: first.deviceID), token)
    }

    private func libraryID(_ client: JellyfinClient) async throws -> String {
      let roots = try await client.musicLibraries()
      return try XCTUnwrap(roots.first { $0.title == "Fixture Music" }).id
    }

    func testPasswordSignIn() async throws {
      let (client, _) = try await signedIn()
      _ = try await libraryID(client)
    }

    func testSameUserProofThroughAuthenticatedJellyfinSession() async throws {
      let (phone, _) = try await signedIn()
      let (mac, _) = try await signedIn()
      let account = try await phone.transferIdentity()
      let challenge = String(repeating: "a", count: 64)
      let binding = String(repeating: "b", count: 32)
      let proof = try await phone.pairingChallenge(account: account, binding: binding) { session in
        let sessions = try await mac.request("Sessions", query: [.init(name: "DeviceId", value: phone.deviceID)])
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: sessions) as? [[String: Any]])
        guard rows.contains(where: {
          playlistTrackKey($0["Id"] as? String ?? "") == session
            && playlistTrackKey($0["UserId"] as? String ?? "") == playlistTrackKey(account.userId)
        }) else { throw ClientError.invalidResponse }
        _ = try await mac.request("Sessions/\(session)/Command", body: [
          "Name": "DisplayMessage", "Arguments": ["JukeboxInvite": binding, "JukeboxPair": challenge]
        ])
      }
      XCTAssertEqual(proof.nonce, challenge)
      try await phone.verifyIdentity()
    }

    func testQuickConnectSignInAndApproval() async throws {
      let (approver, token) = try await signedIn()
      let owner = await approver.connection
      let second = JellyfinAuthentication(server: owner.server, deviceID: UUID().uuidString)
      let enabled = try await second.signInCodeAvailability()
      XCTAssertEqual(enabled, true)
      let codes = AsyncStream<QuickConnectCode>.makeStream()
      defer { codes.continuation.finish() }
      async let approval: Void = {
        for await code in codes.stream {
          try await approver.authorizeQuickConnect(code, isCurrent: { true })
          return
        }
        throw QuickConnectError.unconfirmed
      }()
      let (connection, secondToken) = try await second.quickConnect(
        pollInterval: .milliseconds(300), lifetime: .seconds(25)
      ) { codes.continuation.yield($0) }
      try await approval
      XCTAssertEqual(connection.userID, owner.userID)
      XCTAssertFalse(secondToken == token)
      let client = try JellyfinClient(
        connection: connection, token: secondToken, deviceID: second.deviceID)
      _ = try await libraryID(client)
    }

    func testDiscoveryUsesTheReturnedTrackHistoryAndOpensTheCorrectAlbum() async throws {
      let (client, _) = try await signedIn()
      let library = try await libraryID(client)
      let songs = try await client.catalog(CatalogQuery(library: library, category: .songs))
      let first = try XCTUnwrap(songs.first { $0.title == "First" })
      let userID = await client.connection.userID
      for _ in 0..<2 {
        _ = try await client.request("UserPlayedItems/" + first.id, query: [
          .init(name: "UserId", value: userID),
          .init(name: "DatePlayed", value: "20260201000000"),
        ], method: "POST")
      }
      let discovery = try await MusicDiscovery.load(
        from: client, library: library, history: ListeningHistory(), recentAlbums: [],
        now: try XCTUnwrap(mediaDate("2026-12-01T12:00:00Z")), isCurrent: { true })
      XCTAssertTrue(discovery.onRepeat.contains { $0.id == first.id })
      XCTAssertEqual(Set(discovery.daily.map(\.id)), Set(songs.map(\.id)))
      XCTAssertTrue(discovery.rediscover.contains { $0.id == first.albumID })
      XCTAssertEqual(discovery.periods[.year]?.plays, 0)
    }

    func testStockLRCWithBothOffsetSignsFollowsReturnedStarts() async throws {
      let (client, _) = try await signedIn()
      let library = try await libraryID(client)
      let songs = try await client.catalog(CatalogQuery(library: library, category: .songs))
      for title in ["First", "Second"] {
        let track = try XCTUnwrap(songs.first { $0.title == title })
        let sheet = try await client.lyrics(library: library, track: track, isCurrent: { true })
        let lyrics = try XCTUnwrap(sheet)
        XCTAssertEqual(lyrics.lines.map(\.seconds), [2, 4], title)
        XCTAssertEqual(lyrics.activeLine(at: 4)?.text, "Second step", title)
        XCTAssertEqual(lyrics.activeLine(at: 3.999)?.text, "First step", title)
      }
    }

    func testCopyPreservesRepeatsOrderAndPrivacy() async throws {
      let (client, _) = try await signedIn()
      let library = try await libraryID(client)
      let songs = try await client.catalog(CatalogQuery(library: library, category: .songs))
      let firstSong = try XCTUnwrap(songs.first { $0.title == "First" }).id
      let secondSong = try XCTUnwrap(songs.first { $0.title == "Second" }).id
      XCTAssertNotEqual(firstSong, secondSong)
      let playlists = try await client.playlists(
        library: library, isCurrent: { true }, onUpdate: nil, onSongs: nil)
      let source = try XCTUnwrap(playlists.first { $0.title == "Fixture repeats" })
      func tracks(_ playlist: String) async throws -> [String] {
        try await client.playlistTracks(library: library, playlistID: playlist, isCurrent: { true })
          .map(\.id)
      }
      let order = try await tracks(source.id)
      XCTAssertEqual(order, [firstSong, secondSong, firstSong])
      let copy = try await client.changePlaylist(
        library: library, state: nil, change: .copy(source, name: "Private copy"),
        isCurrent: { true })
      XCTAssertNotEqual(copy.id, source.id)
      XCTAssertNil(copy.notice)
      let copyOrder = try await tracks(copy.id)
      let originalOrder = try await tracks(source.id)
      XCTAssertEqual(copyOrder, order)
      XCTAssertEqual(originalOrder, order)
      let copyModel = MusicPlaylist(id: copy.id, title: "Private copy")
      let editor = try await client.playlistEditor(
        library: library, playlist: copyModel, isCurrent: { true })
      XCTAssertTrue(editor.canShare)
      let sharing = try await client.playlistSharing(
        library: library, playlist: copyModel, isCurrent: { true })
      XCTAssertFalse(sharing.isPublic)
      XCTAssertTrue(sharing.people.allSatisfy { $0.canEdit == nil })
    }

    func testAlbumAndSongFavoritesRoundTripBetweenClients() async throws {
      let (phone, _) = try await signedIn()
      let (other, _) = try await signedIn()
      let library = try await libraryID(phone)
      let albums = try await phone.catalog(CatalogQuery(library: library))
      let album = try XCTUnwrap(albums.first)
      let page = try await phone.albumDetail(library: library, album: album)
      let song = try XCTUnwrap(page.tracks.first)
      let ids = [album.id, song.id]
      let query = CatalogQuery(library: library, shelf: .favorites, ids: ids)
      for item in [album, song] {
        _ = try await phone.setFavorite(library: library, item: item, value: true)
      }
      let marked = try await other.catalog(query)
      XCTAssertEqual(Set(marked.map(\.id)), Set(ids))
      XCTAssertTrue(marked.allSatisfy { $0.favorite == true })
      for item in [album, song] {
        _ = try await other.setFavorite(library: library, item: item, value: false)
      }
      let removed = try await phone.catalog(query)
      XCTAssertTrue(removed.isEmpty)
    }

    func testHomeIndexAndFavoritesStayInTheSelectedLibrary() async throws {
      let (client, _) = try await signedIn()
      for section in [MediaSection.movies, .photos, .books] {
        let roots = try await client.mediaLibraries(for: section)
        let root = try XCTUnwrap(roots.first)
        let index = try await client.mediaIndex(root)
        let newest = try XCTUnwrap(MediaShelf.newest.request(in: root, places: []))
        let page = try await client.mediaPage(newest, offset: 0)
        let item = try XCTUnwrap(page.items.first)
        if section == .movies {
          let tide = try XCTUnwrap(page.items.first { $0.title == "Tide" })
          XCTAssertEqual(tide.year, 2026)
          XCTAssertTrue(index.years.contains(2026))
          let matching = try await client.mediaPage(MediaQuery(library: root, year: 2026), offset: 0)
          XCTAssertTrue(matching.items.contains { $0.id == tide.id })
          XCTAssertTrue(matching.items.allSatisfy { $0.year == 2026 })
          let other = try await client.mediaPage(MediaQuery(library: root, year: 2025), offset: 0)
          XCTAssertFalse(other.items.contains { $0.id == tide.id })
        } else if let year = index.years.first {
          let filtered = try await client.mediaPage(MediaQuery(library: root, year: year), offset: 0)
          XCTAssertTrue(filtered.items.allSatisfy { $0.year == year })
        }
        let saved = MediaPlace(id: item.id, position: 1)
        let local = try XCTUnwrap(MediaShelf.local.request(in: root, places: [saved]))
        let exact = try await client.mediaPage(local, offset: 0)
        XCTAssertEqual(exact.items.map(\.id), [item.id])
        for shelf in MediaShelf.allCases where shelf != .local {
          if let query = shelf.request(in: root, places: []) {
            let result = try await client.mediaPage(query, offset: 0)
            XCTAssertTrue(result.items.allSatisfy { query.kinds.contains($0.kind) })
          }
        }
        try await client.setMediaMark(.favorite, item: item, in: root, value: true)
        let marked = try await client.mediaPage(MediaQuery(library: root, favorites: true), offset: 0)
        XCTAssertTrue(marked.items.contains { $0.id == item.id && $0.favorite })
        try await client.setMediaMark(.favorite, item: item, in: root, value: false)
        if section == .movies {
          try await client.setMediaMark(.played, item: item, in: root, value: true)
          let played = try await client.mediaPage(MediaQuery(library: root, playback: .played), offset: 0)
          XCTAssertTrue(played.items.contains { $0.id == item.id && $0.played })
          try await client.setMediaMark(.played, item: item, in: root, value: false)
        }
      }
    }

    func testBookFinishAndUndoPreserveHistoryBetweenClients() async throws {
      struct History: Decodable, Equatable {
        var Played: Bool
        var LastPlayedDate: String
        let PlaybackPositionTicks: Int64
        let PlayCount: Int
        let IsFavorite: Bool
      }
      let (phone, _) = try await signedIn()
      let (other, _) = try await signedIn()
      let libraries = try await phone.mediaLibraries(for: .books)
      let root = try XCTUnwrap(libraries.first)
      let page = try await phone.mediaPage(MediaQuery(library: root), offset: 0)
      let user = [URLQueryItem(name: "UserId", value: await phone.connection.userID)]
      for kind in [LibraryMedia.Kind.book, .audioBook] {
        let book = try XCTUnwrap(page.items.first { $0.kind == kind })
        let query = MediaQuery(library: root, kind: kind, ids: [book.id])
        let path = "UserItems/\(book.id)/UserData"
        let prior = Date(timeIntervalSince1970: 1_600_000_000)
        let ticks: Int64 = kind == .book ? 20_000_001 : 1_234_567_891
        let seed = try await phone.request(path, query: user, body: [
          "Played": false, "LastPlayedDate": prior.ISO8601Format(),
          "PlaybackPositionTicks": ticks, "PlayCount": 3, "IsFavorite": true,
        ])
        var expected = try JSONDecoder().decode(History.self, from: seed)
        XCTAssertFalse(expected.Played)
        XCTAssertEqual(mediaDate(expected.LastPlayedDate), prior)
        XCTAssertEqual(expected.PlaybackPositionTicks, ticks)
        XCTAssertEqual(expected.PlayCount, 3)
        XCTAssertTrue(expected.IsFavorite)

        let action = Date(timeIntervalSince1970: 1_760_000_000)
        let date = try await phone.setBookFinished(book, in: root, value: true, at: action)
        let books = MediaSpace(section: .books, service: other)
        await books.open()
        books.select(root)
        await books.loadPlaces(nil)
        XCTAssertFalse(books.finishedFailed)
        XCTAssertTrue(books.isFinishedBook(book))
        XCTAssertEqual(books.finishedDate(for: book), kind == .book ? action : prior)
        let marked = try await other.mediaPage(query, offset: 0)
        let finished = try XCTUnwrap(marked.items.first)
        XCTAssertTrue(finished.played)
        XCTAssertEqual(finished.lastPlayed, date)
        let afterMark = try await other.request(path, query: user)
        let saved = try JSONDecoder().decode(History.self, from: afterMark)
        expected.Played = true
        if kind == .book {
          XCTAssertGreaterThan(try XCTUnwrap(date), prior)
          expected.LastPlayedDate = saved.LastPlayedDate
        }
        XCTAssertEqual(mediaDate(saved.LastPlayedDate), date)
        XCTAssertEqual(saved, expected)

        let undone = try await other.setBookFinished(finished, in: root, value: false)
        XCTAssertNil(undone)
        await books.open(refresh: true)
        await books.loadPlaces(nil)
        XCTAssertFalse(books.finishedFailed)
        XCTAssertFalse(books.isFinishedBook(book))
        let restored = try await phone.mediaPage(query, offset: 0)
        XCTAssertEqual(restored.items.first?.played, false)
        XCTAssertEqual(restored.items.first?.lastPlayed, date)
        let afterUndo = try await phone.request(path, query: user)
        expected.Played = false
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: afterUndo), expected)

        let storage = LibraryStorage()
        let account = String(repeating: "a", count: 64)
        let access = CatalogSnapshotAccess(
          storage: storage, account: account, lease: await storage.lease(account: account))
        _ = try await storage.toggleBook(book, in: .finished, access: access)
        let upgraded = MediaSpace(section: .books, service: phone, access: access)
        await upgraded.open()
        upgraded.select(root)
        await upgraded.loadPlaces(access)
        XCTAssertFalse(upgraded.finishedFailed)
        XCTAssertEqual(upgraded.finishedDate(for: book), date)
        let imported = try await other.request(path, query: user)
        expected.Played = true
        XCTAssertEqual(try JSONDecoder().decode(History.self, from: imported), expected)
        _ = try await other.setBookFinished(book, in: root, value: false)
        await upgraded.open(refresh: true)
        await upgraded.loadPlaces(access)
        XCTAssertFalse(upgraded.isFinishedBook(book))
        try await phone.setMediaMark(.favorite, item: book, in: root, value: book.favorite)
      }
    }

    func testAdditionalLibraries() async throws {
      let (client, token) = try await signedIn()
      for section in [MediaSection.movies, .photos, .books] {
        let libraries = try await client.mediaLibraries(for: section)
        let root = try XCTUnwrap(libraries.first)
        let page = try await client.mediaPage(MediaQuery(library: root), offset: 0)
        XCTAssertEqual(Set(page.items.map(\.kind)), Set(section.kinds.filter { $0 != .video }))
        for item in page.items {
          switch item.kind {
          case .photo:
            let bytes = try await client.mediaImage(item, fullSize: true)
            XCTAssertNotNil(CGImageSourceCreateWithData(bytes as CFData, nil))
          case .book:
            if item.imageTag == nil {
              let cover = try await client.pdfCover(item)
              XCTAssertEqual(max(cover.width, cover.height), 480)
            }
            let url = try await client.document(item)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(CGPDFDocument(url as CFURL)?.numberOfPages, 3)
          case .movie, .audioBook, .video:
            for transcoding in [false, true] {
              let media = try await client.stream(item, transcode: transcoding)
              XCTAssertFalse(media.url.absoluteString.contains(token))
              let bridge = MediaHTTPBridge()
              try await bridge.start()
              defer { bridge.stop() }
              let url = try bridge.register(media, content: item.kind == .audioBook ? .audio : .video)
              let player = AVPlayer(url: url)
              player.isMuted = true
              defer { player.pause() }
              player.play()
              let deadline = ContinuousClock.now.advanced(by: .seconds(20))
              while player.currentTime().seconds < 0.3, player.currentItem?.status != .failed,
                ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
              }
              XCTAssertGreaterThanOrEqual(player.currentTime().seconds, 0.3,
                "\(item.kind) transcode=\(transcoding) \(String(describing: player.currentItem?.error))")
            }
          }
        }
      }
    }

    private func playState(on receiver: JellyfinClient, from source: JellyfinClient) async throws
      -> [String: Any]
    {
      let senderID = await source.deviceID
      let sessions = try await receiver.request("Sessions")
      let devices = try XCTUnwrap(JSONSerialization.jsonObject(with: sessions) as? [[String: Any]])
      let sender = try XCTUnwrap(devices.first { $0["DeviceId"] as? String == senderID })
      return try XCTUnwrap(sender["PlayState"] as? [String: Any])
    }

    func testMusicPlayerReportsAPauseWithoutTransferringTheQueue() async throws {
      let (source, _) = try await signedIn()
      let (receiver, _) = try await signedIn()
      let driver = DriverSpy()
      let store = PlayerStore(
        storage: LibraryStorage(), vault: MemoryVault(), driver: driver, deviceID: "fixture")
      await store.enterFixture(service: source)
      await store.browser?.start()
      let library = try await libraryID(source)
      let songs = try await source.catalog(CatalogQuery(library: library, category: .songs))
      let song = try XCTUnwrap(songs.first { $0.title == "First" })
      store.playItems([song, song], library: library)
      let deadline = ContinuousClock.now + .seconds(10)
      while !store.playing && store.error == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
      }
      XCTAssertTrue(store.playing)
      let reports = try XCTUnwrap(store.playbackReports)
      await reports.flush()
      let occurrence = try XCTUnwrap(store.current?.id)
      driver.onEvent?(.position(occurrence, 4.5))
      store.pause()
      await reports.flush()
      let state = try await playState(on: receiver, from: source)
      XCTAssertEqual(state["IsPaused"] as? Bool, true)
      XCTAssertEqual(state["PositionTicks"] as? Int64, 45_000_000)
      XCTAssertEqual(store.queue.entries.map(\.track.id), [song.id, song.id])
      store.yieldToMedia()
      await reports.flush()
      XCTAssertEqual(reports.failures, 0)
    }

    func testSeparateClientsSeeLivePauseAndSavedAudiobookProgress() async throws {
      let (source, _) = try await signedIn()
      let (receiver, _) = try await signedIn()
      let senderID = await source.deviceID
      let receiverID = await receiver.deviceID
      XCTAssertNotEqual(senderID, receiverID)
      let roots = try await source.mediaLibraries(for: .books)
      let root = try XCTUnwrap(roots.first)
      let page = try await source.mediaPage(MediaQuery(library: root), offset: 0)
      let book = try XCTUnwrap(page.items.first { $0.kind == .audioBook })
      let reports = JellyfinPlayback(source)
      let entry = UUID()
      reports.playing(book.id, occurrence: entry, at: 0, source: nil)
      await reports.flush()
      reports.observe(entry, at: 375.25, paused: true)
      await reports.flush()
      let state = try await playState(on: receiver, from: source)
      XCTAssertEqual(state["IsPaused"] as? Bool, true)
      XCTAssertEqual(state["PositionTicks"] as? Int64, 3_752_500_000)
      reports.stop(entry)
      await reports.flush()
      XCTAssertEqual(reports.failures, 0)
      let updated = try await receiver.mediaPage(MediaQuery(library: root), offset: 0)
      let received = try XCTUnwrap(updated.items.first { $0.id == book.id })
      XCTAssertEqual(received.resume, 375.25, accuracy: 0.01)
      XCTAssertNotNil(received.lastPlayed)
    }

    func testOriginalPlayback() async throws { try await playToEnd(.original) }
    func testHighPlayback() async throws { try await playToEnd(.high) }

    private func playToEnd(_ quality: StreamQuality) async throws {
      let (client, _) = try await signedIn()
      let library = try await libraryID(client)
      let songs = try await client.catalog(CatalogQuery(library: library, category: .songs))
      let flac = try XCTUnwrap(songs.first { $0.title == "First" })
      let media = try await client.media(
        library: library, trackID: flac.id, quality: quality, isCurrent: { true })
      XCTAssertEqual(media.quality, quality)
      XCTAssertEqual(media.serverTimeSeek, quality == .high)
      let duration = try XCTUnwrap(media.serverDuration)
      XCTAssertGreaterThan(duration, 7)
      let bridge = MediaHTTPBridge()
      try await bridge.start()
      defer { bridge.stop() }
      let asset = AVURLAsset(url: try bridge.register(media))
      let item = AVPlayerItem(asset: asset)
      let player = AVPlayer(playerItem: item)
      player.isMuted = true
      let ended = Mutex(false)
      let observation = NotificationCenter.default.addObserver(
        forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: nil
      ) { _ in ended.withLock { $0 = true } }
      defer {
        NotificationCenter.default.removeObserver(observation)
        player.pause()
        player.replaceCurrentItem(with: nil)
      }
      player.play()
      var advanced = false
      var furthest = 0.0
      let deadline = ContinuousClock.now.advanced(by: .seconds(28))
      while !ended.withLock({ $0 }), item.status != .failed, ContinuousClock.now < deadline {
        let elapsed = player.currentTime().seconds
        if elapsed.isFinite {
          advanced = advanced || (elapsed > 0.25 && elapsed < duration - 0.25)
          furthest = max(furthest, elapsed)
        }
        try await Task.sleep(for: .milliseconds(80))
      }
      XCTAssertEqual(item.status, .readyToPlay, quality.title)
      XCTAssertTrue(advanced, quality.title)
      XCTAssertTrue(ended.withLock { $0 }, quality.title)
      XCTAssertEqual(furthest, duration, accuracy: 0.5, quality.title)
      let (download, response) = try await URLSession.shared.download(
        from: try bridge.register(media))
      defer { try? FileManager.default.removeItem(at: download) }
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
      let suffix = quality == .original ? "flac" : "mp3"
      let local = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString + "." + suffix)
      try FileManager.default.moveItem(at: download, to: local)
      defer { try? FileManager.default.removeItem(at: local) }
      let audio = try AVAudioFile(forReading: local)
      XCTAssertEqual(
        audio.fileFormat.streamDescription.pointee.mFormatID,
        quality == .original ? kAudioFormatFLAC : kAudioFormatMPEGLayer3, quality.title)
      if quality == .high {
        let bytes = try XCTUnwrap(local.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let bitsPerSecond = Double(bytes) * 8 / duration
        XCTAssertEqual(bitsPerSecond, Double(quality.bitrate), accuracy: 9_600)
      }
    }
  }
#endif
