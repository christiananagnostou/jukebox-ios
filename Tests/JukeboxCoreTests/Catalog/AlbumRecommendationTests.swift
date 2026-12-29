import XCTest

@testable import JukeboxCore

@MainActor final class AlbumRecommendationTests: XCTestCase {
  private var calendar: Calendar {
    var value = Calendar(identifier: .gregorian)
    value.timeZone = TimeZone(secondsFromGMT: 0)!
    return value
  }

  private func picks(_ indices: [Int], at now: Date = .now) -> AlbumRecommendations {
    let albums = indices.map { CatalogFixtures.album($0) }
    return AlbumRecommendations(
      entries: albums.map { DiscoveryAlbum(item: $0) }, songs: [], recent: [],
      lastPlayed: [:], now: now, calendar: calendar)
  }

  private func illustratedRecord(_ index: Int) -> MusicItem {
    let item = CatalogFixtures.album(index)
    return MusicItem(
      id: item.id, title: item.title, artist: item.artist, album: item.album, duration: item.duration,
      number: 0, kind: item.kind, imageID: item.id, imageTag: "square",
      artistCredits: item.artistCredits, albumArtistIDs: item.albumArtistIDs, trackCount: item.trackCount)
  }

  func testInventedCatalogHasTwoPairsForEveryTopicAndAllThreeShortReleasesEvenWithHistory() async throws {
    let service = FixtureCatalog(source: URL(fileURLWithPath: "/invented/tone.wav"))
    let day = try XCTUnwrap(mediaDate("2026-12-22T00:00:00Z"))
    let expected = Set((121...123).map { CatalogFixtures.album($0).id })
    let top = (20..<36).map { CatalogFixtures.tracks(CatalogFixtures.album($0))[0] }
    let history = ListeningHistory(plays: top.map { .init(song: $0.id, album: $0.albumID, date: day) })
    for hour in [6, 13, 18, 23, 26] {
      let now = day.addingTimeInterval(Double(hour * 3600))
      let result = try await MusicDiscovery.load(
        from: service, library: "fixture-music", history: history, recentAlbums: [],
        home: [CatalogFixtures.album(40)], now: now, calendar: calendar, isCurrent: { true })
      let recommendations = result.recommendations
      XCTAssertEqual(Set(recommendations.standalone.compactMap(\.albumID)), expected)
      XCTAssertTrue(recommendations.standalone.allSatisfy { recommendations.fullAlbum(for: $0) != nil })
      XCTAssertEqual(result.periods[.month]?.plays, top.count)
      for topic in DiscoveryTopic.allCases {
        let pair = try XCTUnwrap(recommendations.feature(topic))
        let next = try XCTUnwrap(recommendations.feature(topic, turn: 1))
        XCTAssertTrue(recommendations.canShuffle(topic))
        XCTAssertEqual(Set((pair.albums + next.albums).map(\.id)).count, 4)
      }
    }
    let scoped = try await MusicDiscovery.load(from: service, library: "fixture-concerts", history: history,
      recentAlbums: [], home: [CatalogFixtures.album(0)], now: day, calendar: calendar, isCurrent: { true })
    XCTAssertNil(scoped.recommendations.album(byID: CatalogFixtures.album(0).id))
    XCTAssertEqual(Set(scoped.recommendations.standalone.compactMap(\.albumID)), [CatalogFixtures.album(123).id])
  }

  func testCalendarCutoversRotateMidnightEvenBeforeMorning() throws {
    let day = try XCTUnwrap(mediaDate("2026-12-10T00:00:00Z"))
    let boundaries = [(0, "Night", 5), (5, "Morning", 12), (12, "Afternoon", 17),
      (17, "Evening", 22), (22, "Night", 24)]
    for (hour, label, next) in boundaries {
      let now = day.addingTimeInterval(Double(hour * 3600))
      let current = picks([0, 1], at: now)
      XCTAssertEqual(current.label(for: .time), label)
      XCTAssertEqual(current.feature(.time)?.title, "Good " + label.lowercased())
      XCTAssertEqual(AlbumRecommendations.nextChange(after: now, calendar: calendar),
        day.addingTimeInterval(Double(next * 3600)))
    }
    let ids = Array(0..<14)
    let first = picks(ids, at: day)
    let next = picks(ids, at: day.addingTimeInterval(86400))
    XCTAssertNotEqual(first.gems.first?.id, next.gems.first?.id)
  }

