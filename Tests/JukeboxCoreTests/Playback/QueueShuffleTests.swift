import XCTest

@testable import JukeboxCore

final class QueueShuffleTests: XCTestCase {
  private struct Seed: RandomNumberGenerator {
    var value: UInt64
    mutating func next() -> UInt64 {
      value = value &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return value
    }
  }

  private func entry(_ artist: Int, _ track: Int = 0) -> QueueEntry {
    QueueEntry(
      MusicItem(
        id: "\(artist)-\(track)", title: "Song \(track)", artist: "Artist \(artist)",
        album: "Collection", duration: 180, number: track, kind: "Audio",
        imageID: nil, imageTag: nil))
  }

  private func adjacencies(_ entries: [QueueEntry]) -> Int {
    zip(entries, entries.dropFirst()).count { $0.track.artist == $1.track.artist }
  }

  func testMixKeepsHistoryAndUsesTheFewestPossibleAdjacentArtistPairs() {
    var rng = Seed(value: 82)
    for a in 1...8 {
      for b in 1...8 {
        for c in 0...8 {
          let counts = [a, b, c]
          let songs = counts.enumerated().flatMap { artist, count in
            (0..<count).map { entry(artist, $0) }
          }
          for previous in [nil, 0, 1, 2] {
            let history = previous.map { [entry(4), entry($0)] } ?? []
            let original = history + songs
            let mixed = original.shuffledSongs(from: history.count, using: &rng)
            XCTAssertEqual(mixed.prefix(history.count), history[...])
            XCTAssertEqual(Set(mixed.map(\.id)), Set(original.map(\.id)))
            XCTAssertEqual(mixed.count, original.count)
            let minimum = counts.enumerated().reduce(0) { best, group in
              let separators = songs.count - group.element
              let extra = previous == group.offset ? 0 : 1
              return max(best, group.element - separators - extra)
            }
            XCTAssertEqual(adjacencies(mixed), minimum)
          }
        }
      }
    }
  }

  func testSingleArtistUsesSongIdentityAndKeepsAllRepeatOccurrences() {
    let original = [entry(0), entry(0), entry(0), entry(0, 1), entry(0, 2)]
    for seed in 0..<20 {
      var rng = Seed(value: UInt64(seed))
      let mixed = original.shuffledSongs(from: 1, using: &rng)
      XCTAssertEqual(mixed.first?.id, original.first?.id)
      XCTAssertEqual(Set(mixed.map(\.id)), Set(original.map(\.id)))
      XCTAssertEqual(mixed.filter { $0.track.id == "0-0" }.count, 3)
      XCTAssertTrue(zip(mixed, mixed.dropFirst()).allSatisfy { $0.track.id != $1.track.id })
    }
  }

  func testShuffleCanVaryWhileTurningItOffRestoresTheExactUnplayedOrder() {
    let songs = (0..<25).map { entry($0 % 5, $0 % 6) }
    var firsts = Set<UUID>()
    for seed in 0..<50 {
      var rng = Seed(value: UInt64(seed))
      firsts.insert(songs.shuffledSongs(from: 0, using: &rng)[0].id)
    }
    XCTAssertGreaterThan(firsts.count, 10)
    var queue = QueueState(entries: songs, index: 4, position: 47.25)
    let ids = songs.map(\.id)
    queue.entries = queue.orderingFuture(restoring: nil)
    XCTAssertEqual(queue.entries.prefix(5), songs.prefix(5))
    XCTAssertEqual(queue.orderingFuture(restoring: ids), songs)
    XCTAssertEqual(queue.position, 47.25)
  }

  func testRestoreSkipsRemovedSongsAndKeepsNewEntriesInTheirCurrentOrder() {
    let all = (0..<7).map { entry(1, $0) }
    let queue = QueueState(entries: [all[1], all[2], all[5], all[4], all[6], all[0]], index: 1)
    let original = all.prefix(5).map(\.id)
    XCTAssertEqual(
      queue.orderingFuture(restoring: original),
      [all[1], all[2], all[0], all[4], all[5], all[6]])
  }

  func testMixingALargePlaylistRetainsEveryOccurrence() {
    let songs = (0..<7790).map { entry($0 % 79, $0 % 17) }
    let identities = Set(songs.map(\.id))
    let samples = ProcessInfo.processInfo.environment["MEASURE_QUEUE_SHUFFLE"] == "1" ? 30 : 1
    var baseline: [Double] = []
    var variety: [Double] = []
    var restored: [Double] = []
    let canonical = songs.map(\.id)
    var collisions = 0
    for sample in 0..<samples {
      for mixing in sample.isMultiple(of: 2) ? [true, false] : [false, true] {
        let start = ProcessInfo.processInfo.systemUptime
        let result = mixing ? songs.shuffledSongs() : songs.shuffled()
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        XCTAssertEqual(result.count, songs.count)
        XCTAssertEqual(Set(result.map(\.id)), identities)
        if mixing {
          XCTAssertEqual(adjacencies(result), 0)
          variety.append(elapsed)
          let queue = QueueState(entries: [songs[0]] + result.filter { $0.id != songs[0].id })
          let before = ProcessInfo.processInfo.systemUptime
          let original = queue.orderingFuture(restoring: canonical)
          restored.append((ProcessInfo.processInfo.systemUptime - before) * 1000)
          XCTAssertEqual(original.map(\.id), canonical)
        } else {
          collisions += adjacencies(result)
          baseline.append(elapsed)
        }
      }
    }
    if samples > 1 {
      for (name, times) in [
        ("random", baseline.sorted()), ("mix", variety.sorted()), ("restore", restored.sorted()),
      ] {
        print(
          "SHUFFLE \(name) n=\(samples) p50_ms=\(times[samples / 2]) p95_ms=\(times[samples * 95 / 100])"
        )
      }
      print("SHUFFLE same_artist_pairs baseline=\(collisions) mixed=0")
    }
  }

  func testArtistIdentityTakesPriorityOverDisplayName() {
    let names = ["North", "NORTH", "North featuring June", "June", "June"]
    let songs = names.enumerated().map { index, name in
      var song = MusicItem.fixtureTracks[0]
      song.artistCredits = [MusicCredit(id: index < 3 ? "north" : "june", name: name)]
      return QueueEntry(song)
    }
    var rng = Seed(value: 19)
    let mix = songs.shuffledSongs(from: 0, using: &rng)
    XCTAssertEqual(
      mix.compactMap { $0.track.artistCredits?.first?.id },
      ["north", "june", "north", "june", "north"])
  }
}
