import Foundation

struct PlaybackReport: Sendable {
  enum Event: String, Sendable {
    case start = "Sessions/Playing"
    case progress = "Sessions/Playing/Progress"
    case stop = "Sessions/Playing/Stopped"
  }

  let item: String
  let occurrence: UUID
  var event: Event = .start
  var position: Double
  var paused = false
  var failed = false
  private(set) var session = UUID().uuidString.replacingOccurrences(of: "-", with: "")
  private(set) var sourceID: String?
  private var duration: Double?
  private(set) var method = "DirectPlay"

  init(item: String, occurrence: UUID, position: Double, source: MediaSource?) {
    self.item = item
    self.occurrence = occurrence
    self.position = position
    bind(source)
  }

  mutating func bind(_ source: MediaSource?) {
    guard let source else { return }
    duration = source.serverDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    let query = URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func field(_ key: String) -> String? {
      query.first { $0.name.lowercased() == key }?.value
    }
    sourceID = field("mediasourceid").flatMap { JellyfinID.valid($0) ? $0 : nil }
    if let id = field("playsessionid"), JellyfinID.valid(id) { session = id }
    method = source.serverTimeSeek || source.quality != .original || field("static") == "false"
      ? "Transcode" : "DirectPlay"
  }

  var ticks: Int64 {
    guard position.isFinite, position > 0,
      position < Double(Int64.max / 10_000_000)
    else { return 0 }
    return Int64((min(position, duration ?? position) * 10_000_000).rounded())
  }
}

extension JellyfinClient {
  func sendPlayback(_ report: PlaybackReport) async throws {
    var payload: [String: Any] = [
      "ItemId": report.item, "PositionTicks": report.ticks,
      "PlaylistItemId": report.occurrence.uuidString, "PlaySessionId": report.session,
    ]
    payload["MediaSourceId"] = report.sourceID
    if report.event == .stop {
      payload["Failed"] = report.failed
    } else {
      payload["IsPaused"] = report.paused
      payload["CanSeek"] = true
      payload["PlayMethod"] = report.method
    }
    _ = try await request(
      report.event.rawValue, body: payload, transportOverride: playbackReportTransport)
  }
}

@MainActor final class JellyfinPlayback {
  private let client: JellyfinClient
  private var current: PlaybackReport?
  private var lastProgress = ContinuousClock.now
  private var pending: [PlaybackReport] = []
  private var worker: Task<Void, Never>?
  private var retired = false
  private(set) var failures = 0

  init(_ client: JellyfinClient) { self.client = client }

  func needsStart(_ occurrence: UUID) -> Bool {
    current?.occurrence != occurrence || current?.paused == true
  }

  func playing(
    _ item: String, occurrence: UUID, at position: Double, source: MediaSource?,
    now: ContinuousClock.Instant = .now
  ) {
    guard !retired, JellyfinID.valid(item), position.isFinite, position >= 0 else { return }
    if var previous = current, previous.occurrence == occurrence, previous.item == item {
      let session = previous.session
      previous.bind(source)
      current = previous
      let repositioned = session != previous.session || abs(previous.position - position) > 1
      observe(occurrence, at: position, paused: false, seek: repositioned, now: now)
      return
    }
    stop()
    let report = PlaybackReport(item: item, occurrence: occurrence, position: position, source: source)
    current = report
    lastProgress = now
    enqueue(report)
  }

  func observe(
    _ occurrence: UUID, at position: Double, paused: Bool? = nil, seek: Bool = false,
    now: ContinuousClock.Instant = .now
  ) {
    guard var report = current, occurrence == report.occurrence,
      position.isFinite, position >= 0 else { return }
    let changed = paused != nil && paused != report.paused
    report.paused = paused ?? report.paused
    report.position = position
    current = report
    guard changed || seek || (!report.paused && now - lastProgress >= .seconds(10)) else { return }
    lastProgress = now
    report.event = .progress
    enqueue(report)
  }

  func stop(_ occurrence: UUID? = nil, at final: Double? = nil, failed: Bool = false) {
    guard var report = current, occurrence == nil || report.occurrence == occurrence else { return }
    current = nil
    if let final, final.isFinite, final >= 0 { report.position = final }
    report.failed = failed
    report.event = .stop
    enqueue(report)
  }

  func retire() {
    retired = true
    stop()
  }

  private func enqueue(_ report: PlaybackReport) {
    if pending.last?.event == .progress { pending.removeLast() }
    if pending.count >= 8 {
      pending.removeFirst()
      if pending.first?.event == .stop { pending.removeFirst() }
    }
    pending.append(report)
    guard worker == nil else { return }
    worker = Task(priority: .utility) {
      while !pending.isEmpty {
        let next = pending.removeFirst()
        do { try await client.sendPlayback(next) }
        catch { failures += 1 }
      }
      worker = nil
    }
  }

  func flush() async { await worker?.value }
}