  func testOnlyFeaturedPairsRequireArtworkAndEveryReplacementHasACover() throws {
    let mixed = picks(Array(0..<24))
    for topic in DiscoveryTopic.allCases {
      for turn in 0..<16 {
        let pair = try XCTUnwrap(mixed.feature(topic, turn: turn, secondTurn: turn + 1))
        XCTAssertTrue(pair.albums.allSatisfy { $0.imageID != nil && $0.imageTag != nil })
      }
    }
    let sparse = picks([0, 4, 9])
    XCTAssertTrue(DiscoveryTopic.allCases.allSatisfy { sparse.feature($0) == nil })
    XCTAssertEqual(sparse.gems.count, 3)
    XCTAssertEqual(sparse.album(byID: "fixture-album-4"), CatalogFixtures.album(4))
    let singles = [4, 10].map { DiscoveryAlbum(item: CatalogFixtures.album($0)) }
    XCTAssertEqual(AlbumRecommendations.spotlightCandidates(in: singles, songs: [], day: 1), ["fixture-artist-4"])
    XCTAssertNil(picks([4, 10]).feature(.artist))
    XCTAssertEqual(picks([4, 10, 16]).feature(.artist)?.albums.count, 2)
  }

  func testUnusableCoverReferencesCannotFillASecondSlot() {
    let references: [(String?, String?)] = [
      (nil, "tag"), ("album", nil), ("album", "  "), ("bad/id", "tag"), ("album", String(repeating: "x", count: 129)),
    ]
    for (id, tag) in references {
      let invalid = MusicItem(
        id: "album", title: "Album", artist: "Artist", album: "", duration: 1_800,
        number: 0, kind: "MusicAlbum", imageID: id, imageTag: tag)
      let records = [CatalogFixtures.album(0), invalid].map { DiscoveryAlbum(item: $0) }
      let result = AlbumRecommendations(entries: records, songs: [], recent: [], lastPlayed: [:])
      XCTAssertNil(result.feature(.time))
      XCTAssertEqual(result.gems.count, 2)
    }
  }

  func testFailedImagesAreExcludedAcrossTopicsAndRepeatedFailuresFallBackToTheMix() throws {
    let original = picks(Array(0..<24))
    let missing = try XCTUnwrap(original.feature(.time)?.albums.first)
    let filtered = original.excludingFailedCovers([missing.id])
    XCTAssertNotNil(filtered.feature(.time))
    XCTAssertTrue(filtered.gems.contains(missing))
    for topic in DiscoveryTopic.allCases {
      for turn in 0..<12 {
        XCTAssertFalse(try XCTUnwrap(filtered.feature(topic, turn: turn)).albums.contains(missing))
      }
    }
    let unavailable = original.excludingFailedCovers(Set(original.gems.prefix(3).map(\.id)))
    XCTAssertTrue(DiscoveryTopic.allCases.allSatisfy { unavailable.feature($0) == nil })
    XCTAssertEqual(unavailable.gems, original.gems)
    XCTAssertNotNil(original.feature(.time))
  }

  func testPairsSurviveUnorderedResponsesAndNewPairReplacesBothAlbums() throws {
    let now = Date.now
    let ids = Array(0..<20)
    let first = picks(ids, at: now)
    let again = picks(ids.reversed(), at: now)
    for topic in DiscoveryTopic.allCases {
      let albums = try XCTUnwrap(first.feature(topic)?.albums)
      let shuffled = try XCTUnwrap(first.feature(topic, turn: 1)?.albums)
      XCTAssertEqual(albums, again.feature(topic)?.albums)
      XCTAssertTrue(first.canShuffle(topic))
      XCTAssertEqual(Set((albums + shuffled).map(\.id)).count, 4)
      if topic == .artist {
        let credit = try XCTUnwrap(first.feature(topic)?.artist)
        XCTAssertEqual(credit.kind, "MusicArtist")
        XCTAssertTrue(albums.allSatisfy { $0.albumArtistIDs?.contains(credit.id) == true })
        XCTAssertNotEqual(credit.id, first.feature(topic, turn: 1)?.artist?.id)
      }
    }
    XCTAssertNil(picks([1, 1, 121]).feature(.time))
    XCTAssertNil(picks([0, 1, 2]).feature(.artist))
    XCTAssertFalse(picks([0, 1, 2]).canShuffle(.time))
    XCTAssertNil(AlbumRecommendations.empty.feature(.time))
  }

