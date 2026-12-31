import Foundation
import Observation

struct PlaybackClock: Sendable {
  var preparationTimeout: Duration = .seconds(15)
  var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  var now: @Sendable () -> Date = { Date() }
  var sleepUntil: @Sendable (Date) async throws -> Void = { deadline in
    while deadline.timeIntervalSinceNow > 0 {
      try await Task.sleep(for: .seconds(deadline.timeIntervalSinceNow))
    }
  }
}

@MainActor @Observable final class PlayerStore {
  private(set) var connections: [Connection] = []
  private(set) var session = AccountSession.opening
  var active: Connection? {
    guard case .signedIn(let connection, _) = session else { return nil }
    return connection
  }
  var browser: MusicBrowser? {
    guard case .signedIn(_, let browser) = session else { return nil }
    return browser
  }
  private(set) var queue = QueueState() {
    didSet {
      let changed = queue.membershipRevision != oldValue.membershipRevision
      if changed || queue.index != oldValue.index {
        if let occurrence = banner?.occurrence, queue.current?.id != occurrence { banner = nil }
        lastAddition = nil
        if sleepStop?.applies(to: queue, previous: oldValue) == false { sleepStop = nil }
      }
      if changed {
        if let localRecord, queue.current.map({ localRecord.occurrences.contains($0.id) }) != true,
          !queue.entries.contains(where: { localRecord.occurrences.contains($0.id) }) {
          self.localRecord = nil
        }
        failedPair = nil
      }
      if changed || (queue.index != oldValue.index && queue.current?.track.albumID != oldValue.current?.track.albumID) {
        continuation = nil
      }
      if changed, let offlineQueue, queue.membershipRevision != offlineQueue.playable.membershipRevision {
        self.offlineQueue = nil
      }
      if changed || queue.playlistID != oldValue.playlistID {
        queueContents = QueueContents(queue, account: active == nil ? nil : epoch)
      }
      if queue.index != oldValue.index { queueIndex = queue.index }
      if queue.quality != oldValue.quality { streamQuality = queue.quality }
      if (changed || queue.index != oldValue.index) && queue.current != oldValue.current {
        let newOccurrence = queue.current?.id != current?.id
        if newOccurrence { listeningProgress = .counting(seconds: 0, start: .new) }
        current = queue.current
        if newOccurrence { updatePlaybackWait(newOccurrence: true) }
        playerContentRevision = UUID()
      }
    }
  }
  private(set) var queueContents = QueueContents()
  struct QueueAddition: Equatable {
    let revision: UUID
    let range: Range<Int>
    let next: Bool
    var canUndo: Bool { range.lowerBound > 0 }
  }
  private(set) var lastAddition: QueueAddition?
  private(set) var current: QueueEntry?
  private(set) var queueIndex = 0
  private(set) var streamQuality = StreamQuality.original
  private(set) var playerContentRevision = UUID()
  private var restoringQueue: QueueRestoration?
  var hasRemainingQueue: Bool { restoringQueue != nil }
  private(set) var queueRestoreFailed = false
  @ObservationIgnored private var offlineQueue: OfflineQueue?
  private var queueCheckpoint: QueueState {
    restoringQueue?.checkpoint(queue) ?? offlineQueue?.checkpoint(queue, playing: playing) ?? queue
  }
  private var successorPreparation: SuccessorPreparation?
  var nextRequiresRetry: Bool {
    guard let successorPreparation, case .failed = successorPreparation.phase else { return false }
    let next = queueIndex + 1
    guard queueContents.entries.indices.contains(next) else { return false }
    return successorPreparation.occurrence == queueContents.entries[next].id
  }
  typealias RepeatMode = QueueState.RepeatMode
  private(set) var repeatMode: RepeatMode = .off
  private(set) var shuffleEnabled = false
  @ObservationIgnored private var canonicalQueueOrder: [UUID] = []
  private(set) var sleepTimerDeadline: Date?
  private var sleepStop: SleepStop?
  enum SleepTimerEnd { case song, album }
  var sleepTimerEnd: SleepTimerEnd? { sleepStop.map { $0.album == nil ? .song : .album } }
  @ObservationIgnored private var sleepTimerID = UUID()
  @ObservationIgnored private var sleepTimerTask: Task<Void, Never>?
  private let clock: PlaybackClock
  private(set) var nativeDuration: Double?
  private(set) var sourceDuration: Double?
  private(set) var seekableEnd: Double?
  private var seekPresentation: (occurrence: UUID, request: UUID, position: Double)?
  private(set) var phase: PlayerPhase = .paused {
    didSet { updatePlaybackWait() }
  }
  private(set) var playbackWaitStarted: ContinuousClock.Instant?
  private func updatePlaybackWait(newOccurrence: Bool = false) {
    if current != nil, phase == .preparing || phase == .waiting {
      if newOccurrence || playbackWaitStarted == nil { playbackWaitStarted = .now }
    } else {
      playbackWaitStarted = nil
    }
  }
  private(set) var catalogLayout = CatalogLayout.grid
  var selectionHapticsEnabled: Bool { browser?.selectionHapticsEnabled ?? false }
  @ObservationIgnored private var devicePreferenceRevision: UInt64 = 0
  @ObservationIgnored private var browseRevision: UInt64 = 0
  func setCatalogLayout(_ layout: CatalogLayout) {
    guard layout != catalogLayout else { return }
    catalogLayout = layout
    devicePreferenceRevision += 1
    let revision = devicePreferenceRevision
    Task { try? await storage.saveCatalogLayout(layout, revision: revision) }
  }
  private func restoreCatalogLayout() async {
    let revision = devicePreferenceRevision
    let layout = try? await storage.catalogLayout(migratingFeedbackFor: connections.first?.id)
    if devicePreferenceRevision == revision { catalogLayout = layout ?? .grid }
  }
  private(set) var busy = false
  private var banner: (id: UUID, message: String, occurrence: UUID?)?
  private var currentPlaybackError: Bool {
    guard let occurrence = banner?.occurrence else { return false }
    return current?.id == occurrence && !macSelected
  }
  var visibleError: (id: UUID, message: String)? {
    guard let banner, banner.occurrence == nil || canRetryPlaybackError else { return nil }
    return (banner.id, banner.message)
  }
  var canRetryPlaybackError: Bool { currentPlaybackError && phase == .failed }
  private(set) var error: String? {
    get { banner?.message }
    set { banner = newValue.map { (UUID(), $0, nil) } }
  }
  private(set) var lastPlaybackFailure: PlaybackFailure?
  var playbackBannerFailure: PlaybackFailure? {
    guard currentPlaybackError, lastPlaybackFailure?.id == banner?.id else { return nil }
    return lastPlaybackFailure
  }
  private typealias CoverKey = ArtworkCache.Key
  private let covers = ArtworkCache()
  @ObservationIgnored private var refreshingCovers: (scope: UUID, task: Task<CoverRefresh, Error>)?
  private let artworkTone: @Sendable (Data) async -> ArtworkTone?
  private let prepareCover: @Sendable (Data) async -> Data?
  @ObservationIgnored private var playCommandRevision: UInt64 = 0
  @ObservationIgnored private var removingSavedConnection = false
  var pendingSignOut: String? {
    guard case .ending(let account, _) = session else { return nil }
    return account.id
  }
  private struct LibraryOwner: Sendable {
    let account: UUID
    let library: String?
    let root: UUID?
  }
  @ObservationIgnored private var libraryOwners: [String: UUID] = [:]
  @ObservationIgnored private let coverRequests = QueryCache<CoverKey, Data?>(capacity: 0)
  private var preparation = PlaybackPreparation.idle
  fileprivate struct LocalRecord {
    let origin: PlaybackOrigin
    let pair: AlbumPair?
    let occurrences: Set<UUID>
  }
  private var localRecord: LocalRecord?
  func isPlayingRecord(origin: PlaybackOrigin) -> Bool {
    guard let localRecord, localRecord.origin == origin, let current else { return false }
    return localRecord.occurrences.contains(current.id)
  }
  private var failedPair: (pair: AlbumPair, album: String)?
  private var continuation: AlbumContinuation?
  var showPlayer = false {
    didSet { if !showPlayer { requestedQueue = nil } }
  }
  var requestedQueue: UUID?
  func openQueue() {
    requestedQueue = queueContents.id
    showPlayer = true
  }
  private(set) var isFixture = false
  private(set) var isSample = false

