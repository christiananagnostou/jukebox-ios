import SwiftUI

@MainActor private final class DownloadEvents: NSObject, UIApplicationDelegate {
  weak var store: PlayerStore?
  func application(
    _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    guard let store, let transfers = store.musicTransfers, transfers.identifier == identifier
    else {
      completionHandler()
      return
    }
    transfers.reconnect(completion: completionHandler)
    Task { await store.bootstrap() }
  }
}

@main struct JukeboxApp: App {
  @UIApplicationDelegateAdaptor(DownloadEvents.self) private var downloadEvents
  @State private var store: PlayerStore
  @State private var started = false
  private let fixture: FixtureCatalog
  private let profiling: ProfilingRun?
  #if DEBUG || CATALOG_SCALE_FIXTURE
    private let scaleInput: IndexedCatalogInput?
    private let scaleRejected: Bool
    @State private var scaleCleanupComplete = false
  #endif
  #if DEBUG
    private let transportLaunch: TransportControlLaunch
    private let artworkCheckID: UUID?
    private let disconnectOnTap: AsyncStream<Void>.Continuation?
  #endif
  private let engine: NativePlayer
  private let arguments: [String]
  private let profilingLaunch: ProfilingLaunch
  private let startupWasFresh: Bool
  private let storageForAcceptance: LibraryStorage
  private let vaultForAcceptance: any TokenVault
  @Environment(\.scenePhase) private var scenePhase
  init() {
    let args = ProcessInfo.processInfo.arguments
    arguments = args
    #if DEBUG
      let presentation = CatalogFixtures.Presentation(arguments: Array(args.dropFirst()))
      let launches = presentation.diagnosticLaunches(arguments: Array(args.dropFirst()))
      let transport = launches.transport
      let profileInput = launches.profile
      let scaleLaunch = launches.scale
      transportLaunch = transport
      let transportAttempted = transport.isAttempted
      let presentationAttempted = presentation.isAttempted
    #else
      let transport = TransportControlLaunch(arguments: Array(args.dropFirst()))
      let profileInput: ProfilingLaunch =
        transport.isAttempted ? .rejected : ProfilingLaunch(arguments: args)
      let transportAttempted = transport.isAttempted
      let presentationAttempted = false
      #if CATALOG_SCALE_FIXTURE
        let scaleLaunch = IndexedCatalogLaunch(arguments: args)
      #endif
    #endif
    #if DEBUG || CATALOG_SCALE_FIXTURE
      scaleInput = scaleLaunch.input
      scaleRejected = scaleLaunch.isRejected
      let scaleAttempted = scaleLaunch.isAttempted
    #else
      let scaleAttempted = false
    #endif
    #if DEBUG
      let artworkFlags = args.filter { $0.hasPrefix("--artwork-check=") }
      if !transportAttempted, !presentationAttempted, !scaleAttempted, !profileInput.isAttempted,
        args.contains("--fixture"), !args.contains("--integration"), artworkFlags.count == 1,
        let id = UUID(uuidString: String(artworkFlags[0].dropFirst("--artwork-check=".count)))
      {
        artworkCheckID = id
        AppLog.beginAcceptance(id)
      } else {
        artworkCheckID = nil
        if case .run(let runID) = transport { AppLog.beginAcceptance(runID) }
      }
    #endif
    profilingLaunch = profileInput
    let profileID = profileInput.runID
    let fixtureMode =
      args.contains("--fixture") || scaleAttempted || transportAttempted || presentationAttempted
      || profileInput.isAttempted
    let integrationMode = args.contains("--integration")
    let transportMode: DiagnosticLaunchMode?
    #if DEBUG
      if transport.isAttempted || artworkCheckID != nil {
        if case .rejected = transport {
          transportMode = .rejected
        } else {
          transportMode = .acceptance
        }
      } else {
        transportMode = nil
      }
    #else
      transportMode = nil
    #endif
    let scaleMode: DiagnosticLaunchMode?
    #if DEBUG || CATALOG_SCALE_FIXTURE
      scaleMode = scaleLaunch.isAttempted ? (scaleLaunch.isRejected ? .rejected : .invented) : nil
    #else
      scaleMode = nil
    #endif
    let mode = DiagnosticLaunchMode(
      profiling: profileInput, transport: transportMode, scale: scaleMode,
      fixture: fixtureMode, integration: integrationMode)
    let diagnostics = AppLog.makeSession(mode: mode)
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[
      0]
    var profileAudio: URL?
    typealias Startup = (LibraryStorage, String, any TokenVault, Bool)
    func diskStartup(_ root: URL, vault: any TokenVault, fresh: Bool = false) -> Startup {
      let storage = LibraryStorage(persistentDirectory: root)
      let idURL = root.appendingPathComponent("installation-id")
      let id = (try? String(contentsOf: idURL, encoding: .utf8)) ?? UUID().uuidString
      if !FileManager.default.fileExists(atPath: idURL.path) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? id.write(to: idURL, atomically: true, encoding: .utf8)
      }
      return (storage, id, vault, fresh)
    }
    func normalStartup() -> Startup {
      profileInput.startup(
        normal: {
          let root = support.appendingPathComponent(
            fixtureMode ? "JukeboxDemo" : integrationMode ? "JukeboxIntegration" : "Jukebox")
          return diskStartup(root, vault: fixtureMode ? MemoryVault() : KeychainVault())
        },
        fixture: { id in
          guard let audio = try? ProfilingFixtureFiles.prepareAudio(support: support, runID: id)
          else {
            return (LibraryStorage(), UUID().uuidString, MemoryVault(), false)
          }
          profileAudio = audio
          return diskStartup(audio.deletingLastPathComponent(), vault: MemoryVault(), fresh: true)
        }, isolated: { (LibraryStorage(), UUID().uuidString, MemoryVault(), false) })
    }
    func configuredStartup() -> Startup {
      if profileInput.isRejected {
        return (LibraryStorage(), UUID().uuidString, MemoryVault(), false)
      }
      #if DEBUG || CATALOG_SCALE_FIXTURE
        return scaleLaunch.startup(
          normal: normalStartup,
          accepted: { input in
            let root = support.appendingPathComponent(input.directory, isDirectory: true)
            let fresh = !FileManager.default.fileExists(atPath: root.path)
            guard fresh && !input.cleanup else {
              return (LibraryStorage(), UUID().uuidString, MemoryVault(), false)
            }
            return diskStartup(root, vault: MemoryVault(), fresh: true)
          }, rejected: { (LibraryStorage(), UUID().uuidString, MemoryVault(), false) })
      #else
        return normalStartup()
      #endif
    }
    #if DEBUG
      let startup: Startup = transport.startup(
        normal: configuredStartup,
        isolated: {
          if case .interactive(let run) = transport, args.contains("--download-library") {
            let folder = FileManager.default.temporaryDirectory
              .appendingPathComponent("download-test-" + run.uuidString, isDirectory: true)
            return diskStartup(folder, vault: MemoryVault())
          }
          return (LibraryStorage(), UUID().uuidString, MemoryVault(), false)
        })
    #else
      let startup = configuredStartup()
    #endif
    startupWasFresh = startup.3
    let storage = startup.0
    let deviceID = startup.1
    storageForAcceptance = storage
    #if DEBUG
      let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      let fixtureTails = transport.runID.flatMap {
        try? TransportControlFiles.prepareTails(in: caches, runID: $0)
      }
      let native = NativePlayer(
        muted: profileID == nil && (fixtureMode || args.contains("--muted")),
        tailDirectory: fixtureTails
          ?? PlaybackTailFiles.startupDirectory(integration: integrationMode, support: support),
        tailsEnabled: !transportAttempted || fixtureTails != nil)
    #else
      let native = transport.startup(
        normal: {
          NativePlayer(
            muted: profileID == nil && (fixtureMode || args.contains("--muted")),
            tailDirectory: PlaybackTailFiles.startupDirectory(
              integration: integrationMode, support: support))
        }, isolated: { NativePlayer(muted: true, tailsEnabled: false) })
    #endif
    engine = native
    let vault = startup.2
    vaultForAcceptance = vault
    let accountFixture: (any HTTPTransport)?
    #if DEBUG
      if case .interactive = transport, args.contains("--disconnected") {
        disconnectOnTap = nil
        accountFixture = DisconnectedFixture()
      } else if case .interactive = transport, args.contains("--quick-connect-fixture") {
        let reconnect =
          args.contains("--offline-first-reconnect") ? AsyncStream<Void>.makeStream() : nil
        disconnectOnTap = reconnect?.continuation
        accountFixture = QuickConnectFixtureHTTP(
          codesEnabled: !args.contains("--codes-disabled"), firstReconnect: reconnect?.stream)
      } else {
        disconnectOnTap = nil
        accountFixture = nil
      }
    #else
      accountFixture = nil
    #endif
    let model = PlayerStore(
      storage: storage, vault: vault, driver: native, deviceID: deviceID, diagnostics: diagnostics,
      authenticationTransport: accountFixture ?? LiveHTTP(),
      prepareCover: { await MusicCoverThumbnail.prepare($0) },
      artworkTone: { await ArtworkTone.extract(from: $0) },
      factory: {
        try JellyfinClient(
          connection: $0, token: $1, deviceID: deviceID, transport: accountFixture ?? LiveHTTP())
      })
    native.onRemote = { [weak model] action in model?.handleRemote(action) }
    store = model
    let catalogFixture = FixtureCatalog(
      source: profileAudio ?? Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
      delay: args.contains("--slow-fixture") ? .seconds(1) : .zero,
      catalogFailure: args.contains("--fixture") && args.contains("--catalog-error")
        ? .unavailable : nil,
      catalogSongLimit: fixtureMode && args.contains("--window-fixture") ? 160 : nil,
      singleLibrary: fixtureMode && args.contains("--single-library"),
      longAlbum: fixtureMode && args.contains("--long-album"),
      readOnlyMix: fixtureMode && args.contains("--read-only-mix"))
    #if DEBUG
      var configured = catalogFixture
      if case .interactive(let run) = transport {
        if args.contains("--hold-years") { configured.listingGate = .init(.years) }
        if args.contains("--hold-library") { configured.listingGate = .init(.library) }
        if args.contains("--hold-home") { configured.listingGate = .init(.home) }
        if args.contains("--retry-song-page") { configured.songPageRetry = .init() }
        if args.contains("--hold-song") { configured.listingGate = .init(.song) }
        if args.contains("--hold-album") { configured.listingGate = .init(.album) }
        if args.contains("--hold-transport") {
          configured.listingGate = .init(.transport)
          configured.playbackRetry = .init()
        }
        configured.listingGate?.listenForRelease(in: run)
        if catalogFixture.catalogFailure != nil { configured.libraryRetry = .init() }
      }
      fixture = configured
    #else
      fixture = catalogFixture
    #endif
    profiling =
      startup.3
      ? profileID.map {
        ProfilingRun(
          id: $0, fixture: catalogFixture, native: native,
          backgroundUsingSettings: args.contains("--profile-background-settings"))
      } : nil
    if !fixtureMode, !integrationMode, profileID == nil {
      model.musicTransfers = MusicTransferSession(root: storage.directory)
      downloadEvents.store = model
    }
    #if DEBUG
      if case .interactive(let id) = transport, args.contains("--download-library"),
        FixtureCatalog.downloadPort != nil
      {
        model.musicTransfers = MusicTransferSession(
          root: storage.directory,
          configuration: MusicTransferSession.configuration(
            identifier: "dev.jukebox.ios.fixture." + id.uuidString),
          batchSize: 2)
        downloadEvents.store = model
      }
    #endif
  }
  #if DEBUG && LIVE_MUSIC_ACCEPTANCE && AUDIO_CLOCK_ACCEPTANCE
    private var queueMeasurement: QueueResumeAcceptance? {
      let env = ProcessInfo.processInfo.environment
      guard case .interactive(let run) = transportLaunch,
        let request = env["JUKEBOX_QUEUE_SAMPLE"]?.split(separator: ":"), request.count == 2,
        UUID(uuidString: String(request[0])) == run,
        let seconds = env["JUKEBOX_QUEUE_DEADLINE"].flatMap(Double.init), seconds.isFinite
      else { return nil }
      return QueueResumeAcceptance(
        run: run, operation: String(request[1]), deadline: Date(timeIntervalSince1970: seconds),
        native: engine)
    }
  #endif
  @ViewBuilder private var presentation: some View {
    let screen = AppPresentation(store: store, fixture: fixture, arguments: arguments)
    #if DEBUG
      if let disconnectOnTap {
        screen.contentShape(Rectangle()).simultaneousGesture(
          TapGesture().onEnded { _ in disconnectOnTap.finish() })
      } else {
        #if LIVE_MUSIC_ACCEPTANCE && AUDIO_CLOCK_ACCEPTANCE
          if let queueMeasurement {
            queueMeasurement
          } else {
            screen
          }
        #else
          screen
        #endif
      }
    #else
      screen
    #endif
  }
  var body: some Scene {
    WindowGroup {
      presentation.task {
        guard !started else { return }
        started = true
        if profilingLaunch.isRejected || (profilingLaunch.runID != nil && !startupWasFresh) {
          return
        }
        #if DEBUG
          if transportLaunch.isAttempted {
            switch transportLaunch {
            case .run(let runID):
              await TransportAcceptance.run(
                runID: runID, store: store, native: engine, vault: vaultForAcceptance,
                fixture: fixture)
            case .accountSignIn:
              await store.bootstrap(autoConnect: false)
            case .interactive:
              #if LIVE_MUSIC_ACCEPTANCE && AUDIO_CLOCK_ACCEPTANCE
                if queueMeasurement != nil { return }
              #endif
              if arguments.contains("--disconnected") {
                if let server = try? ServerAddress("https://fixture.invalid") {
                  let account = Connection(
                    server: server, userID: "invented-listener", username: "Demo listener")
                  try? await storageForAcceptance.saveConnections([account])
                  try? await vaultForAcceptance.write("invented", account: account.id)
                }
                await store.bootstrap()
              } else if arguments.contains("--quick-connect-fixture") {
                let useSaved = arguments.contains("--example-saved-connections")
                if useSaved {
                  try? await QuickConnectFixtureHTTP.saveExampleConnections(
                    to: storageForAcceptance, vault: vaultForAcceptance)
                }
                await store.bootstrap(autoConnect: useSaved)
              } else if arguments.contains("--saved-account-fixture") {
                if let server = try? ServerAddress("http://offline.invalid/music") {
                  let account = Connection(
                    server: server, userID: "offline-listener", username: "Offline listener")
                  try? await storageForAcceptance.saveConnections([account])
                }
                await store.bootstrap(autoConnect: false)
              } else {
                if arguments.contains("--home-history") {
                  try? await FixtureCatalog.saveHomeHistory(in: storageForAcceptance)
                }
                if arguments.contains("--paused-album") {
                  try? await FixtureCatalog.savePausedAlbum(in: storageForAcceptance)
                }
                let moves = arguments.contains("--transfer-fixture")
                let desktop = arguments.contains("--desktop-fixture") || moves
                  ? LinkedDesktop(account: "invented", vault: MemoryVault(),
                    transport: DesktopFixture(revokeOnce: arguments.contains("--desktop-revoked"),
                      offlineOnce: arguments.contains("--desktop-offline-once")))
                  : nil
                await store.enterFixture(service: fixture, desktop: desktop)
                if arguments.contains("--unreadable-reader-settings"), let access = store.mediaStorage {
                  try? await storageForAcceptance.seedUnreadableReaderPreferences(access)
                }
              }
            case .cleanup(let runID):
              #if LIVE_MUSIC_ACCEPTANCE && AUDIO_CLOCK_ACCEPTANCE
                try? QueueResumeAcceptance.clean(run: runID)
              #endif
              let documents = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0]
              engine.stop()
              try? TransportControlFiles.cleanup(in: documents, runID: runID)
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
              try? TransportControlFiles.cleanupTails(in: caches, runID: runID)
            case .absent, .rejected: break
            }
            return
          }
        #endif
        #if DEBUG || CATALOG_SCALE_FIXTURE
          if scaleRejected { return }
          if let scaleInput {
            if scaleInput.cleanup {
              scaleCleanupComplete = CatalogScaleAcceptance.cleanup(scaleInput)
            } else if scaleInput.interactive && startupWasFresh {
              await store.enterFixture(
                service: IndexedCatalogFixture(
                  songCount: scaleInput.songCount,
                  source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
            } else {
              await CatalogScaleAcceptance.run(
                scaleInput, fresh: startupWasFresh, store: store,
                source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
            }
            return
          }
        #endif
        #if DEBUG
          if arguments.contains("--integration") {
            await DevelopmentAcceptance.run(
              store: store, native: engine, storage: storageForAcceptance, vault: vaultForAcceptance
            )
            return
          }
        #endif
        if case .inspectReport(let id) = profilingLaunch {
          let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
          try? ProfilingFixtureFiles.inspectReport(documents: documents, requestID: id)
          return
        }
        if case .clearInspection(let id) = profilingLaunch {
          let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
          try? ProfilingFixtureFiles.clearInspection(documents: documents, requestID: id)
          return
        }
        if case .cleanup(let id) = profilingLaunch {
          do { try ProfilingRun.cleanup(id: id) }
          catch { store.showError("Couldn’t remove the profiling fixture.") }
          return
        }
        if arguments.contains("--fixture") {
          if let profiling {
            await store.enterFixture(service: profiling.catalog)
            profiling.start(store)
          } else {
            await store.enterFixture(service: fixture)
          }
          #if DEBUG
            if case .retirement(let runID) = profilingLaunch {
              await ProfilingRun.checkRetirement(
                store: store, native: engine, fixture: fixture, runID: runID)
            }
            if let runID = artworkCheckID {
              defer { AppLog.endAcceptance(runID) }
              await DevelopmentAcceptance.runArtworkCheck(
                store: store, native: engine, runID: runID)
            }
            if let argument = arguments.first(where: { $0.hasPrefix("--session-check=") }),
              let runID = UUID(uuidString: String(argument.dropFirst("--session-check=".count)))
            {
              await DevelopmentAcceptance.runSessionEvents(
                store: store, native: engine, runID: runID)
            }
          #endif
        } else {
          #if DEBUG
            if arguments.contains("--connect") {
              await store.bootstrap(autoConnect: false)
              return
            }
          #endif
          await store.bootstrap()
        }
      }.onChange(of: scenePhase) { _, phase in
        #if DEBUG
          if phase == .active { _ = TransportCapture.shared.currentState() }
        #endif
        if phase != .active { store.flushListening() }
        store.persist()
      }
      #if DEBUG || CATALOG_SCALE_FIXTURE
        .overlay {
          if scaleCleanupComplete {
            Text("Test catalog removed").accessibilityIdentifier("catalog-cleanup-complete")
          }
        }
      #endif
    }
  }
}

private struct AppPresentation: View {
  #if DEBUG
    private static let fixtureDefaults: UserDefaults = {
      if let raw = ProcessInfo.processInfo.environment["JUKEBOX_THEME_FIXTURE"], let id = UUID(uuidString: raw) {
        return UserDefaults(suiteName: "dev.jukebox.ios.fixture.theme.\(id.uuidString)")!
      }
      return UserDefaults(suiteName: "dev.jukebox.ios.fixture.preferences")!
    }()
  #endif
  let store: PlayerStore
  let fixture: FixtureCatalog
  let arguments: [String]
  @Environment(\.dynamicTypeSize) private var size
  #if DEBUG
    @Environment(\.layoutDirection) private var direction
  #endif
  private var fixtureColorScheme: ColorScheme? {
    guard arguments.contains("--fixture") else { return nil }
    if arguments.contains("--appearance-dark") { return .dark }
    #if DEBUG
      if arguments.contains("--appearance-light") { return .light }
    #endif
    return nil
  }
  var body: some View {
    Group {
      #if DEBUG
        if arguments.contains("--fixture") && arguments.contains("--listening-sample") {
          DiscoveryPreview(showTime: true, home: arguments.contains("--listening-home"))
        } else if arguments.contains("--fixture") && arguments.contains("--cover-pressure") {
          HomeShelfArtworkPreview(cachePressure: true)
        } else if arguments.contains("--fixture") && arguments.contains("--art-layout") {
          ArtworkSizingFixture()
        } else if arguments.contains("--fixture") && arguments.contains("--text-layout") {
          MusicTextFixture()
        } else if arguments.contains("--fixture") && arguments.contains("--long-book-slider") {
          LongBookPreview()
        } else if arguments.contains("--fixture") && arguments.contains("--amber-reader") {
          bookReaderPreview(singleLibrary: true, page: 0, mode: .original, colors: .amber, zoom: .trim)
        } else if arguments.contains("--fixture") && arguments.contains("--epub-reader") {
          bookReaderPreview(
            item: LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, format: "epub"),
            singleLibrary: true, page: 0)
        } else {
          AppRoot(store: store, fixture: fixture)
        }
      #else
        AppRoot(store: store, fixture: fixture)
      #endif
    }.environment(\.musicTextStore, store).jukeboxTheme(appearance: fixtureColorScheme).environment(
      \.dynamicTypeSize,
      arguments.contains("--fixture") && arguments.contains("--large-text") ? .accessibility3 : size
    )
    .environment(arguments.contains("--fixture") ? nil : ThemeIcon.shared)
    #if DEBUG
      .defaultAppStorage(arguments.contains("--fixture") ? Self.fixtureDefaults : .standard)
      .environment(
        \.layoutDirection,
        CatalogFixtures.Presentation(arguments: Array(arguments.dropFirst()))
          .rightToLeft(currentFixture: store.isFixture) ? .rightToLeft : direction)
    #endif
  }
}