  func testReplacingOneRecordKeepsTheOtherSlotAndRecalculatesTime() throws {
    let recommendations = picks(Array(0..<20))
    for topic in [DiscoveryTopic.time, .focus, .move] {
      let original = try XCTUnwrap(recommendations.feature(topic))
      let next = try XCTUnwrap(recommendations.feature(topic, turn: 1))
      let left = try XCTUnwrap(recommendations.feature(topic, turn: 1, secondTurn: 0))
      let right = try XCTUnwrap(recommendations.feature(topic, turn: 0, secondTurn: 1))
      XCTAssertEqual(left.albums, [next.albums[0], original.albums[1]])
      XCTAssertEqual(right.albums, [original.albums[0], next.albums[1]])
      XCTAssertEqual(left.title, original.title)
      XCTAssertEqual(right.title, original.title)
      for turn in 0...22 {
        let pair = try XCTUnwrap(recommendations.feature(topic, turn: 1, secondTurn: turn))
        XCTAssertNotEqual(pair.albums[0].id, pair.albums[1].id)
      }
    }
    let artist = try XCTUnwrap(recommendations.feature(.artist))
    XCTAssertEqual(recommendations.feature(.artist, secondTurn: 1)?.albums, artist.albums)
    func record(_ minutes: Double) -> MusicItem {
      MusicItem(id: String(minutes), title: "Test", artist: "Example", album: "", duration: minutes * 60,
        number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    }
    XCTAssertEqual(AlbumFeature.pair(record(20), record(15), title: "Mix").caption, "2 albums · 35 min")
    XCTAssertEqual(AlbumFeature.pair(record(20), record(0), title: "Mix").caption, "2 albums")
  }

  func testDoubleFeaturesExploreUnplayedRecordsBeforeReturningToRecentFavorites() throws {
    let now = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let entries = (0..<12).map { index in
      var album = illustratedRecord(index)
      album.favorite = index < 6
      return DiscoveryAlbum(item: album, plays: index < 6 ? 10 : 0)
    }
    let recent = Set(entries.prefix(6).map(\.item.id))
    let recommendations = AlbumRecommendations(
      entries: entries, songs: [], recent: recent, lastPlayed: [:], now: now, calendar: calendar)
    let pairs = try (0..<6).map { try XCTUnwrap(recommendations.feature(.time, turn: $0)) }
    let first = Set(pairs.prefix(3).flatMap { $0.albums.map(\.id) })
    XCTAssertEqual(first, Set(entries.suffix(6).map(\.item.id)))
    XCTAssertEqual(Set(pairs.flatMap { $0.albums.map(\.id) }).count, 12)
    XCTAssertTrue(pairs.allSatisfy { $0.albums.first?.artist != $0.albums.last?.artist })
    let tomorrow = AlbumRecommendations(
      entries: entries.reversed(), songs: [], recent: recent, lastPlayed: [:],
      now: now.addingTimeInterval(86400), calendar: calendar)
    let next = try XCTUnwrap(tomorrow.feature(.time))
    XCTAssertTrue(Set(next.albums.map(\.id)).isDisjoint(with: pairs[0].albums.map(\.id)))
  }

  func testRecentDatesWithoutCountsDeferAnAlbumButNeverEmptyASmallLibrary() throws {
    let now = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let entries = (0..<4).map { DiscoveryAlbum(item: CatalogFixtures.album($0)) }
    let dates = [entries[0].item.id: now, entries[1].item.id: now]
    let mixed = AlbumRecommendations(entries: entries, songs: [], recent: [], lastPlayed: dates,
      now: now, calendar: calendar)
    let first = try XCTUnwrap(mixed.feature(.time))
    XCTAssertTrue(Set(first.albums.map(\.id)).isDisjoint(with: dates.keys))
    let small = AlbumRecommendations(entries: Array(entries.prefix(2)), songs: [], recent: [],
      lastPlayed: dates, now: now, calendar: calendar)
    let only = try XCTUnwrap(small.feature(.time))
    XCTAssertEqual(Set(only.albums.map(\.id)), Set(dates.keys))
    XCTAssertFalse(small.canShuffle(.time))
  }

  func testThreeTopicsRotateThroughFreshRecordsBeforeReusingAnyInAnUntaggedLibrary() throws {
    let now = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let entries = (0..<36).map { DiscoveryAlbum(item: illustratedRecord($0)) }
    let picks = AlbumRecommendations(entries: entries, songs: [], recent: [], lastPlayed: [:],
      now: now, calendar: calendar)
    var pairs = Set<Set<String>>()
    var firstSixTurns = Set<String>()
    for turn in 0..<18 {
      for topic in [DiscoveryTopic.time, .focus, .move] {
        let albums = try XCTUnwrap(picks.feature(topic, turn: turn)?.albums)
        XCTAssertTrue(pairs.insert(Set(albums.map(\.id))).inserted)
        if turn < 6 { firstSixTurns.formUnion(albums.map(\.id)) }
      }
    }
    XCTAssertEqual(firstSixTurns.count, 36)
    let artists = (0..<6).compactMap { picks.feature(.artist, turn: $0)?.artist?.id }
    XCTAssertEqual(Set(artists).count, 6)
    XCTAssertTrue(AlbumRecommendations.spotlightCandidates(in: entries, songs: [], day: 42).isEmpty)
  }

  func testFirstTiedPartnerWinsAndUsedPairsAreSkippedOnTheNextTopic() throws {
    let entries = (0..<4).map { index in
      var album = CatalogFixtures.album(index)
      album.details = nil
      album.albumArtistIDs = ["shared"]
      return DiscoveryAlbum(item: album)
    }
    let ids = entries.map(\.item.id)
    let day = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    for now in [day, day.addingTimeInterval(86400)] {
      let picks = AlbumRecommendations(entries: entries, songs: [], recent: [], lastPlayed: [:],
        now: now, calendar: calendar)
      func pairs(_ topic: DiscoveryTopic) throws -> [[String]] {
        try (0..<2).map { try XCTUnwrap(picks.feature(topic, turn: $0)).albums.map(\.id) }
      }
      let time = try pairs(.time)
      XCTAssertEqual(Set(time), [[ids[0], ids[1]], [ids[2], ids[3]]])
      let focus = try pairs(.focus)
      XCTAssertEqual(focus, [[time[1][0], time[0][0]], [time[1][1], time[0][1]]])
    }
  }

  func testPairingKeepsExposureAndStableTiesAheadOfArtistVariety() throws {
    let now = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let entries = [(0, 0), (6, 1), (12, 1), (1, 4), (7, 4), (2, 4)].map { index, plays in
      var album = CatalogFixtures.album(index)
      album.details = nil
      return DiscoveryAlbum(item: album, plays: plays)
    }
    let picks = AlbumRecommendations(entries: entries, songs: [], recent: [], lastPlayed: [:],
      now: now, calendar: calendar)
    let first = try XCTUnwrap(picks.feature(.time))
    XCTAssertEqual(first.albums.map(\.id), [0, 12].map { CatalogFixtures.album($0).id })
    let next = try XCTUnwrap(picks.feature(.time, turn: 1))
    XCTAssertEqual(next.albums.first?.id, CatalogFixtures.album(6).id)
    XCTAssertNotEqual(next.albums.first?.artist, next.albums.last?.artist)
  }

  func testSmallLibrariesShowAllDistinctPairsWithoutOfferingAnEmptyShuffle() throws {
    for count in 2...4 {
      let records = (0..<count).map { DiscoveryAlbum(item: CatalogFixtures.album($0), plays: $0 < 2 ? 0 : 4) }
      let picks = AlbumRecommendations(entries: records, songs: [], recent: [], lastPlayed: [:])
      var pairs = Set<Set<String>>()
      for topic in [DiscoveryTopic.time, .focus, .move] {
        XCTAssertEqual(picks.canShuffle(topic), count == 4)
        for turn in 0..<(count / 2) {
          if let feature = picks.feature(topic, turn: turn) {
            XCTAssertTrue(pairs.insert(Set(feature.albums.map(\.id))).inserted)
          }
        }
      }
      XCTAssertEqual(pairs.count, count * (count - 1) / 2)
    }
  }

  func testStandaloneIncludesKnownFragmentsAndOrphansButNeverTreatsASampleAsTheTotal() {
    let record = CatalogFixtures.album(1)
    var unknown = CatalogFixtures.album(2)
    unknown.trackCount = nil
    let fragment = CatalogFixtures.album(121)
    let partial = CatalogFixtures.album(122)
    let orphan = MusicItem.fixtureTracks[0]
    let tracks = [CatalogFixtures.tracks(record)[0], CatalogFixtures.tracks(unknown)[0], orphan]
      + CatalogFixtures.tracks(fragment) + CatalogFixtures.tracks(partial)
    let recs = AlbumRecommendations(
      entries: [record, unknown, fragment, partial].map { DiscoveryAlbum(item: $0) },
      songs: tracks.map { DiscoverySong(item: $0) }, recent: [], lastPlayed: [:])
    XCTAssertEqual(Set(recs.standalone.map(\.id)), Set(tracks.dropFirst(2).map(\.id)))
    XCTAssertNil(recs.feature(.time))
    XCTAssertEqual(recs.album(for: tracks[3])?.trackCount, 1)
    XCTAssertEqual(recs.album(for: tracks[4])?.trackCount, 2)
    XCTAssertEqual(recs.fullAlbum(for: tracks[3])?.id, record.id)
  }

  func testAlbumPairsAndContinuationBothRequireOrderedTracksAndMatchingCounts() {
    let album = CatalogFixtures.album(0)
    let tracks = CatalogFixtures.tracks(album)
    let repeated = [tracks[0], tracks[1], tracks[2], tracks[0]]
    let wrongAlbum = CatalogFixtures.tracks(CatalogFixtures.album(1))
    let single = CatalogFixtures.album(121)
    for order in [AlbumRecommendations.TrackOrder.consecutive, .ascending] {
      XCTAssertTrue(AlbumRecommendations.canPlayAlbum(album, tracks: tracks, order: order))
      XCTAssertFalse(AlbumRecommendations.canPlayAlbum(album, tracks: Array(tracks.prefix(3)), order: order))
      XCTAssertFalse(AlbumRecommendations.canPlayAlbum(album, tracks: Array(tracks.reversed()), order: order))
      XCTAssertFalse(AlbumRecommendations.canPlayAlbum(album, tracks: repeated, order: order))
      XCTAssertFalse(AlbumRecommendations.canPlayAlbum(album, tracks: wrongAlbum, order: order))
      XCTAssertFalse(AlbumRecommendations.canPlayAlbum(single, tracks: CatalogFixtures.tracks(single), order: order))
    }
    var unknown = album
    unknown.trackCount = nil
    XCTAssertFalse(AlbumRecommendations.canPlayAlbum(unknown, tracks: [tracks[0], tracks[2], tracks[3]]))
  }

  func testShelfOrderIsIndependentOfPairReplacementAndCoverFailures() throws {
    let date = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let albums = (0..<26).map { illustratedRecord($0) }
    let entries = albums.enumerated().map { DiscoveryAlbum(item: $1, plays: $0 < 5 ? 1 : 0) }
    let dates = [
      albums[0].id: date,
      albums[1].id: date.addingTimeInterval(-30 * 86400),
      albums[2].id: date.addingTimeInterval(-60 * 86400),
      albums[3].id: date.addingTimeInterval(-80 * 86400),
    ]
    let result = AlbumRecommendations(
      entries: entries, songs: [], recent: [albums[3].id], lastPlayed: dates, now: date, calendar: calendar)
    XCTAssertEqual(Set(result.shelfRediscover), Set([albums[1], albums[2]]))
    XCTAssertTrue(Set(result.gems.map(\.id)).isDisjoint(with: dates.keys))
    XCTAssertTrue(result.gems.contains(albums[4]))
    let paired = Set(DiscoveryTopic.allCases.flatMap { result.feature($0)?.albums ?? [] })
    XCTAssertEqual(result.shelfGems.count, 6)
    XCTAssertTrue(paired.isDisjoint(with: result.shelfGems))
    let replacement = result.excludingFailedCovers(Set(paired.map(\.id)))
    XCTAssertEqual(replacement.shelfGems, result.shelfGems)
    XCTAssertEqual(replacement.shelfRediscover, result.shelfRediscover)
    let small = picks([0, 1], at: date)
    XCTAssertEqual(Set(small.shelfGems), Set(small.gems))
  }

  func testRelatedPicksUseFamiliarSeedsAndRotateAcrossArtists() throws {
    let date = try XCTUnwrap(mediaDate("2026-12-20T12:00:00Z"))
    let entries = (0..<24).map { index in
      var record = illustratedRecord(index)
      record.details = MusicDetails(genres: ["Instrumental"])
      return DiscoveryAlbum(item: record, plays: index < 3 ? 6 - index : 0)
    }
    let result = AlbumRecommendations(
      entries: entries, songs: [], recent: [], lastPlayed: [:], now: date, calendar: calendar)
    XCTAssertEqual(result.moreLike.map(\.seed), entries.prefix(3).map(\.item))
    let seed = try XCTUnwrap(result.moreLike.first)
    XCTAssertTrue(seed.canRotate)
    XCTAssertTrue(seed.albums.allSatisfy { $0.artist != seed.seed.artist })
    XCTAssertEqual(Set(seed.page(0).map(\.artist)).count, 3)
    XCTAssertTrue(Set(seed.page(0)).isDisjoint(with: seed.page(1)))
    let reordered = AlbumRecommendations(
      entries: entries.reversed(), songs: [], recent: [], lastPlayed: [:], now: date, calendar: calendar)
    XCTAssertEqual(seed.page(0), reordered.moreLike.first?.page(0))
    XCTAssertTrue(picks(Array(0..<10), at: date).moreLike.isEmpty)
  }

  func testAlbumTransportRecognizesAFullRecordWithinTheQueueButNotAHighlight() {
    let first = CatalogFixtures.album(0)
    let second = CatalogFixtures.album(1)
    func entries(_ album: MusicItem) -> [QueueEntry] {
      CatalogFixtures.tracks(album).map { QueueEntry($0, libraryID: "music") }
    }
    let queue = QueueContents(QueueState(entries: entries(first) + entries(second)))
    for index in queue.entries.indices {
      XCTAssertEqual(first.isCurrentRecord(in: queue, at: index, library: "music"), index < 4)
      XCTAssertEqual(second.isCurrentRecord(in: queue, at: index, library: "music"), index >= 4)
    }
    var reordered = entries(first)
    reordered.insert(contentsOf: entries(second), at: 1)
    let interrupted = QueueContents(QueueState(entries: reordered))
    XCTAssertTrue(first.isCurrentRecord(in: interrupted, at: 0, library: "music"))
    XCTAssertTrue(first.isCurrentRecord(in: interrupted, at: 5, library: "music"))
    XCTAssertFalse(first.isCurrentRecord(in: queue, at: 1, library: "another-library"))
    let highlights = QueueContents(QueueState(entries: [1, 5, 2, 4].map { queue.entries[$0] }))
    XCTAssertFalse(first.isCurrentRecord(in: highlights, at: 0, library: "music"))
    XCTAssertFalse(first.isCurrentRecord(in: QueueContents(), at: 0, library: "music"))
  }

  func testAlbumTransportCountsDistinctSongsPerLibraryAcrossQueueEdits() {
    let album = CatalogFixtures.album(0)
    let songs = CatalogFixtures.tracks(album)
    var queue = QueueState(entries: (0..<4).map { _ in QueueEntry(songs[0], libraryID: "music") })
    XCTAssertFalse(album.isCurrentRecord(in: QueueContents(queue), at: 2, library: "music"))
    queue.entries = [2, 0, 1, 0].map { QueueEntry(songs[$0], libraryID: "music") }
    queue.entries.append(QueueEntry(songs[3], libraryID: "other"))
    let partial = QueueContents(queue)
    XCTAssertFalse(album.isCurrentRecord(in: partial, at: 0, library: "music"))
    XCTAssertFalse(album.isCurrentRecord(in: partial, at: 4, library: "other"))
    queue.entries.append(QueueEntry(songs[3], libraryID: "music"))
    let complete = QueueContents(queue)
    XCTAssertTrue(album.isCurrentRecord(in: complete, at: 0, library: "music"))
    XCTAssertTrue(album.isCurrentRecord(in: complete, at: 5, library: "music"))
    XCTAssertFalse(album.isCurrentRecord(in: complete, at: 4, library: "other"))
    XCTAssertFalse(album.isCurrentRecord(in: complete, at: -1, library: "music"))
    XCTAssertFalse(album.isCurrentRecord(in: complete, at: 6, library: "music"))
    queue.playlistID = "playlist"
    XCTAssertFalse(album.isCurrentRecord(in: QueueContents(queue), at: 0, library: "music"))
  }

  func testAlbumTransportRecognizesSongAliasesAndRequiresADistinctNeighborWithoutACount() {
    var album = CatalogFixtures.album(122)
    func entry(_ id: String, library: String = "music") -> QueueEntry {
      let song = MusicItem(
        id: id, title: "Song", artist: album.artist, album: album.title, duration: 30, number: 1,
        kind: "Audio", imageID: nil, imageTag: nil, albumID: album.id)
      return QueueEntry(song, libraryID: library)
    }
    let first = entry("12345678-ABCD-1234-5678-123456789ABC")
    let alias = entry("12345678abcd12345678123456789abc")
    let repeated = QueueContents(QueueState(entries: [first, alias]))
    XCTAssertFalse(album.isCurrentRecord(in: repeated, at: 0, library: "music"))
    album.trackCount = nil
    XCTAssertFalse(album.isCurrentRecord(in: repeated, at: 1, library: "music"))
    let queue = QueueContents(QueueState(entries: [
      first, entry("other-song", library: "other"), alias, entry("second-song"),
    ]))
    XCTAssertFalse(album.isCurrentRecord(in: queue, at: 0, library: "music"))
    XCTAssertTrue(album.isCurrentRecord(in: queue, at: 2, library: "music"))
    XCTAssertTrue(album.isCurrentRecord(in: queue, at: 3, library: "music"))
  }

  func testHistoryShapesFavoritesGemsAndRelatedWithoutMixingArtists() throws {
    let old = Date.now.addingTimeInterval(-60 * 86400)
    let albums = (0..<8).map { CatalogFixtures.album($0) }
    let recs = AlbumRecommendations(
      entries: albums.enumerated().map { DiscoveryAlbum(item: $1, plays: $0 < 2 ? 4 - $0 : 0) },
      songs: [], recent: [albums[1].id], lastPlayed: [albums[0].id: old, albums[1].id: old])
    XCTAssertEqual(recs.anchor, albums[0])
    XCTAssertEqual(recs.rediscover, [albums[0]])
    XCTAssertEqual(recs.lastPlayed(for: albums[0]), old)
    XCTAssertEqual(Set(recs.gems.map(\.id)), Set(albums.dropFirst(2).map(\.id)))
    let track = try XCTUnwrap(CatalogFixtures.tracks(albums[0]).first)
    let next = recs.next(after: track)
    XCTAssertEqual(next.sameArtist, [albums[6]])
    XCTAssertEqual(next.related.first, albums[2])
    XCTAssertEqual(recs.moreLike.first?.seed, albums[0])
    XCTAssertEqual(recs.moreLike.first?.albums, next.related)
    XCTAssertTrue(next.related.allSatisfy { $0.artist != albums[0].artist })
  }

  func testPeerPlaysRequireConsentExcludeFutureDaysAndDoNotDuplicateServerHistory() throws {
    let now = try XCTUnwrap(mediaDate("2026-12-21T14:30:00Z"))
    let id = String(repeating: "a", count: 32)
    let history = ListeningHistory(plays: [.init(song: id.uppercased(), album: nil, date: now)])
    let peer = RankingExchange.Device(deviceId: "peer", items: [
      ListeningItem(date: "2026-12-19", itemId: id, listenedMs: 0, plays: 2),
      ListeningItem(date: "2026-12-22", itemId: id, listenedMs: 0, plays: 3),
      ListeningItem(date: "2023-08-10", itemId: id, listenedMs: 0, plays: 4),
    ])
    for enabled in [true, false] {
      let shared = RankingExchange(enabled: enabled, devices: [peer], partial: nil)
      let ranks = try MusicDiscovery.listeningRanks(history: history, shared: shared, now: now, calendar: calendar)
      XCTAssertEqual(ranks[id]?.plays, enabled ? 3 : 1)
      let song = MusicItem(id: id, title: "Song", artist: "Artist", album: "", duration: 240,
        number: 1, kind: "Audio", imageID: nil, imageTag: nil)
      let ranked = MusicDiscovery.rankedSongs([DiscoverySong(item: song, plays: 2)], local: ranks)
      XCTAssertEqual(ranked.first?.plays, enabled ? 3 : 2)
      XCTAssertEqual(ranked.first?.lastPlayed, now)
    }
  }
}