  private struct SampleTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> HTTPReply { throw ClientError.forbidden }
  }

  static func sample() -> PlayerStore {
    let sample = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(), driver: SamplePlaybackDriver(), deviceID: "sample",
      authenticationTransport: SampleTransport(),
      factory: { _, _ in throw ClientError.forbidden })
    sample.isSample = true
    return sample
  }

  @ObservationIgnored private let diagnostics: DiagnosticSession
  @ObservationIgnored private var playbackDiagnostic: DiagnosticContext?
  @ObservationIgnored private var seekDiagnostic: DiagnosticContext?
  private let storage: LibraryStorage
  private let vault: any TokenVault
  private let driver: any PlaybackDriving
  private let deviceID: String
  private let authenticationTransport: any HTTPTransport
  private let factory: @Sendable (Connection, String) throws -> any MusicCatalogServing
  @ObservationIgnored private(set) var playbackReports: JellyfinPlayback?
  private(set) var desktop: LinkedDesktop?
  var transferCatalog: (any TransferCatalog)? { service as? any TransferCatalog }
  private var service: (any MusicCatalogServing)? {
    didSet {
      bookDownloads?.connected(to: service as? any MediaCatalogServing)
      desktop?.retire()
      desktop = nil
      playbackReports?.retire()
      playbackReports = (service as? JellyfinClient).map(JellyfinPlayback.init)
    }
  }
  private(set) var downloads: MusicDownloads?
  private(set) var bookDownloads: BookDownloads?
  @ObservationIgnored var musicTransfers: MusicTransferSession?
  var isOffline: Bool { service is OfflineCatalog }
  var mediaCatalog: (any MediaCatalogServing)? { service as? any MediaCatalogServing }
  var mediaStorage: CatalogSnapshotAccess? { active.flatMap(catalogAccess) }
  private func catalogAccess(_ connection: Connection) -> CatalogSnapshotAccess? {
    storageLease.map { CatalogSnapshotAccess(storage: storage, account: connection.id, lease: $0) }
  }
  private struct DiagnosticOwner: Equatable {
    let account: UUID
    let library: UUID?
  }
  @ObservationIgnored private var nativeDiagnosticOwner: DiagnosticOwner?
  @ObservationIgnored private var failureDiagnosticOwner: DiagnosticOwner?
  private var diagnosticOwner: DiagnosticOwner {
    DiagnosticOwner(account: epoch, library: browser?.scope)
  }
  private func clearPlaybackDiagnostics() {
    diagnostics.clearPlaybackTrace()
    lastPlaybackFailure = nil
    failureDiagnosticOwner = nil
  }
  private func recordPlaybackFailure(
    _ detail: ConnectionStepError, message: String, owner: DiagnosticOwner?, diagnostic: DiagnosticRecord? = nil
  ) {
    guard let owner, active != nil, owner == diagnosticOwner else {
      banner = (UUID(), message, current?.id)
      return
    }
    var captured = detail
    captured.playbackEvidence?.acceptedClock = queue.position
    let record =
      captured.nativeDiagnostic ?? diagnostic
      ?? playbackDiagnostic?.event(.playback, .failure(captured, stage: .native))
    let failure = PlaybackFailure(detail: captured, time: Date(), diagnostic: record)
    lastPlaybackFailure = failure
    failureDiagnosticOwner = owner
    banner = (failure.id, message, current?.id)
  }
  func playbackFailureReport(id: UUID, appVersion: String) -> String? {
    guard active != nil, failureDiagnosticOwner == diagnosticOwner,
      let failure = lastPlaybackFailure, failure.id == id
    else { return nil }
    return failure.report(appVersion: appVersion)
  }
  func playbackReport(for account: String, build: Int) -> String? {
    guard active?.id == account else { return nil }
    var lines = ["Jukebox playback • build \(build)"]
    if let entry = current, nativeDiagnosticOwner == diagnosticOwner {
      lines.append("state=\(phase.rawValue) accepted_s=\(PlaybackEvidence.number(queue.position))"
        + " displayed_s=\(PlaybackEvidence.number(playbackPosition))"
        + " duration_s=\(PlaybackEvidence.number(playbackDuration))")
      if var snapshot = driver.playbackSnapshot(for: entry.id) {
        snapshot.acceptedClock = queue.position
        lines.append(snapshot.fields)
      }
    }
    lines += diagnostics.playbackTrace()
    if failureDiagnosticOwner == diagnosticOwner, let failure = lastPlaybackFailure {
      lines.append("Latest failure\n" + failure.evidence)
    }
    return lines.count > 1 ? lines.joined(separator: "\n") : nil
  }
  @ObservationIgnored private var epoch = UUID()
  @ObservationIgnored private var playID = UUID()
  @ObservationIgnored private var playbackIntentID = UUID()
  @ObservationIgnored private var searchHistoryTask: Task<Void, Never>?
  @ObservationIgnored private var searchHistoryRevision: UInt64 = 0
  private var storageLease: UUID?
  private var saveRevision: UInt64 = 0
  @ObservationIgnored private var pendingIntent: PlaybackReplacement?
  @ObservationIgnored private var artworkTask: Task<Void, Never>?
  @ObservationIgnored private var artworkRequest = UUID()
  @ObservationIgnored private var recentTask: Task<Void, Never>?
  @ObservationIgnored private var recentOccurrence: UUID?
  @ObservationIgnored private var recentLoadID = UUID()
  @ObservationIgnored private var recentRevision: UInt64 = 0
  @ObservationIgnored private var listeningProgress = ListeningProgress.counting(seconds: 0, start: .new)
  @ObservationIgnored private var listeningMeter = ListeningMeter()
  private(set) var listeningRevision: UInt64 = 0
  @ObservationIgnored private var listeningWrite: Task<Void, Never>?
  private var lastSavedSecond = -1
  init(
    storage: LibraryStorage, vault: any TokenVault, driver: any PlaybackDriving, deviceID: String,
    clock: PlaybackClock = .init(), diagnostics: DiagnosticSession = .disabled,
    authenticationTransport: any HTTPTransport = LiveHTTP(),
    prepareCover: @escaping @Sendable (Data) async -> Data? = { $0 },
    artworkTone: @escaping @Sendable (Data) async -> ArtworkTone? = { _ in nil },
    factory: @escaping @Sendable (Connection, String) throws -> any MusicCatalogServing = {
      try JellyfinClient(connection: $0, token: $1, deviceID: "jukebox")
    }
  ) {
    self.clock = clock
    self.artworkTone = artworkTone
    self.prepareCover = prepareCover
    self.diagnostics = diagnostics
    self.storage = storage
    self.vault = vault
    self.driver = driver
    self.deviceID = deviceID
    self.authenticationTransport = authenticationTransport
    self.factory = factory
    driver.onEvent = { [weak self] event in self?.receive(event) }
  }
  var playing: Bool { phase == .playing }
  var playbackRequested: Bool { phase.requestsPlayback }
  var playbackPosition: Double {
    if let seekPresentation, seekPresentation.occurrence == current?.id {
      return seekPresentation.position
    }
    if playbackRequested, let pendingIntent, pendingIntent.target == current {
      return pendingIntent.position
    }
    return queue.position
  }
  var playbackDuration: Double? {
    current?.playbackDuration(
      nativeDuration: nativeDuration, sourceDuration: sourceDuration, position: queue.position)
  }
  var durationIsEstimated: Bool {
    nativeDuration == nil && sourceDuration == nil && playbackDuration != nil
  }
  var durationAccessibilityLabel: String {
    if nativeDuration != nil { return "Duration" }
    if sourceDuration != nil { return "Track duration reported by Jellyfin" }
    return "Estimated duration"
  }
  var seekUpperBound: Double {
    if let nativeDuration { return nativeDuration }
    let hint = sourceDuration ?? current?.track.duration ?? 0
    return max(1, hint.isFinite ? hint : 0, seekableEnd ?? 0, queue.position)
  }
  private func clearTimeline() {
    seekPresentation = nil
    nativeDuration = nil
    sourceDuration = nil
    seekableEnd = nil
  }
  func showError(_ message: String) { error = message }
  func dismissError() { error = nil }
  @discardableResult private func stopDriver(
    replacing replacement: PlaybackReplacement? = nil, reason: DiagnosticReason = .sourceRetired,
    preservingOccurrence: Bool = false
  ) -> UUID {
    if !preservingOccurrence { playbackReports?.stop(failed: phase == .failed) }
    let generation = epoch
    cancelAlbumPlay(reason: reason)
    playbackDiagnostic?.retire(reason)
    playbackDiagnostic = nil
    retireSuccessor(reason)
    seekDiagnostic?.retire(reason)
    seekDiagnostic = nil
    let request = replacement?.authority.replacement ?? UUID()
    playID = request
    playbackIntentID = playID
    pendingIntent = replacement
    preparation.cancel()
    clearTimeline()
    artworkRequest = UUID()
    artworkTask?.cancel()
    if let replacement, driver.prepareReplacement(replacement) { return request }
    guard epoch == generation, playID == request else { return request }
    driver.stop()
    return request
  }
  private func retire() {
    downloads?.retire()
    downloads = nil
    bookDownloads?.retire()
    bookDownloads = nil
    offlineQueue = nil
    cancelQueueRestoration()
    cancelSleepTimer()
    repeatMode = .off
    shuffleEnabled = false
    canonicalQueueOrder = []
    clearPlaybackDiagnostics()
    nativeDiagnosticOwner = nil
    #if DEBUG
      TransportCapture.shared.clear(retire: true)
    #endif
    searchHistoryTask?.cancel()
    searchHistoryTask = nil
    searchHistoryRevision = 0
    recentTask?.cancel()
    recentOccurrence = nil
    recentRevision = 0
    recentLoadID = UUID()
    flushListening()
    listeningMeter = ListeningMeter()
    listeningWrite?.cancel()
    listeningWrite = nil
    browser?.retire()
    session = .signedOut(suggested: nil)
    epoch = UUID()
    playID = UUID()
    phase = .paused
    showPlayer = false
    stopDriver(reason: .accountRetired)
    service = nil
    retireCovers(except: nil)
    covers.removeAll()
    libraryOwners = [:]
    queue = QueueState()
    storageLease = nil
    saveRevision = 0
    browseRevision = 0
    lastSavedSecond = -1
    error = nil
  }
  func bootstrap(autoConnect: Bool = true) async {
    guard case .opening = session, !busy else { return }
    busy = true
    let generation = epoch
    do {
      let saved = try await storage.connections()
      guard generation == epoch else { return }
      connections = saved
      await restoreCatalogLayout()
      guard generation == epoch else { return }
      busy = false
      guard autoConnect, let first = saved.first else {
        session = .signedOut(suggested: nil)
        return
      }
      guard first.server.supportsCredentials else {
        session = .recovery(.requiresHTTPS(first))
        return
      }
      await reconnect(first)
    } catch {
      guard generation == epoch else { return }
      busy = false
      session = .recovery(.savedAccounts)
    }
  }
  func retryAccountStartup() async {
    guard case .recovery(let reason) = session, !busy else { return }
    switch reason {
    case .savedAccounts:
      session = .opening
      await bootstrap()
    case .reconnect(let connection, _):
      await reconnect(connection)
    case .expired(let connection), .requiresHTTPS(let connection):
      session = .signedOut(suggested: connection)
    }
  }
  private func reconnect(_ connection: Connection) async {
    await activate(connection, restoringAtLaunch: true)
    await restoringQueue?.task?.value
  }
  func signIn(address: String, username: String, password: String)
    async
  {
    do {
      _ = try await signIn {
        let server = try ServerAddress(address)
        return try await authentication(for: server).password(
          username: username, password: password)
      }
    } catch is CancellationError {
    } catch {
      self.error = message(
        error is ConnectionStepError
          ? error : ConnectionStepError(step: .authentication, error: error))
    }
  }
  private func authentication(for server: ServerAddress) -> JellyfinAuthentication {
    JellyfinAuthentication(server: server, deviceID: deviceID, transport: authenticationTransport)
  }
  func serverInfo(for connection: Connection) async throws -> JellyfinServerInfo {
    let generation = epoch
    guard active?.id == connection.id, !isFixture else { throw CancellationError() }
    let info = try await authentication(for: connection.server).serverInfo()
    guard generation == epoch else { throw CancellationError() }
    return info
  }
  func signInCodeAvailability(on server: ServerAddress) async throws -> Bool? {
    try await authentication(for: server).signInCodeAvailability()
  }
  func signInWithQuickConnect(
    server: ServerAddress, pollInterval: Duration = .seconds(5),
    showCode: @MainActor @Sendable (QuickConnectCode) -> Void
  ) async throws {
    guard active == nil else { throw QuickConnectError.accountChanged }
    let account = try await signIn {
      try await authentication(for: server).quickConnect(pollInterval: pollInterval, showCode: showCode)
    }
    guard active?.id == account.id else { throw ClientError.unavailable }
  }
  var canApproveQuickConnect: Bool { active != nil && service is any QuickConnectAuthorizing }
  func approveQuickConnect(_ code: QuickConnectCode, for account: Connection) async throws {
    guard !busy, active?.id == account.id, let authorizer = service as? any QuickConnectAuthorizing
    else { throw QuickConnectError.accountChanged }
    let generation = epoch
    try Task.checkCancellation()
    try await authorizer.authorizeQuickConnect(code) { [weak self] in
      self?.epoch == generation && self?.active?.id == account.id
    }
    try Task.checkCancellation()
    guard generation == epoch, active?.id == account.id else {
      throw QuickConnectError.accountChanged
    }
  }
  private func signIn(_ authenticate: () async throws -> (Connection, String)) async throws
    -> Connection
  {
    guard !busy, !removingSavedConnection, pendingSignOut == nil else { throw CancellationError() }
    busy = true
    error = nil
    let generation = epoch
    var step = ConnectionStepError.Step.authentication
    do {
      let (connection, token) = try await authenticate()
      try Task.checkCancellation()
      guard generation == epoch else { throw CancellationError() }
      step = .secureStorage
      try await vault.write(token, account: connection.id)
      guard generation == epoch else { throw CancellationError() }
      try await vault.erase(account: deniedSignInKey(connection.id))
      guard generation == epoch else { throw CancellationError() }
      if active == nil, let prior = connections.first, prior.id != connection.id {
        try await forgetDesktop(for: prior.id)
        guard generation == epoch else { throw CancellationError() }
      }
      step = .savedConnection
      let saved = [connection] + connections.filter { $0.id != connection.id }
      try await storage.saveConnections(saved)
      guard generation == epoch else { throw CancellationError() }
      connections = saved
      try Task.checkCancellation()
      busy = false
      await activate(connection)
      return connection
    } catch {
      guard generation == epoch else { throw CancellationError() }
      busy = false
      try Task.checkCancellation()
      if step == .authentication { throw error }
      throw ConnectionStepError(step: step, error: error)
    }
  }
  func activate(_ connection: Connection) async {
    await activate(connection, restoringAtLaunch: false)
  }
  private func activate(_ connection: Connection, restoringAtLaunch: Bool) async {
    guard !busy, !removingSavedConnection, pendingSignOut == nil else { return }
    busy = true
    var generation = epoch
    var intent = playID
    var revision = saveRevision
    let playCommand = playCommandRevision
    var step = ConnectionStepError.Step.identity
    defer { if epoch == generation { busy = false } }
    do {
      let opening: HomeOpening?
      if restoringAtLaunch {
        let home = await storage.homeOpening(account: connection.id)
        guard generation == epoch else { return }
        session = .reconnecting(connection, home)
        opening = home
      } else {
        opening = nil
      }
      try connection.server.requireCredentialTransport()
      step = .secureStorage
      let credential = try await vault.read(account: connection.id)
      guard generation == epoch else { return }
      let denied = try await vault.read(account: deniedSignInKey(connection.id)) == "denied"
      guard generation == epoch else { return }
      if denied {
        if credential != nil {
          try await vault.erase(account: connection.id)
          guard generation == epoch else { return }
        }
        if active?.id == connection.id {
          persist()
          retire()
          generation = epoch
          try? await storage.retire(account: connection.id, erase: false)
          guard generation == epoch else { return }
        }
        if active == nil {
          session = .recovery(.expired(connection))
        } else {
          error = message(ClientError.unauthorized)
        }
        return
      }
      guard let token = credential else { throw ClientError.unauthorized }
      try Task.checkCancellation()
      var api = try factory(connection, token)
      step = .identity
      let reconnecting = isOffline && active == connection
      let reconnectingPlayback = reconnecting && playing
      async let inventoryRead: DownloadInventory? =
        reconnecting ? nil : (try? await storage.downloadInventory(account: connection.id))
      var admitted = connection
      var inventory: DownloadInventory?
      do {
        try await api.verifyIdentity()
        admitted.requiresOnlineVerification = nil
        inventory = await inventoryRead
      } catch {
        guard restoringAtLaunch, connection.requiresOnlineVerification != true,
          OfflineCatalog.allowsFallback(error), let saved = await inventoryRead
        else { throw error }
        inventory = saved
        api = OfflineCatalog(saved.collections)
      }
      try Task.checkCancellation()
      guard generation == epoch, playCommand == playCommandRevision, playID == intent,
        playbackRequested || saveRevision == revision
      else { return }
      if reconnectingPlayback {
        guard playing, let current, let downloads, let online = api as? any OriginalSongDownloading
        else { return }
        step = .restoration
        try await reconnectDownload(current, using: online, connection: connection, downloads: downloads)
        return
      }
      if active != nil {
        step = .savingQueue
        pause()
        intent = playID
        revision = saveRevision + 1
        try await saveNow()
      }
      try Task.checkCancellation()
      guard generation == epoch, playCommand == playCommandRevision, !playbackRequested,
        playID == intent, saveRevision == revision
      else { return }
      step = .restoration
      let restored: (ready: QueueState, remainder: QueueState?)?
      if restoringAtLaunch || (reconnecting && canDiscardUnreadableQueue) {
        restored = nil
      } else {
        let saved = try await storage.restore(account: connection.id) ?? QueueState()
        restored = try await saved.restoredForPlayback(using: api)
      }
      let home: HomeOpening
      if let opening { home = opening }
      else { home = await storage.homeOpening(account: connection.id) }
      if reconnecting { inventory = try? await storage.downloadInventory(account: connection.id) }
      try Task.checkCancellation()
      guard generation == epoch, playCommand == playCommandRevision, !playbackRequested,
        playID == intent, saveRevision == revision
      else { return }
      let saved = [admitted] + connections.filter { $0.id != connection.id }
      step = .savedConnection
      if saved != connections { try await storage.saveConnections(saved) }
      guard generation == epoch else { return }
      let lease = await storage.lease(account: connection.id)
      guard generation == epoch else { return }
      if let prior = active ?? connections.first, prior.id != connection.id {
        step = .secureStorage
        try await forgetDesktop(for: prior.id)
        guard generation == epoch else { return }
      }
      retire()
      generation = epoch
      isFixture = false
      storageLease = lease
      installBrowser(
        api, connection: admitted, home: home, inventory: inventory,
        restoringAtLaunch: restoringAtLaunch)
      if let restored {
        installRestoredQueue(restored)
      } else {
        restoringQueue = QueueRestoration(QueueState(), stage: .reading(connection.id))
        retryQueueRestoration()
      }
      connections = saved
      #if DEBUG
        Self.transportActivationReceipt?.accept(
          store: self, lease: TransportAcceptanceLease(epoch: epoch, intent: playID))
      #endif
    } catch {
      guard generation == epoch else { return }
      if error as? ClientError == .forbidden, step == .identity,
        let index = connections.firstIndex(where: { $0.id == connection.id })
      {
        let current = active?.id == connection.id
        if current {
          persist()
          retire()
          generation = epoch
        }
        connections[index].requiresOnlineVerification = true
        let blocked = connections[index]
        var detail = ConnectionStepError(step: step, error: error)
        var recovery = AccountRecovery.reconnect(blocked, detail)
        do {
          try await storage.saveConnections(connections)
        } catch {
          guard generation == epoch else { return }
          do {
            try await recordDenialBeforeErasingToken(for: blocked.id)
            recovery = .expired(blocked)
          } catch {
            detail = ConnectionStepError(step: .secureStorage, error: error)
            recovery = .reconnect(blocked, detail)
          }
        }
        guard generation == epoch else { return }
        if current {
          try? await storage.retire(account: connection.id, erase: false)
          guard generation == epoch else { return }
        }
        if restoringAtLaunch || current {
          session = .recovery(recovery)
        } else {
          self.error = message(detail)
        }
        return
      }
      if !restoringAtLaunch && (Task.isCancelled || error is CancellationError) { return }
      if error as? ClientError == .forbidden, isOffline, active == connection {
        browser?.rejectAuthorization(error)
      }
      if error as? ClientError == .unauthorized {
        if active?.id == connection.id {
          await logout(ifCurrent: generation)
          return
        }
        do {
          try await eraseCredentials(for: connection.id)
          guard generation == epoch else { return }
          try await storage.removeSavedConnection(account: connection.id)
          guard generation == epoch else { return }
          connections.removeAll { $0.id == connection.id }
          if restoringAtLaunch {
            session = .recovery(.expired(connection))
            return
          }
        } catch {
          guard generation == epoch else { return }
          if restoringAtLaunch {
            session = .recovery(
              .reconnect(connection, ConnectionStepError(step: .secureStorage, error: error)))
            return
          }
          self.error =
            "This saved sign-in has expired. Open its connection details to finish removing it."
          return
        }
      }
      let detail = ConnectionStepError(step: step, error: error)
      if restoringAtLaunch {
        session = .recovery(.reconnect(connection, detail))
      } else {
        self.error = message(detail)
      }
    }
  }
  private func reconnectDownload(
    _ entry: QueueEntry, using api: any OriginalSongDownloading, connection: Connection,
    downloads: MusicDownloads
  ) async throws {
    let unchanged = playbackGuard()
    let preferences = try await storage.catalogPreferences(account: connection.id)
    guard unchanged() else { return }
    let model = makeBrowser(api, connection: connection, preferences: preferences)
    var denied: ClientError?
    model.authorizationFailed = { denied = $0 }
    do {
      try await model.prepareSavedQueueLibraries()
    } catch {
      throw denied ?? error
    }
    guard unchanged() else { return }
    let libraries = Set(model.libraries.map(\.id))
    var saved = queueCheckpoint
    let removed = Set(saved.entries.compactMap {
      $0.libraryID.map(libraries.contains) == true ? nil : $0.id
    })
    if !removed.isEmpty { saved.remove(removed) }
    var restored = try await saved.restoredForPlayback(using: api)
    guard unchanged() else { return }
    func locallyAvailable(_ item: QueueEntry) async throws -> Bool {
      guard let library = item.libraryID else { return false }
      return try await downloads.source(item.track, library: library) != nil
    }
    var keep: UUID?
    if let next = restored.ready.lookahead(repeating: repeatMode), driver.hasPrepared(next.id),
      try await locallyAvailable(next) { keep = next.id }
    let available = try await locallyAvailable(entry)
    guard unchanged(), driver.observeCurrent(), unchanged(), playing else { return }
    let retaining = restored.ready.current?.id == entry.id && available
      && driver.hasCompleteLocalFile(occurrence: entry.id)
    if retaining {
      guard case .retained = driver.retainCurrent(occurrence: entry.id, keeping: keep),
        unchanged() else { return }
      restored.ready.position = queue.position
      retireSuccessor(.superseded)
    } else {
      phase = .paused
      let generation = epoch
      let stopped = stopDriver(reason: .sourceRetired)
      guard ownsCommand(generation, stopped, entry.id) else { return }
    }

    let latest = browseRevision == 0 ? preferences : (browser?.browsePreferences ?? preferences)
    browser?.retire()
    retireCovers(except: nil)
    covers.removeAll { key in key.library.map(libraries.contains) != true }
    libraryOwners.removeAll()
    offlineQueue = nil
    error = nil
    installSession(api, connection: connection, model: model)
    model.restorePreferencesAfterReconnect(latest, libraries: libraries)
    downloads.reconnect(api, libraries: libraries)
    installRestoredQueue(restored)
    if retaining {
      updateNowPlayingArtwork()
      receive(.state(entry.id, .playing))
      prepareNext()
    }
    persist()
  }
  private func forgetDesktop(for account: String) async throws {
    try await vault.erase(account: LinkedDesktop.vaultKey(account))
    try await vault.erase(account: RankingSync.vaultKey(account))
    if active?.id == account { desktop?.retire() }
    try await storage.clearDesktopListening(account: account)
  }
  private func deniedSignInKey(_ account: String) -> String {
    storageKey(["denied-sign-in", account])
  }
  private func recordDenialBeforeErasingToken(for account: String) async throws {
    let generation = epoch
    do {
      try await vault.write("denied", account: deniedSignInKey(account))
    } catch {
      if generation == epoch { try? await vault.erase(account: account) }
      throw error
    }
    guard generation == epoch else { throw CancellationError() }
    try await vault.erase(account: account)
  }
  private func eraseCredentials(for account: String) async throws {
    try await vault.erase(account: account)
    try await vault.erase(account: deniedSignInKey(account))
    try await forgetDesktop(for: account)
  }
  func removeSavedConnection(_ connection: Connection) async throws {
    guard !busy, !removingSavedConnection, pendingSignOut == nil, active?.id != connection.id,
      connections.contains(where: { $0.id == connection.id })
    else { throw CancellationError() }
    removingSavedConnection = true
    let generation = epoch
    busy = true
    defer {
      removingSavedConnection = false
      if generation == epoch { busy = false }
    }
    try await eraseCredentials(for: connection.id)
    try await storage.removeSavedConnection(account: connection.id)
    connections.removeAll { $0.id == connection.id }
  }
  func enterFixture(service: any MusicCatalogServing, desktop: LinkedDesktop? = nil) async {
    guard !busy, pendingSignOut == nil else { return }
    persist()
    retire()
    session = .opening
    isFixture = true
    busy = true
    let generation = epoch
    do {
      let connection = Connection(
        server: try ServerAddress("https://fixture.invalid"), userID: "invented-listener",
        username: "Demo listener")
      let savedQueue = try await storage.restore(account: connection.id) ?? QueueState()
      let restored = try await savedQueue.restoredForPlayback(using: service)
      let inventory = try await storage.downloadInventory(account: connection.id)
      guard generation == epoch else { return }
      await restoreCatalogLayout()
      let home = await storage.homeOpening(account: connection.id)
      let lease = await storage.lease(account: connection.id)
      guard generation == epoch else { return }
      storageLease = lease
      installBrowser(service, connection: connection, home: home, inventory: inventory)
      self.desktop = desktop
      desktop?.listeningStorage = mediaStorage
      installRestoredQueue(restored)
      busy = false
    } catch {
      guard generation == epoch else { return }
      session = .signedOut(suggested: nil)
      busy = false
      self.error = message(error)
    }
  }
  private func installRestoredQueue(
    _ result: (ready: QueueState, remainder: QueueState?), actions: [(PlayerStore) -> Void] = []
  ) {
    let previous = current?.id
    queue = result.ready
    if let current, current.id != previous, queue.position > 0 {
      listeningProgress = .counting(seconds: 0, start: .restored)
    }
    if let remainder = result.remainder {
      let pending = QueueRestoration(
        remainder, stage: .remaining(result.ready.entries.map(\.track)))
      pending.actions = actions
      restoringQueue = pending
      retryQueueRestoration()
    } else {
      restoringQueue = nil
      let generation = epoch
      for action in actions where epoch == generation { action(self) }
    }
  }
  private func cancelQueueRestoration() {
    restoringQueue?.task?.cancel()
    restoringQueue = nil
    queueRestoreFailed = false
  }
  var canDiscardUnreadableQueue: Bool {
    queueRestoreFailed && restoringQueue?.reading == true
  }
  func discardUnreadableQueue() async {
    guard canDiscardUnreadableQueue, let pending = restoringQueue, let active, let lease = storageLease
    else { return }
    queueRestoreFailed = false
    saveRevision += 1
    do {
      try await storage.saveIfCurrent(queue, account: active.id, lease: lease, revision: saveRevision)
      guard restoringQueue === pending else { return }
      installRestoredQueue((queue, nil), actions: pending.actions)
    } catch {
      if restoringQueue === pending { queueRestoreFailed = true }
    }
  }
  func retryQueueRestoration() {
    guard let pending = restoringQueue, pending.task == nil, let service, let browser else {
      return
    }
    queueRestoreFailed = false
    let storage = storage
    pending.task = Task(priority: .utility) { [weak self, weak pending] in
      do {
        try Task.checkCancellation()
        guard let pending else { return }
        let verified: [MusicItem]
        switch pending.stage {
        case .reading(let account):
          let saved = try await storage.restore(account: account) ?? QueueState()
          try Task.checkCancellation()
          guard let self, self.restoringQueue === pending else { return }
          guard saved.current != nil else {
            self.installRestoredQueue((saved, nil), actions: pending.actions)
            return
          }
          self.queue.quality = saved.quality
          pending.saved = saved
          pending.stage = .current
          fallthrough
        case .current:
          try await browser.prepareSavedQueueLibraries()
          let saved = pending.saved
          if let self, self.isOffline, self.restoringQueue === pending, let downloads = self.downloads {
            let local = OfflineQueue(saved) { entry in
              guard let library = entry.libraryID else { return false }
              return downloads.contains(entry.track, library: library)
            }
            self.offlineQueue = local
            self.installRestoredQueue((local.playable, nil), actions: pending.actions)
            return
          }
          var result = try await saved.restoredForPlayback(using: service)
          try Task.checkCancellation()
          guard let self, self.restoringQueue === pending else { return }
          if saved.membershipRevision != pending.saved.membershipRevision {
            let retained = Set(pending.saved.entries.map(\.id))
            let revoked = Set(saved.entries.lazy.map(\.id).filter { !retained.contains($0) })
            result.ready.remove(revoked)
            result.remainder?.remove(revoked)
          }
          result.ready.quality = self.queue.quality
          self.installRestoredQueue(result, actions: pending.actions)
          return
        case .remaining(let items):
          verified = items
        }
        let known = Set(verified.map(\.id))
        let remaining = pending.saved.entries.compactMap {
          known.contains($0.track.id) ? nil : $0.track.id
        }
        let items: [MusicItem]
        do {
          items = try await service.validate(ids: remaining)
        } catch is CancellationError {
          try Task.checkCancellation()
          items = try await service.validate(ids: remaining)
        }
        try Task.checkCancellation()
        guard let self, self.restoringQueue === pending else { return }
        var complete = pending.checkpoint(self.queue)
        complete.reconcile(verified + items)
        self.restoringQueue = nil
        self.queue = complete
        self.prepareNext()
        let generation = self.epoch
        for action in pending.actions where self.epoch == generation { action(self) }
      } catch {
        guard let self, let pending, self.restoringQueue === pending, !Task.isCancelled else {
          return
        }
        pending.task = nil
        self.queueRestoreFailed = true
        if error as? ClientError == .unauthorized { await self.logout(ifCurrent: self.epoch) }
      }
    }
  }
  private func afterQueueRestoration(_ action: @escaping (PlayerStore) -> Void) -> Bool {
    guard let pending = restoringQueue else { return false }
    pending.actions.append(action)
    retryQueueRestoration()
    return true
  }
  private func makeBrowser(
    _ service: any MusicCatalogServing, connection: Connection,
    preferences: CatalogBrowsePreferences
  ) -> MusicBrowser {
    let account = connection.id
    let generation = epoch
    return MusicBrowser(
      service: service,
      isCurrent: { [weak self] in
        guard let self, self.epoch == generation else { return false }
        return self.active?.id == account
      }, preferences: preferences,
      catalogSnapshot: service is OfflineCatalog ? nil : catalogAccess(connection))
  }
  private func installBrowser(
    _ service: any MusicCatalogServing, connection: Connection, home: HomeOpening,
    inventory: DownloadInventory?, restoringAtLaunch: Bool = false
  ) {
    let model = makeBrowser(service, connection: connection, preferences: home.preferences)
    model.openingHome = home
    let generation = epoch
    if inventory == nil {
      error = "Downloads couldn’t open on this device. You can still stream music."
    } else if inventory?.blockedMusic != nil || inventory?.blockedBooks != nil {
      error = "Some downloads couldn’t open on this device. Refresh your libraries to try again."
    }
    if !isSample, let snapshot = catalogAccess(connection), let inventory,
      service is any OriginalSongDownloading || service is OfflineCatalog
    {
      let expired: @MainActor () -> Void = { [weak self] in
        guard let self, self.epoch == generation else { return }
        Task(operation: self.authorizationLogoutOperation())
      }
      bookDownloads = BookDownloads(
        saved: inventory.books, access: snapshot, service: service as? any MediaCatalogServing,
        blocked: inventory.blockedBooks, expired: expired)
      let library = MusicDownloads(
        inventory: inventory, access: snapshot, service: service as? any OriginalSongDownloading,
        transfers: musicTransfers,
        admitted: { [weak self] library in
          self?.epoch == generation && self?.playbackOrigin(library: library) != nil
        }, cover: { [weak self] item, library in
          self?.cover(item, library: library)
        }, expired: expired)
      downloads = library
      if restoringAtLaunch, !(service is OfflineCatalog) {
        model.initialOfflineFallback = { [weak self, weak library] in
          guard let self, self.epoch == generation,
            let offline = library?.offlineCatalog()
          else { return nil }
          self.service = offline
          return offline
        }
      }
    }
    installSession(service, connection: connection, model: model)
    if !isOffline, musicTransfers != nil, inventory?.jobs.isEmpty == false {
      Task { try? await model.prepareSavedQueueLibraries() }
    }
  }
  private func installSession(
    _ service: any MusicCatalogServing, connection: Connection, model: MusicBrowser
  ) {
    let account = connection.id
    let generation = epoch
    self.service = service
    if service is JellyfinClient {
      desktop = LinkedDesktop(account: account, vault: vault)
      desktop?.listeningStorage = catalogAccess(connection)
      if !model.libraries.isEmpty { desktop?.admitListeningLibraries(Set(model.libraries.map(\.id))) }
    }
    model.librariesAdmitted = { [weak self, weak downloads] ids in
      guard let self, self.epoch == generation else { return }
      downloads?.retainLibraries(ids)
      self.desktop?.admitListeningLibraries(ids)
    }
    model.preferencesChanged = { [weak self] value in
      guard let self, self.epoch == generation, self.active?.id == account,
        let lease = self.storageLease
      else { return }
      self.browseRevision += 1
      let revision = self.browseRevision
      Task {
        try? await self.storage.saveCatalogPreferencesIfCurrent(
          value, account: account, lease: lease, revision: revision)
      }
    }
    model.readSearchHistory = { [weak self] library in
      guard let self, self.epoch == generation, !Task.isCancelled,
        self.active?.id == account, let lease = self.storageLease,
        let owner = self.libraryOwner(library: library)
      else { return [] }
      await self.searchHistoryTask?.value
      guard self.epoch == generation, self.acceptsLibraryOwner(owner), !Task.isCancelled else {
        return []
      }
      return
        (try? await self.storage.searchRecents(account: account, lease: lease, library: library))
        ?? []
    }
    model.changeSearchHistory = { [weak self] value, removing in
      guard let self, self.epoch == generation, !Task.isCancelled,
        self.active?.id == account, let lease = self.storageLease,
        let owner = self.libraryOwner(library: value.library)
      else { return }
      self.searchHistoryRevision += 1
      let revision = self.searchHistoryRevision
      let previous = self.searchHistoryTask
      self.searchHistoryTask = Task { [weak self] in
        await previous?.value
        guard let self, self.epoch == generation, self.acceptsLibraryOwner(owner),
          !Task.isCancelled
        else { return }
        try? await self.storage.changeSearchRecent(
          value, removing: removing, account: account, lease: lease, revision: revision)
      }
    }
    model.authorizationFailed = { [weak self] reason in
      guard let self, self.epoch == generation else { return }
      if reason == .unauthorized { Task(operation: self.authorizationLogoutOperation()) }
    }
    model.libraryRetired = { [weak self] in
      guard let self, self.epoch == generation, let browser = self.browser else { return }
      self.clearPlaybackDiagnostics()
      let authorized = Set(browser.libraries.map(\.id))
      self.libraryOwners = self.libraryOwners.filter { authorized.contains($0.key) }
      self.retireCovers(except: authorized)
      if let pending = self.preparation.pendingAlbum, !self.accepts(pending.origin) {
        self.cancelAlbumPlay(reason: .rootRetired)
      }
      self.covers.removeAll { key in
        key.library.map { !authorized.contains($0) } == true
      }
    }
    model.librariesRevoked = { [weak self] removed in
      guard let self, self.epoch == generation else { return }
      self.desktop?.admitListeningLibraries(Set(self.browser?.libraries.map(\.id) ?? []))
      self.retireUnavailablePlayback(removedLibraries: removed)
    }
    session = .signedIn(connection, model)
  }
  private func retireUnavailablePlayback(removedLibraries: Set<String>) {
    if let pending = restoringQueue {
      let ids = pending.saved.entries.compactMap { entry in
        entry.libraryID.map(removedLibraries.contains) == true ? entry.id : nil
      }
      if !ids.isEmpty {
        pending.saved.remove(Set(ids))
        persist()
      }
    }
    let removed = Set(
      queue.entries.filter { entry in
        entry.libraryID.map(removedLibraries.contains) == true
      }.map(\.id))
    guard !removed.isEmpty else { return }
    let oldCurrent = current
    let successorRemoved = queue.successor.map { removed.contains($0.id) } == true
    queue.remove(removed)
    persist()
    if let current = oldCurrent, !removed.contains(current.id) {
      guard successorRemoved else { return }
      retireSuccessor(.rootRetired)
      let generation = epoch
      let request = playID
      let retention = driver.retainCurrent(occurrence: current.id, keeping: nil)
      guard epoch == generation, playID == request else { return }
      switch retention {
      case .retained, .unbound:
        prepareNext()
        return
      case .changed:
        break
      }
    }
    phase = .paused
    stopDriver(reason: .rootRetired)
    persist()
  }
  private func authorizationLogoutOperation() -> @MainActor @Sendable () async -> Void {
    let generation = epoch
    return { await self.logout(ifCurrent: generation) }
  }
  #if DEBUG
    func previewBuffering() {
      guard isFixture, current != nil else { return }
      phase = .waiting
      playbackWaitStarted = ContinuousClock.now.advanced(by: .seconds(-2))
    }

    var queueRestorationForCheck: Task<Void, Never>? { restoringQueue?.task }
    var playbackArtworkTaskForCheck: Task<Void, Never>? { artworkTask }
    func coverRequestForCheck(_ item: MusicItem, library: String? = nil) -> (
      consumers: Int, producer: Task<Void, Never>?, cached: Bool
    ) {
      let key = coverKey(item, library: library ?? browser?.libraryID)
      let request = coverRequests.pendingRead(key)
      return (request.consumers, request.producer, covers[key] != nil)
    }
    func deferredAuthorizationLogoutForCheck() -> @MainActor @Sendable () async -> Void {
      authorizationLogoutOperation()
    }
    func deferredPlaybackSettlementForCheck() -> @MainActor @Sendable () async -> Void {
      let current = preparation.task
      let next = successorPreparation?.task
      return {
        await current?.value
        await next?.value
      }
    }
  #endif
  var canDownloadOriginal: Bool {
    guard !isSample, let entry = current, entry.track.kind == "Audio", JellyfinID.valid(entry.track.id),
      let library = entry.libraryID, service is any OriginalSongDownloading
    else { return false }
    return browser?.libraries.contains { $0.id == library } == true
  }
  func download(
    _ selection: PlaybackSelection, kind: DownloadCollection.Kind, id: String, title: String
  ) {
    guard accepts(selection), let downloads else { return }
    if kind == .playlist, selection.playlist?.id != id { return }
    downloads.add(DownloadCollection(
      id: .init(library: selection.origin.library, kind: kind, item: id),
      title: title, tracks: selection.items, saved: Date()))
  }

  func playDownload(_ id: DownloadCollection.ID, startAt index: Int? = nil, shuffled: Bool = false) {
    guard let origin = playbackOrigin(library: id.library),
      let selection = downloads?.playable(id, startAt: shuffled ? nil : index)
    else { return }
    adoptItems(
      selection.songs, startAt: selection.start, origin: origin,
      playlistID: id.kind == .playlist ? id.item : nil, shuffle: shuffled, continuingIntent: false)
  }

  func downloadOriginal(for entry: QueueEntry) async throws -> SongExport {
    guard canDownloadOriginal, entry == current,
      let library = entry.libraryID, let owner = libraryOwner(library: library),
      let api = service as? any OriginalSongDownloading
    else { throw CancellationError() }
    let revision = playerContentRevision
    func checkOwner() throws {
      guard !Task.isCancelled, acceptsLibraryOwner(owner), revision == playerContentRevision,
        current == entry
      else { throw CancellationError() }
    }
    try checkOwner()
    do {
      let rows = try await api.catalog(
        CatalogQuery(library: library, category: .songs, ids: [entry.track.id]))
      try checkOwner()
      guard let song = rows.first(where: { $0.kind == "Audio" && $0.id == entry.track.id }) else {
        throw ClientError.forbidden
      }
      let result = try await api.downloadOriginal(song)
      try checkOwner()
      return result
    } catch {
      try checkOwner()
      throw error
    }
  }
  func playerContent(occurrence: UUID) -> AlbumContent? {
    guard active != nil, let entry = current, entry.id == occurrence,
      let library = entry.libraryID, let owner = libraryOwner(library: library),
      acceptsLibraryOwner(owner), let service
    else { return nil }
    let revision = playerContentRevision
    return AlbumContent(
      album: entry.track, library: library, service: service,
      isCurrent: { [weak self] in
        guard let self, self.current?.id == occurrence, self.playerContentRevision == revision
        else { return false }
        return self.acceptsLibraryOwner(owner)
      },
      rejected: { [weak self] reason in
        guard let self, self.current?.id == occurrence, self.acceptsLibraryOwner(owner) else {
          return
        }
        if reason == .unauthorized { Task(operation: self.authorizationLogoutOperation()) }
      },
      favorite: browser?.favorite(for: entry.track, library: library), queries: browser?.queries)
  }
  func playbackOrigin(library: String?) -> PlaybackOrigin? {
    guard let library, !library.isEmpty, let owner = libraryOwner(library: library),
      let root = owner.root
    else { return nil }
    return PlaybackOrigin(account: owner.account, library: library, root: root)
  }
  func playbackSelection(_ items: [MusicItem], library: String?)
    -> PlaybackSelection?
  {
    guard let origin = playbackOrigin(library: library),
      !items.isEmpty, items.allSatisfy({ $0.kind == "Audio" })
    else { return nil }
    return PlaybackSelection(items: items, origin: origin)
  }
  func playbackSelection(_ contents: PlaylistContents) -> PlaybackSelection? {
    let source = contents.source
    guard contents.allAudio, browser?.acceptsPlaylist(source) == true,
      let origin = playbackOrigin(library: source.library)
    else { return nil }
    return PlaybackSelection(items: contents.tracks, origin: origin, playlist: source)
  }
  func albumPairSelection(_ albums: [MusicItem], origin: PlaybackOrigin) async throws -> PlaybackSelection {
    guard let browser else { throw CancellationError() }
    let scope = browser.scope
    func checkScope() throws {
      guard !Task.isCancelled, self.browser === browser, accepts(origin),
        browser.metadataIsCurrent(scope: scope, library: origin.library)
      else { throw CancellationError() }
    }
    try checkScope()
    guard let pair = AlbumPair(albums, origin: origin),
      playlistTrackKey(pair.first) != playlistTrackKey(pair.second),
      albums.allSatisfy({ JellyfinID.valid($0.id) && AlbumRecommendations.hasCover($0) })
    else { throw AlbumContinuationError.unavailable }

    var tracks: [MusicItem] = []
    for album in albums {
      guard let content = browser.detail(album) else { throw CancellationError() }
      await content.load()
      try checkScope()
      guard content.canQueue(album, order: .ascending), AlbumRecommendations.hasCover(content.album)
      else { throw AlbumContinuationError.unavailable }
      tracks.append(contentsOf: content.tracks)
    }
    guard Set(tracks.map { playlistTrackKey($0.id) }).count == tracks.count
    else { throw AlbumContinuationError.unavailable }
    return PlaybackSelection(items: tracks, origin: origin)
  }
  func playAlbum(_ album: MusicItem, origin: PlaybackOrigin?) {
    guard let origin, album.kind == "MusicAlbum" else { return }
    playAlbums([album], origin: origin)
  }
  func albumPairState(_ albums: [MusicItem], origin: PlaybackOrigin?) -> AlbumPairState {
    guard let pair = AlbumPair(albums, origin: origin), accepts(pair.origin) else { return .ready }
    if let pending = preparation.pendingAlbum, pending.pair == pair, ownsAlbumPlay(pending) {
      return .loading
    }
    if let failedPair, failedPair.pair == pair { return .failed(album: failedPair.album) }
    if macSelected {
      guard desktop?.remote.selection?.pair == pair else { return .ready }
    } else if localRecord?.pair != pair || !isPlayingRecord(origin: pair.origin) { return .ready }
    return outputRequested ? .playing : .paused
  }
  func toggleAlbumPair(_ albums: [MusicItem], origin: PlaybackOrigin?) {
    guard !outputBusy, let pair = AlbumPair(albums, origin: origin) else { return }
    switch albumPairState(albums, origin: origin) {
    case .ready, .failed: playAlbums(albums, origin: pair.origin, pair: pair)
    case .loading: break
    case .paused, .playing: toggleOutput()
    }
  }
  private func playAlbums(_ albums: [MusicItem], origin: PlaybackOrigin, pair: AlbumPair? = nil) {
    guard accepts(origin), let api = service, let album = albums.first else { return }
    failedPair = nil
    consumeElapsedSleepTimer()
    cancelAlbumPlay()
    if phase == .preparing {
      let generation = epoch
      let occurrence = current?.id
      phase = .paused
      let stopped = stopDriver(reason: .superseded)
      guard ownsCommand(generation, stopped, occurrence), accepts(origin) else { return }
    } else {
      preparation.cancel()
      retireSuccessor(.superseded)
    }
    let log = diagnostics.begin(.play, quality: DiagnosticQuality(queue.quality))
    log?.event(.intent, .init(.detail, .started))
    let request = PlaybackPreparation.AlbumRequest(
      origin: origin, albumID: album.id, diagnostic: log, pair: pair)
    playID = request.id
    let output = macSelected
    let pairing = output ? desktop?.pairing : nil
    let access = output ? desktop?.access : nil
    let valid: @MainActor () -> Bool = { [weak self] in
      guard let self, self.ownsAlbumPlay(request), self.macSelected == output else { return false }
      return !output || (self.desktop?.access == access && self.desktop?.pairing == pairing)
    }
    let contents = albums.map {
      AlbumContent(
        album: $0, library: origin.library, service: api, isCurrent: valid,
        rejected: { [weak self] reason in
          guard let self, valid() else { return }
          _ = self.browser?.rejectAuthorization(reason)
        })
    }
    let task = observedPreparationTask { [weak self] in
      var failed: MusicItem?
      for (content, requested) in zip(contents, albums) {
        guard valid(), !Task.isCancelled else { break }
        await content.load()
        if content.error != nil || (pair != nil && !content.canQueue(requested, order: .ascending)) {
          failed = requested
          break
        }
      }
      guard let self, self.preparation.pendingAlbum?.id == request.id else { return }
      guard valid(), !Task.isCancelled else {
        self.preparation = .idle
        return
      }
      self.preparation = .idle
      guard failed == nil, let selection = self.playbackSelection(contents.flatMap(\.tracks), library: origin.library)
      else {
        log?.event(.intent, .init(.detail, .failed))
        log?.retire(.sourceRetired)
        if let pair {
          self.failedPair = (pair, (failed ?? album).title)
        } else {
          self.error = contents.first?.error ?? AlbumContinuationError.unavailable.localizedDescription
        }
        return
      }
      log?.event(.intent, .init(.detail, .succeeded))
      self.adoptItems(
        selection.items, origin: selection.origin, diagnostic: log, shuffle: pair == nil ? nil : false,
        continuingIntent: true, pair: pair, albumID: pair == nil ? album.id : nil)
    }
    preparation = .album(request, task)
    driver.renewRemoteIntent()
  }
  func isPreparingAlbum(_ id: String, origin: PlaybackOrigin?) -> Bool {
    guard let pending = preparation.pendingAlbum, pending.origin == origin, pending.albumID == id
    else { return false }
    return ownsAlbumPlay(pending)
  }
  private func ownsAlbumPlay(_ request: PlaybackPreparation.AlbumRequest) -> Bool {
    preparation.pendingAlbum?.id == request.id && playID == request.id && accepts(request.origin)
  }
  private func cancelAlbumPlay(reason: DiagnosticReason = .superseded) {
    guard let request = preparation.pendingAlbum else { return }
    request.diagnostic?.retire(reason)
    preparation.cancel()
    playID = UUID()
  }
  func playbackCommandIsCurrent() -> @MainActor () -> Bool {
    let request = playID
    return { [weak self] in self?.playID == request }
  }
  var phoneState: String {
    storageKey([playID.uuidString, String(playCommandRevision), current?.id.uuidString ?? "",
      queue.membershipRevision.uuidString, String(playbackRequested)])
  }

  func handlePhoneCommand(_ request: PhoneRequest, access: TransferAccess) async throws {
    guard !macSelected, !Task.isCancelled, desktop?.access == access,
      request.matches(access, state: phoneState) else { throw TransferError.changed }
    let anchor = try transferAnchor()
    switch try request.command() {
    case .items(let edit, let ids):
      let deadline = ContinuousClock.now + .seconds(5)
      let batch = try await admitIncoming(ids, anchor: anchor)
      guard batch.current(), !macSelected, desktop?.access == access, request.phoneState == phoneState,
        .now < deadline else { throw TransferError.changed }
      let entries = batch.entries
      if edit == .playItems {
        repeatMode = .off
        replaceQueueTarget(entries: entries, at: 0, canonicalOrder: entries.map(\.id), shuffle: false)
      } else {
        let next = edit == .playNext
        guard retainCurrentBeforeInsertion(next: next), batch.current() else {
          throw TransferError.changed
        }
        insert(entries, next: next)
      }
    case .transport(let operation):
      guard let current, JellyfinID.valid(current.track.id) else { throw TransferError.changed }
      switch operation {
      case .play: if !playbackRequested { play() }
      case .pause: if playbackRequested { pause() }
      case .next: next()
      case .previous: previous()
      }
    case .seek(let milliseconds):
      let position = Double(milliseconds) / 1000
      guard let current, JellyfinID.valid(current.track.id), position <= seekUpperBound
      else { throw TransferError.unavailable }
      seek(position, occurrence: current.id)
    case .playEntry: throw TransferError.unavailable
    }
  }

  func transferAnchor() throws -> TransferAnchor {
    guard let api = service as? any TransferCatalog, !busy, active != nil,
      seekPresentation == nil, phase != .preparing, restoringQueue == nil,
      preparation.pendingAlbum == nil else { throw TransferError.changed }
    return TransferAnchor(catalog: api, current: playbackGuard())
  }
  private func playbackGuard() -> @MainActor @Sendable () -> Bool {
    let account = epoch, intent = playID, member = queue.membershipRevision, wasBusy = busy
    let command = playCommandRevision, occurrence = current?.id, quality = queue.quality
    return { [weak self] in
      guard let self else { return false }
      return self.ownsCommand(account, intent, occurrence) && self.queue.membershipRevision == member
        && self.playCommandRevision == command && self.queue.quality == quality && self.seekPresentation == nil
        && self.busy == wasBusy && !Task.isCancelled
    }
  }

  private func admitIncoming(_ ids: [String], anchor: TransferAnchor) async throws -> (
    entries: [QueueEntry], current: @MainActor @Sendable () -> Bool
  ) {
    let entries = try await anchor.catalog.resolveQueue(ids: ids)
    guard anchor.current(), let library = entries.first?.libraryID,
      await browser?.admitPlaybackLibrary(library) == true, anchor.current()
    else { throw TransferError.changed }
    let owners = try Set(entries.lazy.map(\.libraryID)).map { library in
      guard let library, let owner = libraryOwner(library: library) else { throw TransferError.unavailable }
      return owner
    }
    return (entries, { [weak self] in
      guard let self, anchor.current() else { return false }
      return owners.allSatisfy { self.acceptsLibraryOwner($0) }
    })
  }

  func prepareIncoming(_ receipt: TransferReceipt, anchor: TransferAnchor) async throws -> IncomingQueue {
    let (entries, valid) = try await admitIncoming([receipt.source.itemId] + receipt.nextItemIds, anchor: anchor)
    guard let entry = entries.first, let library = entry.libraryID else { throw TransferError.changed }
    let source = try await resolveMedia(anchor.catalog, library: library, track: entry.track,
      quality: queue.quality, isCurrent: valid)
    guard valid() else { throw TransferError.changed }
    let prepared = PreparedEntry(entry: entry, source: source)
    let position = Double(receipt.positionMs) / 1000
    guard entry.track.duration <= 0 || position < entry.track.duration else { throw TransferError.changed }
    let audio = try await driver.prebuffer(prepared, position: position)
    guard valid(), audio.ready() else { throw TransferError.changed }
    return IncomingQueue(entries: entries, audio: audio, current: valid)
  }
  func receiveIncoming(_ prepared: IncomingQueue, positionMs: Int, paused: Bool = false) async throws {
    let position = Double(positionMs) / 1000
    guard prepared.current(), prepared.audio.ready(), let first = prepared.entries.first,
      first.track.duration <= 0 || position < first.track.duration
    else { throw TransferError.interrupted }
    repeatMode = .off
    if paused {
      stopDriver()
      cancelQueueRestoration()
      canonicalQueueOrder = prepared.entries.map(\.id)
      shuffleEnabled = false
      var incoming = queue
      incoming.entries = prepared.entries
      incoming.index = 0
      incoming.playlistID = nil
      incoming.position = position
      queue = incoming
      phase = .paused
      persist()
      return
    }
    replaceQueueTarget(entries: prepared.entries, at: 0, canonicalOrder: prepared.entries.map(\.id),
      shuffle: false, incoming: IncomingPlayback(audio: prepared.audio, position: position))
    guard current?.id == first.id, let start = preparation.task else { throw TransferError.interrupted }
    let command = playID
    await start.value
    guard playID == command, current?.id == first.id, playbackRequested, phase != .preparing
    else { throw TransferError.interrupted }
  }
  func pauseForTransfer(_ anchor: TransferAnchor) throws -> Int {
    guard anchor.current(), let id = current?.id, phase == .playing || phase == .paused,
      observeCurrentForCommand(), anchor.current() else { throw TransferError.changed }
    if playbackRequested { pause() }
    guard current?.id == id, phase == .paused, seekPresentation == nil,
      let milliseconds = transferPosition else { throw TransferError.changed }
    return milliseconds
  }
  var transferPosition: Int? {
    let time = queue.position
    guard time.isFinite, time >= 0, time < Double(Int.max / 1000),
      playbackDuration.map({ time < $0 }) ?? true else { return nil }
    return Int((time * 1000).rounded())
  }
  func playSelection(_ selection: PlaybackSelection, startAt index: Int = 0) {
    guard accepts(selection) else { return }
    adoptItems(
      selection.items, startAt: index, origin: selection.origin, playlistID: selection.playlist?.id,
      continuingIntent: false)
  }
  private func accepts(_ selection: PlaybackSelection) -> Bool {
    guard accepts(selection.origin) else { return false }
    guard let source = selection.playlist else { return true }
    return browser?.acceptsPlaylist(source) == true
  }
  private func accepts(_ origin: PlaybackOrigin) -> Bool {
    origin.account == epoch && playbackOrigin(library: origin.library) == origin
  }
  func playItems(
    _ items: [MusicItem], startAt index: Int = 0, origin: PlaybackOrigin? = nil,
    library: String? = nil
  ) {
    adoptItems(items, startAt: index, origin: origin, library: library, continuingIntent: false)
  }
  private func adoptItems(
    _ items: [MusicItem], startAt index: Int = 0, origin: PlaybackOrigin? = nil,
    library: String? = nil, diagnostic: DiagnosticContext? = nil, playlistID: String? = nil,
    shuffle: Bool? = nil, continuingIntent: Bool, pair: AlbumPair? = nil, albumID: String? = nil
  ) {
    guard service != nil else { return }
    if let origin, !accepts(origin) { return }
    guard items.indices.contains(index), items.allSatisfy({ $0.kind == "Audio" }) else { return }
    if desktop?.activity == .committing(.toDesktop) { return }
    if macSelected {
      if !continuingIntent { cancelAlbumPlay() }
      var ids = items[index...].map(\.id)
      if shuffle == true { ids.shuffle() }
      diagnostic?.retire(.sourceRetired)
      let source = origin ?? playbackOrigin(library: library)
      let tracks = shuffle == true ? ids.map(playlistTrackKey) : items.map { playlistTrackKey($0.id) }
      let secondStart = pair.flatMap { pair in items.firstIndex { $0.albumID == pair.second } }
      desktop?.send(.items(.playItems, ids), player: self) { [weak self] accepted in
        guard accepted, let self, self.macSelected, let remote = self.desktop?.remote else { return }
        guard let source, self.accepts(source), let queue = remote.queue else { return remote.confirm(nil) }
        remote.confirm(MacPlaybackSelection(
          session: queue.id.session, origin: source, tracks: tracks, start: shuffle == true ? 0 : index,
          playlistID: playlistID, albumID: albumID, pair: pair, secondStart: secondStart))
        if pair != nil, remote.selection == nil {
          self.error = "Couldn’t confirm both albums on the Mac. Check the queue."
        }
      }
      return
    }
    if !continuingIntent { consumeElapsedSleepTimer() }
    let accepted = origin ?? playbackOrigin(library: library)
    var entries = items.map { QueueEntry($0, libraryID: accepted?.library) }
    let canonicalOrder = entries.map(\.id)
    if shuffle ?? shuffleEnabled {
      entries = entries.shuffledSongs(from: shuffle == true ? 0 : index + 1)
    }
    replaceQueueTarget(
      entries: entries, at: index, diagnostic: diagnostic, canonicalOrder: canonicalOrder,
      shuffle: shuffle, playlistID: playlistID)
    if let origin, pair != nil || albumID != nil, current?.id == entries[index].id {
      localRecord = LocalRecord(origin: origin, pair: pair, occurrences: Set(canonicalOrder))
      if pair != nil, repeatMode != .off { setRepeatMode(.off) }
    }
  }
  func macAlbumIsCurrent(_ album: MusicItem, origin: PlaybackOrigin) -> Bool {
    guard macSelected, accepts(origin), let remote = desktop?.remote else { return false }
    return remote.selection?.origin == origin && remote.albumID == album.id
  }
  func selectionIsCurrent(_ selection: PlaybackSelection) -> Bool {
    guard accepts(selection) else { return false }
    if macSelected { return desktop?.remote.selection?.matches(selection) == true }
    if let pending = restoringQueue {
      guard current != nil else { return false }
      return pending.matches(selection, account: epoch)
    }
    return queueContents.matches(
      selection, shuffled: selection.playlist?.id != nil && shuffleEnabled)
  }
  func toggleSelection(_ selection: PlaybackSelection, album: MusicItem? = nil) {
    guard accepts(selection) else { return }
    if let album {
      let current = macSelected ? macAlbumIsCurrent(album, origin: selection.origin) : selectionIsCurrent(selection)
      if current { toggleOutput() }
      else { adoptItems(selection.items, origin: selection.origin, continuingIntent: false, albumID: album.id) }
    } else if selectionIsCurrent(selection) { toggleOutput() }
    else { playSelection(selection) }
  }
  func shuffleSelection(_ selection: PlaybackSelection) {
    guard accepts(selection) else { return }
    adoptItems(
      selection.items, origin: selection.origin, playlistID: selection.playlist?.id, shuffle: true,
      continuingIntent: false)
  }
  private func retainCurrentBeforeFutureEdit(keeping successor: () -> UUID? = { nil }) -> Bool {
    let generation = epoch
    let request = playID
    for _ in 0..<2 {
      guard epoch == generation, playID == request else { return false }
      let keep = successor()
      guard let incumbent = current?.id else { return true }
      let membership = queue.membershipRevision
      let mode = repeatMode
      let shuffled = shuffleEnabled
      let proof = driver.retainCurrent(occurrence: incumbent, keeping: keep)
      guard epoch == generation, playID == request, queue.membershipRevision == membership,
        repeatMode == mode, shuffleEnabled == shuffled
      else { return false }
      switch proof {
      case .retained, .unbound:
        return current?.id == incumbent
      case .changed:
        guard current?.id != incumbent else {
          if error == nil { error = "Playback changed before the queue edit. Try again." }
          return false
        }
      }
    }
    return false
  }
  func enqueueSelection(_ selection: PlaybackSelection, next: Bool) {
    guard accepts(selection), !selection.items.isEmpty,
      selection.items.allSatisfy({ $0.kind == "Audio" })
    else { return }
    if macSelected {
      desktop?.send(.items(next ? .playNext : .append, selection.items.map(\.id)), player: self)
      return
    }
    if afterQueueRestoration({ $0.enqueueSelection(selection, next: next) }) { return }
    guard retainCurrentBeforeInsertion(next: next), accepts(selection.origin) else { return }
    insert(selection.items.map { QueueEntry($0, libraryID: selection.origin.library) }, next: next)
  }
  private func retainCurrentBeforeInsertion(next: Bool) -> Bool {
    retainCurrentBeforeFutureEdit { next ? nil : queue.lookahead(repeating: repeatMode)?.id }
  }
  private var acceptsContinuation: Bool {
    !macSelected && !shuffleEnabled && repeatMode == .off && !hasRemainingQueue && !queueRestoreFailed
  }
  func albumBoundary(
    origin: PlaybackOrigin?, recommendations: AlbumRecommendations = .empty
  ) -> AlbumBoundary? {
    guard acceptsContinuation, let origin, accepts(origin) else { return nil }
    return AlbumBoundary(
      contents: queueContents, index: queueIndex, origin: origin, decision: continuation,
      recommendations: recommendations)
  }
  func setNextAlbum(_ album: MusicItem?, at boundary: AlbumBoundary) async throws {
    func valid() -> Bool {
      !Task.isCancelled && acceptsContinuation && !outputBusy && accepts(boundary.origin)
        && preparation.pendingAlbum == nil && queueContents.id == boundary.membership
        && boundary.range.contains(queueIndex) && boundary.decision == continuation
    }
    guard valid(), !boundary.fixed, album?.id != boundary.album.id, let service
    else { throw AlbumContinuationError.queueChanged }
    guard album?.id != boundary.queued?.id else {
      if album == nil { continuation = AlbumContinuation(album: nil) }
      return
    }
    let library = boundary.origin.library
    var entries: [QueueEntry] = []
    if let album {
      let detail = AlbumContent(
        album: album, library: library, service: service, isCurrent: valid,
        rejected: { [weak self] reason in _ = self?.browser?.rejectAuthorization(reason) })
      await detail.load()
      guard valid() else { throw AlbumContinuationError.queueChanged }
      guard detail.canQueue(album, order: .consecutive)
      else { throw AlbumContinuationError.unavailable }
      entries = detail.tracks.map { QueueEntry($0, libraryID: library) }
    }
    guard valid(), retainCurrentBeforeFutureEdit(keeping: {
      current?.id == boundary.id ? nil : queue.successor?.id
    }), valid() else { throw AlbumContinuationError.queueChanged }
    if current?.id == boundary.id { retireSuccessor(.superseded) }
    queue.entries.replaceSubrange(boundary.range.upperBound..., with: entries)
    canonicalQueueOrder = queue.entries.map(\.id)
    continuation = AlbumContinuation(album: album)
    prepareNext()
    persist()
  }
  private func insert(_ entries: [QueueEntry], next: Bool) {
    let incumbent = current?.id
    if shuffleEnabled {
      let anchor = incumbent.flatMap { canonicalQueueOrder.firstIndex(of: $0) }
      canonicalQueueOrder.insert(
        contentsOf: entries.map(\.id),
        at: next ? anchor.map { $0 + 1 } ?? canonicalQueueOrder.count : canonicalQueueOrder.count)
    }
    let start = next ? min(queue.index + 1, queue.entries.count) : queue.entries.count
    queue.entries.insert(contentsOf: entries, at: start)
    lastAddition = QueueAddition(
      revision: queue.membershipRevision, range: start..<(start + entries.count),
      next: next && incumbent != nil)
    persist()
    prepareNext()
  }
  @discardableResult func setRepeatMode(_ mode: RepeatMode) -> Task<Void, Never>? {
    guard active != nil, mode != repeatMode,
      retainCurrentBeforeFutureEdit(keeping: { queue.lookahead(repeating: mode)?.id })
    else { return nil }
    let retired = mode == .one ? successorPreparation?.task : nil
    continuation = nil
    repeatMode = mode
    prepareNext()
    return retired
  }
  func toggleShuffle() {
    if afterQueueRestoration({ $0.toggleShuffle() }) { return }
    var reordered: [QueueEntry] = []
    guard active != nil,
      retainCurrentBeforeFutureEdit(keeping: {
        reordered = queue.orderingFuture(restoring: shuffleEnabled ? canonicalQueueOrder : nil)
        guard repeatMode != .one, reordered.indices.contains(queue.index + 1) else { return nil }
        return reordered[queue.index + 1].id
      })
    else { return }
    if !shuffleEnabled {
      canonicalQueueOrder = queue.entries.map(\.id)
    }
    shuffleEnabled.toggle()
    continuation = nil
    if queue.index + 1 < reordered.count { queue.entries = reordered }
    prepareNext()
    persist()
  }
  private struct SleepStop {
    let target: UUID
    let album: Range<Int>?

    func applies(to queue: QueueState, previous: QueueState) -> Bool {
      guard let album else { return queue.current?.id == target }
      guard album.contains(queue.index), album.upperBound <= queue.entries.count else { return false }
      return queue.membershipRevision == previous.membershipRevision
        || queue.entries[album].elementsEqual(previous.entries[album]) {
          $0.id == $1.id && $0.track.albumID == $1.track.albumID && $0.libraryID == $1.libraryID
        }
    }
  }
  func setSleepTimer(endOfSong occurrence: UUID) {
    scheduleSleep(occurrence: occurrence, album: nil)
  }
  func setSleepTimer(endOfAlbum boundary: AlbumBoundary, occurrence: UUID) {
    scheduleSleep(occurrence: occurrence, album: boundary)
  }
  private func scheduleSleep(occurrence: UUID, album: AlbumBoundary?) {
    func valid() -> Bool {
      guard active != nil, !macSelected, !outputBusy, current?.id == occurrence,
        preparation.pendingAlbum == nil else { return false }
      guard let album else { return true }
      return acceptsContinuation && accepts(album.origin) && album.membership == queueContents.id
        && album.range.contains(queueIndex)
    }
    guard valid(), observeCurrentForCommand(), valid() else { return }
    let target = album?.id ?? occurrence
    if target == occurrence {
      guard driver.retainCurrent(occurrence: occurrence, keeping: nil) != .changed, valid() else { return }
    }
    cancelSleepTimer()
    sleepStop = SleepStop(target: target, album: album?.range)
    prepareNext()
  }
  @discardableResult func setSleepTimer(minutes: Int?) -> Task<Void, Never>? {
    guard active != nil else { return nil }
    if let minutes, current == nil || ![15, 30, 60].contains(minutes) { return nil }
    let restoreLookahead = sleepStop != nil
    cancelSleepTimer()
    if restoreLookahead { prepareNext() }
    guard let minutes else { return nil }
    let deadline = clock.now().addingTimeInterval(Double(minutes) * 60)
    let request = UUID()
    let account = epoch
    let wait = clock.sleepUntil
    sleepTimerID = request
    sleepTimerDeadline = deadline
    sleepTimerTask = Task { [weak self] in
      do { try await wait(deadline) } catch { return }
      guard let self, !Task.isCancelled, self.active != nil, self.epoch == account,
        self.sleepTimerID == request, self.sleepTimerDeadline == deadline, self.clock.now() >= deadline
      else { return }
      self.sleepTimerDeadline = nil
      self.sleepTimerTask = nil
      self.sleepTimerID = UUID()
      self.pause()
    }
    return sleepTimerTask
  }
  private func consumeElapsedSleepTimer() {
    if let deadline = sleepTimerDeadline, clock.now() >= deadline { cancelSleepTimer() }
  }
  private func cancelSleepTimer() {
    sleepStop = nil
    sleepTimerID = UUID()
    sleepTimerTask?.cancel()
    sleepTimerTask = nil
    sleepTimerDeadline = nil
  }
  func addConnection() {
    guard !removingSavedConnection, pendingSignOut == nil else { return }
    persist()
    retire()
    busy = false
    isFixture = false
  }
  private func originalCoverKey(_ item: MusicItem, library: String?) -> CoverKey {
    CoverKey(library: library, image: item.imageID ?? item.id, tag: item.imageTag)
  }
  private func albumKey(_ item: MusicItem, library: String?) -> CoverKey? {
    let album = item.kind == "MusicAlbum" ? item.id : (item.kind == "Audio" ? item.albumID : nil)
    guard let album, item.imageID == nil || item.imageID == album else { return nil }
    return CoverKey(library: library, image: album, tag: item.imageTag)
  }
  private func coverSource(_ item: MusicItem, library: String?) -> MusicItem {
    guard let key = albumKey(item, library: library) else { return item }
    return covers[refreshed: key] ?? item
  }
  func coverKey(_ item: MusicItem, library: String?) -> ArtworkCache.Key {
    originalCoverKey(coverSource(item, library: library), library: library)
  }

  struct CoverRefresh: Sendable {
    var checked = 0
    var total: Int?
    var updated = 0
    var failed = 0
    var incomplete = false
  }

  func refreshAlbumCovers(
    scope: UUID, progress: @escaping @MainActor @Sendable (CoverRefresh) -> Void = { _ in }
  ) async throws -> CoverRefresh {
    try Task.checkCancellation()
    guard let browser, let library = browser.authorizedLibrary, let service, !isOffline,
      let owner = libraryOwner(library: library), refreshingCovers?.scope != scope
    else { throw ClientError.unavailable }
    guard browser.metadataIsCurrent(scope: scope, library: library) else { throw CancellationError() }
    let task = Task {
      try await self.checkAlbumCovers(
        scope: scope, browser: browser, library: library, owner: owner, service: service, progress: progress)
    }
    refreshingCovers = (scope, task)
    defer { if refreshingCovers?.scope == scope { refreshingCovers = nil } }
    return try await withTaskCancellationHandler {
      let result = try await task.value
      try Task.checkCancellation()
      guard self.browser === browser, browser.metadataIsCurrent(scope: scope, library: library)
      else { throw CancellationError() }
      return result
    } onCancel: { task.cancel() }
  }

  private func checkAlbumCovers(
    scope: UUID, browser: MusicBrowser, library: String, owner: LibraryOwner,
    service: any MusicCatalogServing, progress: @MainActor (CoverRefresh) -> Void
  ) async throws -> CoverRefresh {
    @MainActor func checkScope() throws {
      guard !Task.isCancelled, self.browser === browser,
        browser.metadataIsCurrent(scope: scope, library: library), acceptsLibraryOwner(owner)
      else { throw CancellationError() }
    }
    try checkScope()
    var keys = covers.albumKeys(in: library)
    if let current, current.libraryID == library, let key = albumKey(current.track, library: library) {
      covers.rememberAlbum(key, missing: playbackArtwork == nil)
      keys.insert(key)
    }
    var pending = Dictionary(grouping: keys, by: \.image)
    var result = CoverRefresh()
    var seen = Set<String>()
    let limit = CatalogQuery(library: library, albumCoverTagsOnly: true).pageLimit
    while true {
      try checkScope()
      let page: CatalogPage
      do {
        page = try await browser.albumCoverPage(offset: result.checked, scope: scope)
        try checkScope()
        if result.checked == 0 { result.total = page.totalAlbums }
        let end = result.checked + page.rawCount
        guard end <= Int(Int32.max), page.items.count == page.rawCount,
          page.items.allSatisfy({ seen.insert($0.id).inserted }),
          result.total.map({ end <= $0 && $0 <= Int(Int32.max) && (end == $0 || page.rawCount > 0) }) ?? true
        else { throw ClientError.invalidResponse }
      } catch {
        if let reason = error as? ClientError, reason == .unauthorized || reason == .forbidden {
          throw reason
        }
        try checkScope()
        guard result.checked > 0, !(error is CancellationError) else { throw error }
        result.incomplete = true
        return result
      }
      for album in page.items {
        result.checked += 1
        guard let affected = pending.removeValue(forKey: album.id), let tag = album.imageTag else { continue }
        guard album.kind == "MusicAlbum", album.imageID == album.id, JellyfinID.valid(album.id),
          !tag.isEmpty, tag.utf8.count <= 128 else {
          result.failed += 1
          continue
        }
        guard affected.contains(where: { covers.needsAlbum($0, tag: tag) }) else { continue }
        progress(result)
        let data: Data?
        do {
          data = try await requestCover(album, owner: owner, service: service)
        } catch ClientError.unauthorized {
          try checkScope()
          browser.rejectAuthorization(ClientError.unauthorized)
          throw ClientError.unauthorized
        } catch {
          data = nil
        }
        try checkScope()
        guard data != nil else {
          result.failed += 1
          continue
        }
        for key in affected { covers.acceptAlbum(album, replacing: key) }
        if let current, current.libraryID == library,
          coverKey(current.track, library: library) == originalCoverKey(album, library: library) {
          updateNowPlayingArtwork()
        }
        result.updated += 1
      }
      progress(result)
      if result.total.map({ result.checked == $0 }) ?? (page.rawCount < limit) { return result }
    }
  }
  private func cover(_ item: MusicItem, library: String?) -> Data? {
    covers[coverKey(item, library: library)]?.data
  }
  func cover(_ item: MusicItem?, origin: PlaybackOrigin? = nil) -> Data? {
    if let origin, !accepts(origin) { return nil }
    return item.flatMap { cover($0, library: origin?.library ?? browser?.libraryID) }
  }
  func coverTone(_ item: MusicItem, origin: PlaybackOrigin?) -> ArtworkTone? {
    guard let origin, accepts(origin) else { return nil }
    return covers[coverKey(item, library: origin.library)]?.tone
  }
  var playbackArtwork: Data? {
    current.flatMap { cover($0.track, library: $0.libraryID) }
  }
  private func authority(for entry: QueueEntry, replacement: UUID) -> PlaybackAuthority? {
    guard active != nil, let library = entry.libraryID, !library.isEmpty,
      browser?.libraries.contains(where: { $0.id == library }) == true
    else { return nil }
    return PlaybackAuthority(account: epoch, replacement: replacement, library: library)
  }
  private func prepared(_ entry: QueueEntry, source: MediaSource, diagnostic: DiagnosticContext?)
    -> PreparedEntry
  {
    let authority = authority(for: entry, replacement: playbackIntentID)
    return PreparedEntry(
      entry: entry, source: source, authority: authority,
      artwork: cover(entry.track, library: entry.libraryID),
      diagnostic: diagnostic?.handoff(scope: .nativeItem))
  }
  func displayCover(_ item: MusicItem, origin: PlaybackOrigin) async -> ArtworkCache.Display? {
    guard accepts(origin), !Task.isCancelled else { return nil }
    guard coverSource(item, library: origin.library).imageID != nil else {
      if let key = albumKey(item, library: origin.library) { covers.rememberAlbum(key, missing: true) }
      return nil
    }
    let display = covers.display(coverKey(item, library: origin.library))
    if display.data == nil { await loadCover(item, origin: origin) }
    guard !Task.isCancelled, accepts(origin) else { return nil }
    return display
  }
  func loadCover(_ item: MusicItem, origin: PlaybackOrigin? = nil) async {
    if let origin, !accepts(origin) { return }
    guard let service, let owner = libraryOwner(library: origin?.library ?? browser?.libraryID),
      !Task.isCancelled else { return }
    let source = coverSource(item, library: owner.library)
    var data: Data?
    if source.imageID != nil {
      data = try? await requestCover(source, owner: owner, service: service)
    }
    if !Task.isCancelled, acceptsLibraryOwner(owner), let key = albumKey(item, library: owner.library) {
      covers.rememberAlbum(key, missing: data == nil)
    }
  }
  private func libraryOwner(library: String?) -> LibraryOwner? {
    guard active != nil else { return nil }
    if let library {
      guard browser?.libraries.contains(where: { $0.id == library }) == true else { return nil }
      if libraryOwners[library] == nil { libraryOwners[library] = UUID() }
    }
    return LibraryOwner(
      account: epoch, library: library, root: library.flatMap { libraryOwners[$0] })
  }
  private func acceptsLibraryOwner(_ owner: LibraryOwner) -> Bool {
    guard active != nil, epoch == owner.account else { return false }
    return owner.library.map { root in
      browser?.libraries.contains(where: { $0.id == root }) == true
        && libraryOwners[root] == owner.root
    } ?? true
  }
  private func requestCover(
    _ item: MusicItem, owner: LibraryOwner?, service: any MusicCatalogServing
  ) async throws -> Data? {
    guard let owner, acceptsLibraryOwner(owner), !Task.isCancelled else { return nil }
    let library = owner.library
    let key = originalCoverKey(item, library: library)
    if let cached = covers[key]?.data { return Task.isCancelled ? nil : cached }
    let data = try await coverRequests.read(key, policy: .concurrent) { [weak self] in
      try await self?.prepareArtwork(item, key: key, owner: owner, service: service)
    }
    guard acceptsLibraryOwner(owner), !Task.isCancelled else { return nil }
    return data
  }
  private func prepareArtwork(
    _ item: MusicItem, key: CoverKey, owner: LibraryOwner, service: any MusicCatalogServing
  ) async throws -> Data? {
    guard let data = try await readCover(item, key: key, owner: owner, service: service),
      data.count <= 3_000_000, acceptsLibraryOwner(owner), !Task.isCancelled
    else { return nil }
    let tone = await artworkTone(data)
    guard acceptsLibraryOwner(owner), !Task.isCancelled else { return nil }
    let playing = current.map { coverKey($0.track, library: $0.libraryID) }
    covers.insert(.init(data: data, tone: tone), for: key, keeping: playing)
    return data
  }
  private func readCover(
    _ item: MusicItem, key: CoverKey, owner: LibraryOwner, service: any MusicCatalogServing
  ) async throws -> Data? {
    guard !Task.isCancelled, acceptsLibraryOwner(owner) else { return nil }
    let access = mediaStorage
    let downloaded = key.library.map { downloads?.contains(item, library: $0) == true } ?? false
    if let access {
      if downloaded, let saved = try? await storage.downloadCover(item, access: access) {
        return saved
      }
      if let saved = try? await storage.cachedArtwork(key, access: access),
        let valid = await prepareCover(saved) { return valid }
    }
    guard !Task.isCancelled, acceptsLibraryOwner(owner),
      let bytes = try await service.artwork(item: item), !Task.isCancelled,
      bytes.count <= 3_000_000, let data = await prepareCover(bytes),
      !data.isEmpty, data.count <= 3_000_000, !Task.isCancelled, acceptsLibraryOwner(owner)
    else { return nil }
    if let access {
      if let library = key.library, downloads?.contains(item, library: library) == true {
        try? await storage.saveDownloadCover(data, track: item, access: access)
      } else {
        try? await storage.cacheArtwork(data, key: key, access: access)
      }
    }
    return data
  }
  #if DEBUG
    func deferredCoverRequestForCheck(
      _ item: MusicItem, origin: PlaybackOrigin
    ) -> @MainActor @Sendable () async -> Void {
      guard accepts(origin), let service else { return {} }
      let owner = libraryOwner(library: origin.library)
      return { [weak self] in
        _ = try? await self?.requestCover(item, owner: owner, service: service)
      }
    }
  #endif
  private func retireCovers(except authorized: Set<String>?) {
    refreshingCovers?.task.cancel()
    guard let authorized else { coverRequests.clear(); return }
    coverRequests.clear { $0.library.map(authorized.contains) == false }
  }
  func saveNow() async throws {
    flushListening()
    guard let active, let lease = storageLease else { return }
    saveRevision += 1
    guard restoringQueue?.reading != true else { return }
    try await storage.saveIfCurrent(
      queueCheckpoint, account: active.id, lease: lease, revision: saveRevision)
  }
  private func observedPreparationTask(
    _ work: @escaping @MainActor @Sendable () async -> Void
  ) -> Task<Void, Never> {
    #if DEBUG
      let context = TransportCapture.shared.context()
      return Task { await TransportCapture.$caller.withValue(context, operation: work) }
    #else
      return Task { await work() }
    #endif
  }
  func play() {
    guard !macSelected, desktop?.activity.moving != true else { return }
    playCommandRevision &+= 1
    consumeElapsedSleepTimer()
    cancelAlbumPlay()
    startPlayback()
  }
  private func startPlayback(
    replacement: UUID? = nil, position: Double? = nil, diagnostic: DiagnosticContext? = nil,
    continuingIntent: UUID? = nil, incoming: IncomingPlayback? = nil
  ) {
    guard let current = queue.current, let api = service else { return }
    let generation = epoch
    let admission = playID
    let log =
      diagnostic
      ?? diagnostics.begin(
        phase == .failed ? .retry : .play, quality: DiagnosticQuality(queue.quality))
    if playbackDiagnostic !== log { playbackDiagnostic?.retire(.superseded) }
    playbackDiagnostic = log
    error = nil
    phase = .preparing
    let resumed = driver.resume(id: current.id)
    guard ownsCommand(generation, admission, current.id), playbackRequested else { return }
    if resumed {
      log?.event(.playback, .init(.native, .succeeded))
      if phase == .preparing { phase = .waiting }
      prepareNext()
      return
    }
    seekPresentation = nil
    preparation.cancel()
    retireSuccessor(.superseded)
    let request = replacement ?? UUID()
    playID = request
    var snapshot = queue
    if let position {
      snapshot.position = max(0, position)
    } else if let pendingIntent, pendingIntent.target == current,
      pendingIntent.authority.account == generation,
      authority(for: current, replacement: request) != nil
    {
      snapshot.position = pendingIntent.position
    }
    let state = snapshot
    let intent =
      continuingIntent
      ?? (position != nil ? pendingIntent?.authority.replacement ?? request : request)
    playbackIntentID = intent
    let replacementIntent = authority(for: current, replacement: intent).map {
      PlaybackReplacement(
        target: current, authority: $0, position: state.position,
        artwork: cover(current.track, library: current.libraryID),
        diagnostic: log?.handoff(scope: .nativeItem))
    }
    pendingIntent = replacementIntent
    if let replacementIntent { _ = driver.prepareReplacement(replacementIntent) }
    guard ownsCommand(generation, request, current.id), playbackRequested else { return }
    let failureOwner = diagnosticOwner
    log?.event(.playback, .init(.source, .preparing))
    let deadline = Task { [weak self, clock] in
      do { try await clock.sleep(clock.preparationTimeout) } catch { return }
      guard let self, !Task.isCancelled, self.ownsCommand(generation, request, current.id),
        self.playbackRequested
      else { return }
      let record = log?.event(.playback, .init(.source, .failed, reason: .deadline))
      self.phase = .failed
      let stopped = self.stopDriver(reason: .deadline)
      guard self.ownsCommand(generation, stopped, current.id), self.phase == .failed else { return }
      self.recordPlaybackFailure(
        ConnectionStepError(step: .preparationDeadline, error: PlaybackProblem.stalled),
        message: "Playback couldn’t prepare. Check your connection and tap Play to retry.",
        owner: failureOwner, diagnostic: record)
      self.persist()
    }
    let sourceLibrary = current.libraryID
    let sourceBrowser = browser
    let preparationIsCurrent: @MainActor @Sendable () -> Bool = { [weak self] in
      guard let self else { return false }
      return self.ownsMediaPreparation(generation, request, intent, current)
        && self.browser === sourceBrowser
    }
    let task = observedPreparationTask { [weak self] in
      defer {
        if let self, self.playID == request { self.preparation.finish() }
      }
      var step = ConnectionStepError.Step.playbackSource
      var sourceOwner: LibraryOwner?
      do {
        try Task.checkCancellation()
        guard let sourceLibrary, !sourceLibrary.isEmpty, let sourceBrowser else {
          throw PlaybackProblem.noSource
        }
        guard preparationIsCurrent() else { return }
        let admitted: Bool
        if incoming != nil {
          admitted = true
        } else if self?.downloads?.contains(current.track, library: sourceLibrary) == true,
          sourceBrowser.libraries.contains(where: { $0.id == sourceLibrary }) {
          admitted = true
        } else {
          admitted = await sourceBrowser.admitPlaybackLibrary(sourceLibrary)
        }
        try Task.checkCancellation()
        guard let self, preparationIsCurrent() else { return }
        guard admitted, let owner = self.libraryOwner(library: sourceLibrary) else {
          throw PlaybackProblem.noSource
        }
        sourceOwner = owner
        let mediaIsCurrent: @MainActor @Sendable () -> Bool = { [weak self] in
          guard let self, preparationIsCurrent() else { return false }
          return self.acceptsLibraryOwner(owner)
        }
        let negotiated: MediaSource
        if let incoming {
          negotiated = incoming.audio.source
        } else {
          negotiated = try await self.resolveMedia(
            api, library: sourceLibrary, track: current.track, quality: state.quality,
            isCurrent: mediaIsCurrent)
        }
        try Task.checkCancellation()
        guard mediaIsCurrent() else { return }
        let source = try negotiated.starting(at: state.position)
        step = .playbackAudio
        guard self.preparation.handOffToNative() else { return }
        self.nativeDiagnosticOwner = failureOwner
        let prepared = self.prepared(current, source: source, diagnostic: log)
        if let incoming {
          try await incoming.audio.start(prepared, state.position)
        } else {
          try await self.driver.start([prepared], position: state.position)
        }
        guard mediaIsCurrent() else { return }
        self.persist()
      } catch {
        guard let self, preparationIsCurrent(), !Task.isCancelled,
          sourceOwner.map(self.acceptsLibraryOwner) ?? true
        else { return }
        lazy var detail = ConnectionStepError(step: step, error: error)
        let record = log?.event(.playback) { .failure(detail, stage: .source) }
        self.phase = .failed
        let stopped = self.stopDriver()
        guard self.ownsCommand(generation, stopped, current.id), self.phase == .failed else {
          return
        }
        self.recordPlaybackFailure(
          detail, message: self.message(error is URLError ? detail : error),
          owner: failureOwner, diagnostic: record)
        self.persist()
        if error as? ClientError == .unauthorized { await self.logout(ifCurrent: self.epoch) }
        if error as? ClientError == .forbidden {
          self.banner?.occurrence = nil
          self.restoringQueue?.saved.remove([current.id])
          self.queue.remove([current.id])
          self.stopDriver()
          self.persist()
        }
      }
    }
    preparation = .source(task, deadline: deadline)
  }
  private func ownsMediaPreparation(
    _ generation: UUID, _ request: UUID, _ listening: UUID, _ entry: QueueEntry
  ) -> Bool {
    ownsCommand(generation, request, entry.id) && playbackIntentID == listening
      && playbackRequested && current?.libraryID == entry.libraryID
  }
  private func observeCurrentForCommand() -> Bool {
    let generation = epoch
    let request = playID
    let listening = playbackIntentID
    let requested = playbackRequested
    let failed = phase == .failed
    let failure = lastPlaybackFailure?.id
    let accepted = driver.observeCurrent()
    guard epoch == generation else { return false }
    if playID == request {
      return accepted
        || (failed && phase == .failed && lastPlaybackFailure?.id == failure)
    }
    return accepted && requested && playbackRequested && playbackIntentID == listening
  }
  private func ownsCommand(_ generation: UUID, _ request: UUID, _ occurrence: UUID?) -> Bool {
    epoch == generation && playID == request && current?.id == occurrence
  }
  func pause() {
    guard observeCurrentForCommand() else { return }
    let generation = epoch
    let occurrence = current?.id
    cancelAlbumPlay(reason: .userPause)
    playbackDiagnostic?.event(.intent, .init(.command, .paused, reason: .userPause))
    playbackDiagnostic?.retire(.userPause)
    playbackDiagnostic = nil
    retireSuccessor(.userPause)
    seekDiagnostic?.retire(.userPause)
    seekDiagnostic = nil
    phase = .paused
    pendingIntent = nil
    playID = UUID()
    let request = playID
    preparation.cancel()
    driver.pause()
    guard ownsCommand(generation, request, occurrence) else { return }
    if let occurrence { playbackReports?.observe(occurrence, at: queue.position, paused: true) }
    persist()
  }
  func yieldToMedia() {
    if playbackRequested { pause() }
    stopDriver()
    if current != nil { phase = .paused }
    cancelSleepTimer()
  }
  func toggle() { playbackRequested ? pause() : play() }
  func select(_ id: UUID) {
    guard let index = queue.entries.firstIndex(where: { $0.id == id }) else { return }
    replaceQueueTarget(at: index)
  }
  func next() {
    if queue.successor == nil && deferRestoredNavigation(forward: true) { return }
    guard let index = queue.nextIndex(repeating: repeatMode) else {
      pause()
      return
    }
    replaceQueueTarget(at: index, action: .next)
  }
  private func replaceQueueTarget(
    entries: [QueueEntry]? = nil, at index: Int, diagnostic: DiagnosticContext? = nil,
    action: DiagnosticAction = .selection, canonicalOrder: [UUID]? = nil, shuffle: Bool? = nil,
    playlistID: String? = nil, incoming: IncomingPlayback? = nil
  ) {
    cancelAlbumPlay()
    let generation = epoch
    let admission = playID
    let membership = queue.membershipRevision
    let mode = shuffleEnabled
    let order = canonicalQueueOrder
    let occurrence = current?.id
    func ownsReplacement(_ request: UUID, _ occurrence: UUID?) -> Bool {
      ownsCommand(generation, request, occurrence) && queue.membershipRevision == membership
        && shuffleEnabled == mode && canonicalQueueOrder == order
    }
    let target = (entries ?? queue.entries)[index]
    let log = diagnostic ?? diagnostics.begin(action, quality: DiagnosticQuality(queue.quality))
    guard ownsReplacement(admission, occurrence) else {
      log?.retire(.superseded)
      return
    }
    let advanced = playbackRequested && driver.advancePrepared(to: target.id)
    guard ownsReplacement(admission, advanced ? target.id : occurrence) else {
      log?.retire(.superseded)
      return
    }
    if advanced {
      playbackDiagnostic?.retire(.superseded)
      playbackDiagnostic = log
      log?.event(.playback, .init(.native, .succeeded))
      return
    }
    let request = UUID()
    let replacement = authority(for: target, replacement: request).map {
      PlaybackReplacement(
        target: target, authority: $0, position: incoming?.position ?? 0, artwork: cover(target.track, library: target.libraryID),
        diagnostic: log?.handoff(scope: .nativeItem))
    }
    let stopped = stopDriver(replacing: replacement)
    guard ownsReplacement(stopped, occurrence) else {
      log?.retire(.superseded)
      return
    }
    var replacementQueue = queue
    if let entries { replacementQueue.entries = entries }
    replacementQueue.index = index
    replacementQueue.position = incoming?.position ?? 0
    if let canonicalOrder {
      cancelQueueRestoration()
      canonicalQueueOrder = canonicalOrder
      replacementQueue.playlistID = playlistID
    }
    queue = replacementQueue
    if let shuffle { shuffleEnabled = shuffle }
    persist()
    startPlayback(replacement: request, position: incoming?.position, diagnostic: log, incoming: incoming)
  }
  func previous() {
    if queue.position > 3 {
      seek(0)
    } else if queue.index > 0 {
      select(queue.entries[queue.index - 1].id)
    } else if deferRestoredNavigation(forward: false) {
      return
    } else if repeatMode == .all, let last = queue.entries.last {
      select(last.id)
    }
  }
  private func deferRestoredNavigation(forward: Bool) -> Bool {
    guard let pending = restoringQueue, let occurrence = current?.id,
      let index = pending.saved.entries.firstIndex(where: { $0.id == occurrence }),
      repeatMode == .all || (forward ? index + 1 < pending.saved.entries.count : index > 0)
    else { return false }
    let request = playID
    return afterQueueRestoration { store in
      guard store.playID == request, store.current?.id == occurrence else { return }
      if forward { store.next() } else { store.previous() }
    }
  }
  func seekAlbum(_ seconds: Double, in album: AlbumTimeline) {
    guard let target = album.target(at: seconds), !outputBusy, !macSelected,
      observeCurrentForCommand(), !outputBusy, acceptsContinuation, accepts(album.boundary.origin),
      current?.id == album.occurrence, queueContents.id == album.boundary.membership
    else { return }
    if target.index == queueIndex {
      seekCurrent(target.position)
      return
    }
    playCommandRevision &+= 1
    queue.index = target.index
    queue.position = playbackRequested ? 0 : target.position
    rebuildAfterEdit(position: target.position, replacesCurrent: true)
  }
  func seek(_ seconds: Double, occurrence: UUID? = nil) {
    guard seconds.isFinite, observeCurrentForCommand() else { return }
    guard occurrence == nil || occurrence == current?.id else { return }
    seekCurrent(seconds)
  }
  private func seekCurrent(_ seconds: Double) {
    playCommandRevision &+= 1
    cancelAlbumPlay()
    let generation = epoch
    let command = playID
    let producer = current?.id
    seekDiagnostic?.retire(.superseded)
    let log = diagnostics.begin(.seek, quality: DiagnosticQuality(queue.quality))
    seekDiagnostic = log
    log?.event(.intent, .init(.seek, .started))
    let target = min(max(0, seconds), max(0, seekUpperBound - 0.05))
    if let current, driver.hasPending(current.id), playbackRequested {
      startPlayback(position: target, diagnostic: log)
      return
    }
    if let current, driver.hasPrepared(current.id),
      queue.quality == .original || driver.hasCompleteLocalFile(occurrence: current.id)
    {
      if driver.requiresSourceReplacementForSeek(occurrence: current.id, position: target) {
        if playbackRequested {
          rebuildAfterEdit(position: target)
        } else {
          choosePausedOriginalPosition(target, generation: generation, occurrence: producer)
        }
        return
      }
      let request = UUID()
      seekPresentation = (current.id, request, target)
      driver.seek(target, request: request)
      guard ownsCommand(generation, command, producer),
        seekPresentation == nil || seekPresentation?.request == request
      else { return }
      persist()
      return
    }
    if queue.quality != .original, playbackRequested, let current, driver.hasPrepared(current.id) {
      rebuildAfterEdit(position: target)
      return
    }
    if queue.quality == .original, !playbackRequested {
      choosePausedOriginalPosition(target, generation: generation, occurrence: producer)
      return
    }
    queue.position = target
    queue.normalize()
    if queue.quality != .original {
      if !playbackRequested, let producer {
        playbackReports?.observe(producer, at: queue.position, paused: true, seek: true)
      }
      rebuildAfterEdit()
    } else {
      driver.seek(queue.position)
      guard ownsCommand(generation, command, producer) else { return }
      persist()
    }
  }
  private func choosePausedOriginalPosition(
    _ target: Double, generation: UUID, occurrence: UUID?
  ) {
    let stopped = stopDriver(preservingOccurrence: true)
    guard ownsCommand(generation, stopped, occurrence), !playbackRequested else { return }
    queue.position = target
    queue.normalize()
    phase = .paused
    if let occurrence { playbackReports?.observe(occurrence, at: queue.position, seek: true) }
    persist()
  }
  func quality(_ quality: StreamQuality) {
    guard quality != queue.quality, observeCurrentForCommand() else { return }
    let generation = epoch
    let request = playID
    let producer = current?.id
    driver.pause()
    guard ownsCommand(generation, request, producer) else { return }
    queue.quality = quality
    rebuildAfterEdit()
  }
  func enqueue(_ track: MusicItem, next: Bool, origin: PlaybackOrigin? = nil) {
    guard
      let origin = origin
        ?? playbackOrigin(library: current?.libraryID ?? browser?.authorizedLibrary)
    else { return }
    enqueueSelection(PlaybackSelection(items: [track], origin: origin), next: next)
  }
  func remove(_ ids: Set<UUID>) {
    guard !ids.isEmpty else { return }
    if afterQueueRestoration({ $0.remove(ids) }) { return }
    removeOccurrences(ids)
  }
  func undoAddition(_ addition: QueueAddition) {
    func valid() -> Bool { !macSelected && !outputBusy && lastAddition == addition }
    guard addition.canUndo, valid() else { return }
    removeOccurrences(Set(queue.entries[addition.range].map(\.id)), valid: valid)
  }
  @discardableResult private func removeOccurrences(
    _ ids: Set<UUID>, pauseAtEnd: Bool = false, valid: () -> Bool = { true }
  ) -> UUID? {
    editQueue(
      { $0.remove(ids) }, commitOrder: {
        canonicalQueueOrder.removeAll { ids.contains($0) }
        if pauseAtEnd && playbackRequested { phase = .paused }
      }, valid: valid)
  }
  func moveNext(_ id: UUID) {
    if afterQueueRestoration({ $0.moveNext(id) }) { return }
    guard observeCurrentForCommand(), let current, current.id != id, queue.successor?.id != id,
      let from = queue.entries.firstIndex(where: { $0.id == id }) else { return }
    move(from: from, to: queue.index + 1)
  }
  func move(from: Int, to: Int) {
    guard queue.entries.indices.contains(from), to >= 0, to <= queue.entries.count else { return }
    if let pending = restoringQueue {
      let moved = queue.entries[from].id
      let before =
        queue.entries.indices.contains(to)
        ? queue.entries[to].id
        : queue.entries.last.flatMap { last in
          guard let index = pending.saved.entries.firstIndex(where: { $0.id == last.id }),
            pending.saved.entries.indices.contains(index + 1)
          else { return nil }
          return pending.saved.entries[index + 1].id
        }
      _ = afterQueueRestoration { store in
        let entries = store.queue.entries
        guard let from = entries.firstIndex(where: { $0.id == moved }) else { return }
        let to = before.flatMap { id in entries.firstIndex { $0.id == id } } ?? entries.count
        store.move(from: from, to: to)
      }
      return
    }
    moveOccurrence(from: from, to: to)
  }
  @discardableResult private func moveOccurrence(from: Int, to: Int, valid: () -> Bool = { true }) -> UUID? {
    editQueue(
      { $0.move(from: from, to: to) },
      commitOrder: {
        shuffleEnabled = false
        canonicalQueueOrder = []
      }, valid: valid)
  }

  enum UpcomingEdit { case remove, move(before: Int) }

  struct UpcomingUndo {
    fileprivate let membership: UUID
    fileprivate let revision: UUID
    fileprivate let removedOrigin: PlaybackOrigin?
    fileprivate let entries: [QueueEntry]
    fileprivate let offline: OfflineQueue?
    fileprivate let currentIndex: Int
    fileprivate let order: [UUID]
    fileprivate let shuffled: Bool
    fileprivate let record: LocalRecord?
    fileprivate let continuation: AlbumContinuation?
    fileprivate let mode: RepeatMode
    fileprivate let afterShuffle: Bool
  }

  func editUpcoming(_ edit: UpcomingEdit, at index: Int, membership: UUID, revision: UUID) -> UpcomingUndo? {
    guard index > queueIndex else { return nil }
    if case .move(let destination) = edit, destination <= queueIndex { return nil }
    return editQueueSong(edit, at: index, membership: membership, revision: revision)
  }

  func canRemoveQueueSong(_ entry: QueueEntry) -> Bool {
    entry.libraryID == nil || playbackOrigin(library: entry.libraryID) != nil
  }

  func editQueueSong(_ edit: UpcomingEdit, at index: Int, membership: UUID, revision: UUID) -> UpcomingUndo? {
    func valid() -> Bool {
      !macSelected && !outputBusy && !hasRemainingQueue && outputRevision == revision
        && queueContents.id == membership
    }
    guard valid(), current != nil, queueContents.entries.indices.contains(index) else { return nil }
    var restoredIndex = queueIndex
    let entries = queueContents.entries
    let offline = offlineQueue
    let order = canonicalQueueOrder
    let shuffled = shuffleEnabled
    let record = localRecord
    var decision = continuation
    let removedOrigin: PlaybackOrigin?
    let changed: UUID?
    switch edit {
    case .remove:
      let entry = entries[index]
      guard canRemoveQueueSong(entry) else { return nil }
      let removingCurrent = index == queueIndex
      let pauseAtEnd = removingCurrent && queue.successor == nil
      if removingCurrent {
        restoredIndex = pauseAtEnd ? max(0, index - 1) : index + 1
        if entries[restoredIndex].track.albumID != entry.track.albumID { decision = nil }
      }
      removedOrigin = playbackOrigin(library: entry.libraryID)
      changed = removeOccurrences([entry.id], pauseAtEnd: pauseAtEnd) {
        valid() && (removedOrigin.map { accepts($0) } ?? true)
      }
    case .move(let destination):
      removedOrigin = nil
      guard destination >= 0, destination <= entries.count,
        destination != index, destination != index + 1 else { return nil }
      changed = moveOccurrence(from: index, to: destination, valid: valid)
    }
    guard let changed, queueContents.id == changed,
      current?.id == entries[restoredIndex].id || queueContents.entries.isEmpty
    else { return nil }
    return UpcomingUndo(
      membership: changed, revision: outputRevision, removedOrigin: removedOrigin,
      entries: entries, offline: offline, currentIndex: restoredIndex, order: order, shuffled: shuffled,
      record: record, continuation: decision, mode: repeatMode, afterShuffle: shuffleEnabled)
  }

  func canUndoUpcoming(_ undo: UpcomingUndo) -> Bool {
    !macSelected && !hasRemainingQueue && queueContents.id == undo.membership
      && outputRevision == undo.revision && continuation == nil
      && repeatMode == undo.mode && shuffleEnabled == undo.afterShuffle
      && (undo.offline == nil || isOffline)
      && (undo.removedOrigin.map { accepts($0) } ?? true)
  }

  func undoUpcoming(_ undo: UpcomingUndo) {
    guard canUndoUpcoming(undo), !outputBusy else { return }
    editQueue({
      $0.entries = undo.entries
      $0.index = undo.currentIndex
    }, commitOrder: {
      if let offline = undo.offline {
        offlineQueue = OfflineQueue(restoring: offline, membershipRevision: queue.membershipRevision)
      }
      canonicalQueueOrder = undo.order
      shuffleEnabled = undo.shuffled
      localRecord = undo.record
      continuation = undo.continuation
    }, valid: { canUndoUpcoming(undo) && !outputBusy })
  }

  @discardableResult private func editQueue(
    _ edit: (inout QueueState) -> Void, commitOrder: () -> Void, valid: () -> Bool
  ) -> UUID? {
    let membership = queue.membershipRevision
    guard observeCurrentForCommand(), queue.membershipRevision == membership, valid() else { return nil }
    var edited = queue
    edit(&edited)
    let rebind = edited.current?.id == current?.id && edited.successor?.id != queue.successor?.id
    if rebind {
      guard retainCurrentBeforeFutureEdit(), queue.membershipRevision == membership, valid() else { return nil }
      edited = queue
      edit(&edited)
    }
    let replacesCurrent = edited.current?.id != current?.id
    queue = edited
    commitOrder()
    if replacesCurrent {
      rebuildAfterEdit(replacesCurrent: true)
    } else {
      if rebind { prepareNext() }
      persist()
    }
    return edited.membershipRevision
  }
  private func rebuildAfterEdit(position: Double? = nil, replacesCurrent: Bool = false) {
    let generation = epoch
    let producer = current?.id
    let resume = playbackRequested
    let stopped = stopDriver(preservingOccurrence: !replacesCurrent)
    guard ownsCommand(generation, stopped, producer) else { return }
    persist()
    if resume && current != nil {
      startPlayback(position: position)
    } else {
      phase = .paused
    }
  }
  private func updateNowPlayingArtwork() {
    artworkTask?.cancel()
    let request = UUID()
    artworkRequest = request
    guard let entry = current, let api = service, let account = active?.id else { return }
    if let data = covers.nowPlaying(coverKey(entry.track, library: entry.libraryID)) {
      driver.updateArtwork(data, occurrence: entry.id)
      return
    }
    driver.updateArtwork(nil, occurrence: entry.id)
    let generation = epoch
    let owner = libraryOwner(library: entry.libraryID)
    let source = coverSource(entry.track, library: entry.libraryID)
    artworkTask = Task { [weak self] in
      let data = try? await self?.requestCover(source, owner: owner, service: api)
      guard let self, !Task.isCancelled, self.epoch == generation,
        self.active?.id == account, self.artworkRequest == request,
        self.current?.id == entry.id, self.current?.track == entry.track
      else { return }
      guard let data, data.count <= 3_000_000 else { return }
      self.driver.updateArtwork(data, occurrence: entry.id)
    }
  }
  private func receive(_ event: DriverEvent) {
    guard active != nil, phase != .failed else { return }
    switch event {
    case .sourceDuration(let id, let duration):
      guard current?.id == id else { return }
      sourceDuration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    case .timeline(let id, let duration, let seekableEnd):
      guard current?.id == id else { return }
      nativeDuration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
      self.seekableEnd = seekableEnd.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    case .seekCancelled(let id, let request):
      guard current?.id == id, seekPresentation?.request == request else { return }
      seekPresentation = nil
    case .position(let id, let seconds), .seekCompleted(let id, let seconds, _):
      guard current?.id == id, seconds.isFinite else { return }
      if case .seekCompleted(_, _, let request) = event {
        guard request == seekPresentation?.request else { return }
        seekPresentation = nil
      }
      let prior =
        pendingIntent?.target.id == id ? pendingIntent?.position ?? queue.position : queue.position
      queue.position = max(0, seconds)
      if case .seekCompleted = event {
        playbackReports?.observe(id, at: queue.position, seek: true)
      } else if playing {
        if seekPresentation == nil { countListening(from: prior) }
        playbackReports?.observe(id, at: queue.position)
      }
      if pendingIntent?.target.id == id { pendingIntent = nil }
      let second = Int(seconds)
      if case .seekCompleted = event {
        seekDiagnostic?.event(.playback, .init(.seek, .succeeded))
        seekDiagnostic = nil
        persist()
      } else if second != lastSavedSecond && second % 5 == 0 {
        lastSavedSecond = second
        persist()
      }
    case .advanced(let id):
      if id != current?.id {
        guard playbackRequested, queue.lookahead(repeating: repeatMode)?.id == id else { return }
        playbackReports?.stop(current?.id)
        clearTimeline()
        queue.index += 1
        queue.position = 0
        persist()
      }
      prepareNext()
      updateNowPlayingArtwork()
    case .state(let occurrence, let state):
      guard current?.id == occurrence, playbackRequested else { return }
      if state == .playing, let entry = current,
        !playing || playbackReports?.needsStart(occurrence) == true
      {
        playbackReports?.playing(
          entry.track.id, occurrence: occurrence, at: queue.position,
          source: driver.currentSource(occurrence))
      }
      phase = state == .playing ? .playing : .waiting
      if state == .playing { acceptRecentAlbum(occurrence) }
    case .finished(let id):
      guard current?.id == id else { return }
      finishCurrent()
    case .failure, .failureDetails:
      let detail: ConnectionStepError
      if case .failureDetails(let occurrence, let failure) = event {
        guard current?.id == occurrence else { return }
        detail = failure
      } else {
        detail = ConnectionStepError(step: .playbackAudio, error: PlaybackProblem.nativeStart)
      }
      let expired = detail.category == .expiredAudioSession
        || (detail.diagnosticDomain == .avFoundation && detail.code == -11819)
      recordPlaybackFailure(
        detail, message: expired ? detail.localizedDescription
          : "Playback stopped. Check your connection and tap Play to retry.",
        owner: nativeDiagnosticOwner)
      cancelAlbumPlay()
      playID = UUID()
      preparation.cancel()
      retireSuccessor(.sourceRetired)
      pendingIntent = nil
      seekPresentation = nil
      phase = .failed
      playbackReports?.stop(current?.id, failed: true)
      persist()
    }
  }
  private func finishCurrent() {
    pendingIntent = nil
    listeningProgress = .counting(seconds: 0, start: .new)
    playbackReports?.stop(current?.id, at: playbackDuration)
    let listening = playbackIntentID
    let reachedSleepStop = sleepStop?.target == current?.id
    if reachedSleepStop { sleepStop = nil }
    let advance = playbackRequested && preparation.pendingAlbum == nil && !reachedSleepStop
    let completion =
      advance
      ? queue.completion(repeating: repeatMode, failedSuccessor: nextRequiresRetry) : .stop
    playbackDiagnostic?.event(.playback, .init(.native, .ended))
    playbackDiagnostic?.retire(.sourceRetired)
    playbackDiagnostic = nil
    clearTimeline()
    artworkRequest = UUID()
    artworkTask?.cancel()
    phase = .paused
    if preparation.pendingAlbum == nil {
      playID = UUID()
      preparation.cancel()
    }
    retireSuccessor(.sourceRetired)
    queue.position = 0
    if advance, repeatMode != .one, queue.successor == nil,
      deferRestoredNavigation(forward: true)
    {
      persist()
      return
    }
    switch completion {
    case .stop:
      if advance { localRecord = nil }
    case .awaitRetry(let index):
      queue.index = index
      phase = .failed
      banner = (UUID(), "The next track couldn’t load. Tap Play to retry.", current?.id)
    case .play(let index):
      queue.index = index
      startPlayback(position: 0, continuingIntent: listening)
    }
    persist()
  }
  var listeningTimeRevision: UInt64 { listeningMeter.revision }
  func listeningTimeIsCurrent(_ revision: UInt64) -> Bool {
    listeningMeter.snapshotIsCurrent(revision)
  }
  func flushListening() {
    if let access = mediaStorage { listeningMeter.flush(at: clock.now(), access: access) }
  }
  func listeningTime() async throws -> ListeningDevice {
    guard let access = mediaStorage else { throw CancellationError() }
    let snapshot = try await listeningMeter.snapshot(at: clock.now(), access: access)
    guard !Task.isCancelled, storageLease == access.lease else { throw CancellationError() }
    return snapshot
  }
  private func countListening(from prior: Double) {
    guard let entry = current, entry.track.kind == "Audio",
      let library = entry.libraryID, let access = mediaStorage else { return }
    let now = clock.now()
    guard let advance = listeningMeter.advance(
      from: prior, to: queue.position, duration: nativeDuration ?? sourceDuration,
      at: now, access: access, item: (library, entry.track.id)),
      case .counting = listeningProgress,
      let start = listeningProgress.advance(by: advance, duration: playbackDuration),
      let owner = libraryOwner(library: library) else { return }
    let play = ListeningHistory.Play(song: entry.track.id, album: entry.track.albumID, date: now)
    let previous = listeningWrite
    listeningWrite = Task { [weak self, occurrence = entry.id] in
      await previous?.value
      guard !Task.isCancelled, self?.acceptsLibraryOwner(owner) == true else { return }
      do {
        try await access.storage.recordListening(
          play, occurrence: occurrence, start: start, in: library, access: access)
        if !Task.isCancelled, self?.acceptsLibraryOwner(owner) == true {
          self?.listeningRevision &+= 1
        }
      } catch { return }
    }
  }
  func listeningItems(in library: String? = nil) async throws -> ListeningItems {
    guard let access = mediaStorage, let browser else { throw CancellationError() }
    let roots = library.map { [$0] } ?? browser.libraries.map(\.id)
    let owners = roots.compactMap { libraryOwner(library: $0) }
    guard !roots.isEmpty, roots.count == owners.count else { throw CancellationError() }
    await listeningWrite?.value
    let now = clock.now()
    _ = try await listeningMeter.snapshot(at: now, access: access)
    let items = try await storage.listeningItems(
      libraries: roots, sharing: library == nil, access: access, now: now)
    guard !Task.isCancelled, storageLease == access.lease, owners.allSatisfy({ acceptsLibraryOwner($0) })
    else { throw CancellationError() }
    return items
  }

  func listeningHistory(in library: String) async throws -> ListeningHistory {
    guard let owner = libraryOwner(library: library), let access = mediaStorage
    else { throw CancellationError() }
    await listeningWrite?.value
    guard !Task.isCancelled, acceptsLibraryOwner(owner) else { throw CancellationError() }
    let history = try await storage.listeningHistory(in: library, access: access, now: clock.now())
    guard !Task.isCancelled, acceptsLibraryOwner(owner) else { throw CancellationError() }
    return history
  }
  func loadRecentAlbums() async {
    guard let browser, let library = browser.libraryID, let account = active?.id else { return }
    let generation = epoch
    let scope = browser.scope
    let request = UUID()
    recentLoadID = request
    let ids = try? await storage.recentAlbums(account: account, library: library)
    guard epoch == generation, active?.id == account, self.browser === browser,
      recentLoadID == request, browser.scope == scope, !Task.isCancelled
    else { return }
    await browser.loadRecentAlbums(ids, scope: scope)
  }
  private func acceptRecentAlbum(_ occurrence: UUID) {
    guard recentOccurrence != occurrence, current?.id == occurrence,
      let album = current?.track.albumID, let library = current?.libraryID,
      let account = active?.id, let lease = storageLease
    else { return }
    recentOccurrence = occurrence
    recentRevision += 1
    let acceptedRevision = recentRevision
    recentLoadID = UUID()
    let generation = epoch
    let storage = storage
    recentTask = Task { [weak self] in
      guard let self, self.epoch == generation, self.active?.id == account,
        self.storageLease == lease
      else { return }
      try? await storage.acceptRecentAlbum(
        account: account, lease: lease, library: library, album: album, revision: acceptedRevision)
      guard self.epoch == generation, self.active?.id == account else { return }
      if self.browser?.libraryID == library { await self.loadRecentAlbums() }
    }
  }
  func retryNext() {
    guard playbackRequested, nextRequiresRetry else { return }
    retireSuccessor(.superseded)
    prepareNext(
      diagnostic: diagnostics.begin(
        .retry, quality: DiagnosticQuality(queue.quality), role: .successor))
  }
  private func retireSuccessor(_ reason: DiagnosticReason) {
    guard let retired = successorPreparation else { return }
    successorPreparation = nil
    retired.task?.cancel()
    retired.diagnostic?.retire(reason)
  }
  private func resolveMedia(
    _ api: any MusicCatalogServing, library: String, track: MusicItem, quality: StreamQuality,
    isCurrent: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> MediaSource {
    if let local = try await downloads?.source(track, library: library) { return local }
    guard isCurrent() else { throw CancellationError() }
    return try await api.media(
      library: library, trackID: track.id, quality: quality, isCurrent: isCurrent)
  }
  private func prepareNext(diagnostic: DiagnosticContext? = nil) {
    guard playbackRequested, let api = service, let current,
      sleepStop?.target != current.id,
      let entry = queue.lookahead(repeating: repeatMode)
    else {
      retireSuccessor(.superseded)
      return
    }
    guard successorPreparation?.occurrence != entry.id else { return }
    retireSuccessor(.superseded)
    guard driver.hasPrepared(current.id), !driver.hasPrepared(entry.id) else { return }
    let attempt = UUID()
    let log = diagnostic ?? playbackDiagnostic?.handoff(role: .successor)
    guard let sourceLibrary = entry.libraryID,
      let sourceOwner = libraryOwner(library: sourceLibrary),
      let currentLibrary = current.libraryID,
      let currentOwner = libraryOwner(library: currentLibrary)
    else {
      successorPreparation = SuccessorPreparation(
        id: attempt, occurrence: entry.id, diagnostic: log, phase: .failed)
      log?.event(.playback) {
        .failure(
          ConnectionStepError(step: .playbackSource, error: PlaybackProblem.noSource),
          stage: .source)
      }
      return
    }
    let quality = queue.quality
    let generation = epoch
    let request = playID
    let listening = playbackIntentID
    let ownsSource: @MainActor @Sendable () -> Bool = { [weak self] in
      guard let self, self.successorPreparation?.id == attempt else { return false }
      return self.ownsMediaPreparation(generation, request, listening, current)
        && self.acceptsLibraryOwner(currentOwner) && self.acceptsLibraryOwner(sourceOwner)
        && self.queue.lookahead(repeating: self.repeatMode) == entry
    }
    let mediaIsCurrent: @MainActor @Sendable () -> Bool = { [weak self] in
      guard let self, ownsSource(), self.driver.hasPrepared(current.id) else { return false }
      return ownsSource()
    }
    let task = observedPreparationTask { [weak self] in
      do {
        try Task.checkCancellation()
        guard let owner = self else { return }
        let source = try await owner.resolveMedia(
          api, library: sourceLibrary, track: entry.track, quality: quality,
          isCurrent: mediaIsCurrent)
        try Task.checkCancellation()
        guard let self, mediaIsCurrent() else { return }
        try await self.driver.append(
          self.prepared(entry, source: source, diagnostic: log), isCurrent: mediaIsCurrent)
        guard !Task.isCancelled, ownsSource() else { return }
        self.successorPreparation?.phase = .awaitingTurn
      } catch {
        guard let self, !Task.isCancelled, mediaIsCurrent() else { return }
        if error as? ClientError == .unauthorized {
          await self.logout(ifCurrent: self.epoch)
        } else {
          log?.event(.playback) {
            .failure(ConnectionStepError(step: .playbackSource, error: error), stage: .source)
          }
          guard self.successorPreparation?.id == attempt else { return }
          self.successorPreparation?.phase = .failed
        }
      }
    }
    successorPreparation = SuccessorPreparation(
      id: attempt, occurrence: entry.id, diagnostic: log, phase: .loading(task))
  }
  func persist() {
    if !playing { flushListening() }
    guard let active, let lease = storageLease, restoringQueue?.reading != true else { return }
    saveRevision += 1
    let snapshot = queueCheckpoint
    let storage = storage
    let revision = saveRevision
    Task {
      try? await storage.saveIfCurrent(
        snapshot, account: active.id, lease: lease, revision: revision)
    }
  }
  #if DEBUG
    struct TransportAcceptanceLease: Sendable {
      fileprivate let epoch: UUID
      fileprivate let intent: UUID
    }
    enum TransportAcceptanceAction {
      case play(PlaybackSelection)
      case next, pause
    }
    @MainActor private final class TransportActivationReceipt {
      let storeIdentity: ObjectIdentifier
      private(set) var accepted: TransportAcceptanceLease?
      init(store: PlayerStore) { storeIdentity = ObjectIdentifier(store) }
      func accept(store: PlayerStore, lease: TransportAcceptanceLease) {
        guard accepted == nil, storeIdentity == ObjectIdentifier(store) else { return }
        accepted = lease
      }
    }
    @TaskLocal private static var transportActivationReceipt: TransportActivationReceipt?
    func activateTransportAcceptance(_ connection: Connection) async -> TransportAcceptanceLease? {
      let receipt = TransportActivationReceipt(store: self)
      await Self.$transportActivationReceipt.withValue(receipt) { await activate(connection) }
      guard let accepted = receipt.accepted, ownsTransportAcceptance(accepted) else { return nil }
      return accepted
    }
    func transportAcceptanceLease() -> TransportAcceptanceLease? {
      guard active != nil else { return nil }
      return TransportAcceptanceLease(epoch: epoch, intent: playID)
    }
    func ownsTransportAcceptance(_ lease: TransportAcceptanceLease) -> Bool {
      epoch == lease.epoch && playID == lease.intent
    }
    func performTransportAcceptance(
      _ action: TransportAcceptanceAction, owned lease: TransportAcceptanceLease
    ) throws -> TransportAcceptanceLease {
      guard !Task.isCancelled, ownsTransportAcceptance(lease) else { throw CancellationError() }
      switch action {
      case .play(let selection): playSelection(selection)
      case .next: next()
      case .pause: pause()
      }
      return TransportAcceptanceLease(epoch: epoch, intent: playID)
    }
    func retireTransportAcceptance(owned lease: TransportAcceptanceLease) -> Bool {
      guard ownsTransportAcceptance(lease) else { return false }
      retire()
      busy = false
      isFixture = false
      return true
    }
  #endif
  func logout() async { await logout(ifCurrent: nil) }
  private func logout(ifCurrent generation: UUID?) async {
    guard pendingSignOut == nil, generation == nil || generation == epoch else { return }
    let old = active
    let session = generation == nil ? service : nil
    retire()
    isFixture = false
    guard let old else {
      busy = false
      return
    }
    self.session = .ending(old, expired: generation != nil)
    connections.removeAll { $0.id == old.id }
    busy = false
    await finishSignOut()
    guard let session else { return }
    let retiredEpoch = epoch
    busy = true
    defer { if epoch == retiredEpoch { busy = false } }
    do { try await session.endSession() } catch ClientError.unauthorized {
      return
    } catch {
      if epoch == retiredEpoch, active == nil, pendingSignOut == nil {
        self.error =
          "Signed out on this device. Jellyfin could not confirm that the server session ended."
      }
    }
  }
  func finishSignOut() async {
    guard !busy, case .ending(let connection, let expired) = session else { return }
    let account = connection.id
    busy = true
    var complete = true
    do { try await eraseCredentials(for: account) } catch { complete = false }
    do { try await storage.removeSavedConnection(account: account) } catch { complete = false }
    if complete {
      session = expired ? .recovery(.expired(connection)) : .signedOut(suggested: nil)
    }
    error = complete ? nil : "Some saved account data could not be removed. Retry sign-out."
    busy = false
  }
  private func message(_ error: Error) -> String {
    if let stepError = error as? ConnectionStepError { return stepError.errorDescription! }
    if let urlError = error as? URLError {
      return ClientError.transport(urlError).errorDescription!
    }
    if let problem = error as? PlaybackProblem { return problem.errorDescription! }
    if let issue = error as? DownloadError { return issue.localizedDescription }
    return (error as? ClientError)?.errorDescription
      ?? "Couldn’t complete that action. Check your connection and try again."
  }
}
