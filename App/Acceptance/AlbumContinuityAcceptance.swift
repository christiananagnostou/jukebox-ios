#if DEBUG && AUDIO_CLOCK_ACCEPTANCE && LIVE_MUSIC_ACCEPTANCE
  import AVFoundation
  import Foundation
  import UIKit

  @MainActor enum AlbumContinuityAcceptance {
    enum Measurement: String {
      case playerClocks = "real-music-album-player-clocks"
      case speaker = "real-music-album-continuity"
    }
    private enum Failure: Int, Error {
      case selection = 1
      case source
      case queue
      case interrupted
      case deadline
    }

    private struct Plan: Encodable {
      let runID: UUID
      let nonce: UUID
      let artist: String
      let album: String
      let edges: [AudioClockReference.AlbumEdges]?
      let catalogDurationsMS: [Int]?
    }
    private struct Track: Codable {
      var inserts = 0
      var ends = 0
      var samples = 0
      var firstMS: Int?
      var lastMS: Int?
      var firstTickMS: Int?
      var lastTickMS: Int?
      var itemDurationMS: Int?
      var endMediaMS: Int?
      var endTickMS: Int?
      var advanceTickMS: Int?
      var nextQueuedMS: Int?
      var firstAnchorMS: Int?
      var lastAnchorMS: Int?
      var backward = 0
      var forward = 0
      var stalls = 0
      var maxWaitMS = 0
      var nextReadyMS: Int?
      var remote = false
    }
    @MainActor private final class Observation {
      var tracks: [Track]
      var index: [UUID: Int] = [:]
      var visited: [Int] = []
      var observers: [NSObjectProtocol] = []
      var end = false
      var commands = 0
      var seeks = 0
      var unexpectedRoute = 0
      var queued = false
      var failure = 0
      var commandEvents: [[String: Any]] = []
      init(count: Int) { tracks = Array(repeating: Track(), count: count) }
    }
    private static func directory(_ id: UUID) -> URL {
      FileManager.default.temporaryDirectory.appendingPathComponent(
        "AlbumContinuity-" + id.uuidString, isDirectory: true)
    }
    static func clean(id: UUID) throws {
      let folder = directory(id)
      let files = FileManager.default
      guard files.fileExists(atPath: folder.path) else { return }
      let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
      guard info.isDirectory == true, info.isSymbolicLink == false else {
        throw ClientError.invalidResponse
      }
      let allowed = Set(["plan.json"] + (1...6).map { "edge-\($0)" })
      for file in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
        let value = try file.resourceValues(forKeys: [
          .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        ])
        guard allowed.contains(file.lastPathComponent), value.isRegularFile == true,
          value.isSymbolicLink == false, let size = value.fileSize, size <= 65_536
        else { throw ClientError.invalidResponse }
      }
      try files.removeItem(at: folder)
    }

    static func run(
      _ input: [String: String], measurement: Measurement, id: UUID, documents: URL,
      store: PlayerStore, native: NativePlayer
    ) async throws {
      guard Set(input.keys) == ["run_id", "nonce", "scenario", "deadline_unix_ms", "version"],
        input["scenario"] == measurement.rawValue, input["version"] == "1",
        input["run_id"].flatMap(UUID.init(uuidString:)) == id,
        let nonce = input["nonce"].flatMap(UUID.init(uuidString:)),
        let ms = input["deadline_unix_ms"].flatMap(Int64.init),
        store.active == nil, store.current == nil, native.measureAudioItem == nil,
        native.measureAudioItemBeforeInsertion == nil, native.measureCommand == nil
      else { throw ClientError.invalidResponse }
      let end = Date(timeIntervalSince1970: Double(ms) / 1_000)
      guard (150...1800).contains(end.timeIntervalSinceNow) else { throw Failure.deadline }
      let deadline = end.addingTimeInterval(-90)
      let current: @MainActor @Sendable () -> Bool = { !Task.isCancelled && Date.now < deadline }
      let folder = directory(id)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      let keptAwake = UIApplication.shared.isIdleTimerDisabled
      UIApplication.shared.isIdleTimerDisabled = true
      defer {
        UIApplication.shared.isIdleTimerDisabled = keptAwake
        try? clean(id: id)
      }

      var observation = Observation(count: 0)
      var stage = "selection"
      do {
        let service = try await TransportAcceptance.realMusicClient(isCurrent: current)
        try await service.verifyIdentity()
        let (root, album, songs) = try await selectAlbum(using: service, current: current)
        observation = Observation(count: songs.count)
        let edges: [AudioClockReference.AlbumEdges]?
        switch measurement {
        case .playerClocks: edges = nil
        case .speaker:
          stage = "reference"
          edges = try await references(service: service, root: root, songs: songs, current: current)
        }
        let durations =
          edges?.map(\.durationMS) ?? songs.map { Int(($0.duration * 1000).rounded()) }
        let total = Double(durations.reduce(0, +)) / 1000
        guard current(), deadline.timeIntervalSinceNow > total + 55 else { throw Failure.deadline }
        await store.enterFixture(service: service)
        guard await store.browser?.admitPlaybackLibrary(root) == true,
          store.queue.entries.isEmpty, let origin = store.playbackOrigin(library: root),
          !store.shuffleEnabled, store.repeatMode == .off, current()
        else { throw Failure.queue }
        store.quality(.high)
        let plan = Plan(
          runID: id, nonce: nonce, artist: String(album.artist.prefix(150)),
          album: String(album.title.prefix(150)), edges: edges,
          catalogDurationsMS: measurement == .playerClocks ? durations : nil)
        let encoded = try JSONEncoder().encode(plan)
        guard encoded.count <= 65_536 else { throw Failure.source }
        try encoded.write(to: folder.appendingPathComponent("plan.json"), options: .atomic)
        stage = "playback"
        try native.beginAudioClockOutput()
        defer {
          if let lease = store.transportAcceptanceLease() {
            _ = store.retireTransportAcceptance(owned: lease)
          }
          native.stop()
          native.endAudioClockOutput()
        }
        try await observe(
          observation, store: store, native: native, album: album,
          songs: songs, origin: origin, speakerEdges: edges, folder: folder,
          deadline: min(deadline, Date.now.addingTimeInterval(total + 70)))
        stage = "complete"
      } catch {
        observation.failure =
          (error as? Failure)?.rawValue
          ?? ((error as NSError).code == 0 ? -1 : (error as NSError).code)
      }
      let tracks = try JSONSerialization.jsonObject(with: JSONEncoder().encode(observation.tracks))
      var report: [String: Any] = [
        "run_id": id.uuidString, "nonce": nonce.uuidString,
        "scenario": measurement.rawValue,
        "stage": stage, "failure": observation.failure, "tracks": tracks,
        "visited": observation.visited,
        "natural_end": observation.end, "checked_queue": observation.queued,
        "commands": observation.commands,
        "seeks": observation.seeks, "route_errors": observation.unexpectedRoute,
      ]
      if measurement == .playerClocks { report["command_events"] = observation.commandEvents }
      try TransportControlFiles.publish(
        try JSONSerialization.data(withJSONObject: report),
        in: documents, runID: id)
      try await AudioClockAcceptance.retireAcknowledgedReport(
        in: documents, runID: id, nonce: nonce, deadline: end.addingTimeInterval(-45))
    }

    private static func references(
      service: JellyfinClient, root: String, songs: [MusicItem],
      current: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> [AudioClockReference.AlbumEdges] {
      var edges: [AudioClockReference.AlbumEdges] = []
      for song in songs {
        guard current() else { throw Failure.deadline }
        let media = try await service.media(
          library: root, trackID: song.id, quality: .original, isCurrent: current)
        guard media.quality == .original, media.timeOrigin == 0 else { throw Failure.source }
        let response = try await LiveHTTP(maximumBytes: 64 * 1024 * 1024, resourceTimeout: 50)
          .send(media.upstreamRequest)
        guard current(), response.status == 200 else { throw Failure.source }
        let data = response.data
        let edge = try await Task.detached(priority: .utility) {
          try AudioClockReference.albumEdges(data)
        }.value
        guard abs(Double(edge.durationMS) / 1000 - song.duration) < 2 else { throw Failure.source }
        edges.append(edge)
      }
      return edges
    }

    private static func mediaMilliseconds(_ seconds: Double) -> Int? {
      guard seconds.isFinite, seconds > 0, seconds <= 7200 else { return nil }
      return Int((seconds * 1000).rounded())
    }

    private static func selectAlbum(
      using client: JellyfinClient, current: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> (String, MusicItem, [MusicItem]) {
      guard let root = try await client.musicLibraries(refresh: true).first?.id else {
        throw Failure.selection
      }
      var albums: [MusicItem] = []
      var seen = Set<String>()
      var offset = 0
      for _ in 0..<6 {
        guard current() else { throw Failure.deadline }
        let page = try await client.catalogPage(
          CatalogQuery(library: root, category: .albums, offset: offset))
        albums += page.items.filter { $0.kind == "MusicAlbum" && seen.insert($0.id).inserted }
        offset += page.rawCount
        if page.rawCount < 40 { break }
      }
      let candidates = albums.filter { $0.duration == 0 || (150...930).contains($0.duration) }
        .sorted { abs($0.duration - 650) < abs($1.duration - 650) }
      var fallback: (String, MusicItem, [MusicItem])?
      for album in candidates.prefix(80) {
        guard current() else { throw Failure.deadline }
        let tracks = try await client.albumTracks(library: root, album: album.id)
        guard (3...7).contains(tracks.count), Set(tracks.map(\.id)).count == tracks.count,
          tracks.allSatisfy({ $0.kind == "Audio" && (48...540).contains($0.duration) }),
          tracks.reduce(0, { $0 + $1.duration }) <= 900
        else { continue }
        if tracks.count >= 4 { return (root, album, tracks) }
        if fallback == nil { fallback = (root, album, tracks) }
      }
      if let fallback { return fallback }
      throw Failure.selection
    }

    private static func observe(
      _ o: Observation, store: PlayerStore, native: NativePlayer, album: MusicItem,
      songs: [MusicItem],
      origin: PlaybackOrigin, speakerEdges: [AudioClockReference.AlbumEdges]?, folder: URL,
      deadline: Date
    ) async throws {
      let ids = songs.map(\.id)
      let epoch = ProcessInfo.processInfo.systemUptime
      let clockOnly = speakerEdges == nil
      let receive = native.onEvent
      let remote = native.onRemote
      native.measureAudioItemBeforeInsertion = { item, prepared in
        guard let i = ids.firstIndex(of: prepared.entry.track.id),
          prepared.entry.libraryID == origin.library,
          prepared.authority?.library == origin.library, prepared.source.quality == .high,
          prepared.source.timeOrigin == 0, item.audioMix == nil
        else { throw Failure.source }
        o.index[prepared.entry.id] = i
        o.tracks[i].inserts += 1
        o.tracks[i].remote = !prepared.source.url.isFileURL
        let token = NotificationCenter.default.addObserver(
          forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak item] _ in
          MainActor.assumeIsolated {
            o.tracks[i].ends += 1
            if clockOnly {
              o.tracks[i].endTickMS = Int(
                ((ProcessInfo.processInfo.systemUptime - epoch) * 1000).rounded())
              if let item { o.tracks[i].endMediaMS = mediaMilliseconds(item.currentTime().seconds) }
            }
          }
        }
        o.observers.append(token)
      }
      native.onEvent = { event in
        switch event {
        case .advanced(let id):
          if let i = o.index[id] {
            o.visited.append(i)
            if clockOnly {
              o.tracks[i].advanceTickMS = Int(
                ((ProcessInfo.processInfo.systemUptime - epoch) * 1000).rounded())
            }
          }
        case .finished(let id):
          if o.index[id] == ids.count - 1 { o.end = true }
        case .seekCompleted: o.seeks += 1
        default: break
        }
        receive?(event)
      }
      native.onRemote = { action in
        o.commands += 1
        remote?(action)
      }
      if clockOnly {
        native.measureCommand = { action, origin in
          guard o.commandEvents.count < 8 else { return }
          let name: String =
            switch action {
            case .play: "play"
            case .pause: "pause"
            case .toggle: "toggle"
            case .previous: "previous"
            case .next: "next"
            case .seek: "seek"
            }
          o.commandEvents.append([
            "action": name, "origin": origin.rawValue, "track": o.visited.last ?? -1,
            "tick_ms": Int(((ProcessInfo.processInfo.systemUptime - epoch) * 1000).rounded()),
          ])
        }
      }
      defer {
        native.onEvent = receive
        native.onRemote = remote
        native.measureAudioItemBeforeInsertion = nil
        native.measureCommand = nil
        for token in o.observers { NotificationCenter.default.removeObserver(token) }
      }
      store.playAlbum(album, origin: origin)
      var previous: (index: Int, media: Double, wall: Double)?
      var waitingSince: Double?
      var signalled = Set<Int>()
      while !Task.isCancelled, Date.now < deadline {
        if !o.queued, !store.queue.entries.isEmpty {
          guard store.queue.entries.map(\.track.id) == ids,
            store.queue.entries.allSatisfy({ $0.libraryID == origin.library })
          else { throw Failure.queue }
          o.queued = true
        }
        if o.end, o.tracks.last?.ends == 1 { return }
        guard store.phase != .failed, o.commands == 0 else { throw Failure.interrupted }
        let readout = native.queueReadout
        let wall = ProcessInfo.processInfo.systemUptime
        if let occurrence = readout.occurrence, let i = o.index[occurrence],
          !readout.preparing, !readout.seeking, readout.absoluteSeconds.isFinite
        {
          let pos = readout.absoluteSeconds
          let media = Int((pos * 1000).rounded())
          let advancing = readout.timeControlStatus == AVPlayer.TimeControlStatus.playing.rawValue
          if previous?.index != i { waitingSince = nil }
          if advancing {
            if clockOnly {
              let tick = Int(((wall - epoch) * 1000).rounded())
              if o.tracks[i].firstTickMS == nil { o.tracks[i].firstTickMS = tick }
              o.tracks[i].lastTickMS = tick
              if let duration = mediaMilliseconds(readout.duration) {
                o.tracks[i].itemDurationMS = duration
              }
            }
            o.tracks[i].samples += 1
            if o.tracks[i].firstMS == nil { o.tracks[i].firstMS = media }
            if media >= 200 {
              let anchor = Int(((wall - epoch - pos) * 1000).rounded())
              if o.tracks[i].firstAnchorMS == nil { o.tracks[i].firstAnchorMS = anchor }
              o.tracks[i].lastAnchorMS = anchor
            }
            if let old = previous, old.index == i {
              if pos < old.media - 0.25 { o.tracks[i].backward += 1 }
              if pos - old.media > wall - old.wall + 0.35 { o.tracks[i].forward += 1 }
            }
            if !native.audioClockOutputEnabled
              || (speakerEdges != nil
                && (AudioClockRoute.current != AudioClockRoute.speaker
                  || AVAudioSession.sharedInstance().outputVolume <= 0))
            {
              o.unexpectedRoute += 1
            }
            previous = (i, pos, wall)
            waitingSince = nil
            o.tracks[i].lastMS = media
          } else if o.tracks[i].samples > 0 {
            if waitingSince == nil {
              waitingSince = wall
              o.tracks[i].stalls += 1
            }
            if let start = waitingSince {
              o.tracks[i].maxWaitMS = max(
                o.tracks[i].maxWaitMS, Int(((wall - start) * 1000).rounded()))
            }
          }
          if i + 1 < ids.count {
            if clockOnly, o.tracks[i].nextQueuedMS == nil,
              store.queue.entries.indices.contains(i + 1),
              readout.queued.contains(store.queue.entries[i + 1].id)
            {
              o.tracks[i].nextQueuedMS = media
            }
            if o.tracks[i].nextReadyMS == nil, store.queue.entries.indices.contains(i + 1),
              readout.ready.contains(store.queue.entries[i + 1].id)
            {
              o.tracks[i].nextReadyMS = media
            }
            if let speakerEdges, speakerEdges[i].durationMS - media <= 20_000,
              signalled.insert(i + 1).inserted
            {
              try Data().write(
                to: folder.appendingPathComponent("edge-\(i + 1)"), options: .withoutOverwriting)
            }
          }
        }
        try await Task.sleep(for: .milliseconds(100))
      }
      throw Failure.deadline
    }
  }
#endif
