#if DEBUG
  import PhotosUI
  import PDFKit
  import SwiftUI

  struct DisconnectedFixture: HTTPTransport {
    func send(_ request: URLRequest) throws -> HTTPReply { throw URLError(.notConnectedToInternet) }
  }

  actor DesktopFixture: HTTPTransport {
    static let invitation =
      "jukebox://pair?v=1&origin=https%3A%2F%2Fexample.test%3A8443#" + String(repeating: "a", count: 64)
    private var onMac = true
    private var paused = false
    private var index = 0
    private var elapsed = 2000
    private var generation = 1
    private var request: [String: Any]?
    private var revokeOnce: Bool
    private var rankingsShared = false

    private var offlineOnce: Bool

    init(revokeOnce: Bool = false, offlineOnce: Bool = false) {
      self.revokeOnce = revokeOnce
      self.offlineOnce = offlineOnce
    }

    func send(_ request: URLRequest) throws -> HTTPReply {
      guard request.url?.host == "example.test" else { throw ClientError.invalidServer }
      if let url = request.url, url.lastPathComponent != "pair" {
        if offlineOnce && url.lastPathComponent == "playback" {
          offlineOnce = false
          throw URLError(.notConnectedToInternet)
        }
        if revokeOnce {
          revokeOnce = false
          return HTTPReply(data: Data(), status: 401)
        }
        return try move(request, operation: url.lastPathComponent)
      }
      switch request.httpMethod {
      case "POST":
        rankingsShared = false
        let data = try JSONSerialization.data(withJSONObject: [
          "token": String(repeating: "b", count: 64), "deviceName": "Studio", "rankingsManagedByPhone": true])
        return HTTPReply(data: data, status: 200)
      case "DELETE": return HTTPReply(data: Data(), status: 204)
      default: throw ClientError.invalidResponse
      }
    }

    private func move(_ call: URLRequest, operation: String) throws -> HTTPReply {
      let account = ["serverId": "invented-server", "userId": "invented-listener"]
      let tracks = CatalogFixtures.tracks(CatalogFixtures.album(0))
      let songs = [tracks[0], tracks[1], tracks[0]]
      let rows: [[String: Any]] = songs.enumerated().map { index, song in
        ["entryId": String(index), "title": song.title, "artist": song.artist, "durationMs": 18000,
          "source": account.merging(["kind": "jellyfin", "itemId": song.id]) { _, v in v }]
      }
      let result: [String: Any]
      let body = try call.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      if operation == "sync", let id = body?["deviceId"] as? String {
        let phone = ListeningDevice(deviceId: id, name: "iPhone", kind: .phone, days: [])
        let devices = try JSONEncoder().encode([DiscoveryPreview.mac, phone])
        let data = try JSONSerialization.data(withJSONObject: [
          "devices": try JSONSerialization.jsonObject(with: devices), "rankingsEnabled": true,
          "rankingsManagedByPhone": true, "rankingsShared": rankingsShared])
        return HTTPReply(data: data, status: 200)
      }
      if operation == "rankings" {
        let enabled = body?["enabled"] as? Bool == true
        rankingsShared = enabled
        let peer = RankingExchange.Device(deviceId: DiscoveryPreview.mac.id, items: [])
        let reply = RankingExchange(enabled: enabled, devices: enabled ? [peer] : [], partial: nil)
        return HTTPReply(data: try JSONEncoder().encode(reply), status: 200)
      }
      if operation == "command" {
        switch body?["action"] as? String {
        case "pause": paused = true
        case "play": paused = false
        case "next": index = min(index + 1, rows.count - 1)
        case "previous": index = max(0, index - 1)
        case "seek": elapsed = body?["positionMs"] as? Int ?? 0
        case "playEntry":
          guard let id = body?["entryId"] as? String, let target = Int(id), rows.indices.contains(target)
          else { throw ClientError.invalidResponse }
          index = target
          paused = false
        default: throw ClientError.invalidResponse
        }
        generation += 1
      }
      if operation == "presence" {
        result = ["output": onMac ? "desktop" : "phone"]
      } else if operation == "playback" || operation == "command" || operation == "queue" {
        let grant: [String: Any] = ["serverId": "invented-server", "userId": "invented-listener",
          "sessionId": "studio", "revision": index, "generation": generation]
        result = ["transfer": grant, "controls": true, "output": onMac ? "desktop" : "phone",
          "status": onMac && !paused ? "playing" : "paused",
          "sessionId": "studio", "revision": index, "current": rows[index], "upNext": Array(rows.dropFirst(index + 1)),
          "positionMs": elapsed, "hasMore": false]
      } else {
        guard let fields = body,
          let id = fields["requestId"] as? String else { throw ClientError.invalidResponse }
        if operation == "prepare" { request = fields }
        guard let request, request["requestId"] as? String == id,
          let direction = request["direction"] as? String, let source = request["source"]
        else { throw ClientError.invalidResponse }
        if operation == "commit" {
          onMac = direction == "toDesktop"
          if onMac { paused = request["paused"] as? Bool == true }
          generation += 1
        }
        result = ["requestId": id, "direction": direction, "source": source,
          "state": operation == "prepare" ? "prepared" : "committed",
          "positionMs": fields["positionMs"] as? Int ?? (operation == "prepare" ? 2000 : 2400),
          "nextItemIds": request["nextItemIds"] as? [String] ?? Array(songs.dropFirst().map(\.id)),
          "hasMore": false]
      }
      return HTTPReply(data: try JSONSerialization.data(withJSONObject: result), status: 200)
    }
  }

  extension FixtureCatalog: SongDownloadRequests {
    static var downloadPort: UInt16? {
      guard let value = ProcessInfo.processInfo.environment["JUKEBOX_DOWNLOAD_PORT"],
        let port = UInt16(value), port >= 1024 else { return nil }
      return port
    }

    func originalSongRequest(_ track: MusicItem) throws -> URLRequest {
      guard let port = Self.downloadPort, CatalogFixtures.song(track.id) != nil else {
        throw ClientError.forbidden
      }
      let base = URL(string: "http://127.0.0.1:\(port)")!
      return URLRequest(url: base.appendingPathComponent(track.id))
    }
  }

  extension PlayerStore {
    static func preview() -> PlayerStore {
      PlayerStore(
        storage: LibraryStorage(), vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    }
  }

  extension FixtureCatalog {
    static func preview(singleLibrary: Bool = false, longAlbum: Bool = false) -> FixtureCatalog {
      FixtureCatalog(
        source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
        singleLibrary: singleLibrary, longAlbum: longAlbum)
    }
    static func saveHomeHistory(in storage: LibraryStorage) async throws {
      let listener = Connection(
        server: try ServerAddress("https://fixture.invalid"), userID: "invented-listener",
        username: "Demo listener")
      try await storage.acceptRecentAlbum(
        account: listener.id, lease: storage.lease(account: listener.id), library: "fixture-music",
        album: CatalogFixtures.album(0).id)
    }
    static func savePausedAlbum(in storage: LibraryStorage) async throws {
      let listener = Connection(
        server: try ServerAddress("https://fixture.invalid"), userID: "invented-listener",
        username: "Demo listener")
      let songs = CatalogFixtures.tracks(CatalogFixtures.album(0))
      let entries = (songs + songs).map { QueueEntry($0, libraryID: "fixture-music") }
      try await storage.save(
        QueueState(entries: entries, index: songs.count, position: 7), account: listener.id)
    }
  }

  private struct AlbumDownloadPreview: View {
    @State private var store = PlayerStore.preview()
    var body: some View {
      NavigationStack {
        GeometryReader { canvas in
          if let content = store.browser?.detail(CatalogFixtures.album(0)) {
            CatalogAlbumView(
              store: store, content: content, canvas: canvas.frame(in: .global),
              isCurrent: { true }, open: { _ in }, find: { _, _ in })
          }
        }
      }.tint(AppColor.tint).task {
        await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
        await store.browser?.loadLibraries()
      }
    }
  }
  #Preview("Album download — The quiet hours") { AlbumDownloadPreview() }
  private struct CatalogPreview: View {
    @State private var store = PlayerStore.preview()
    private let fixture = FixtureCatalog.preview()
    var body: some View {
      AppRoot(store: store, fixture: fixture).task {
        await store.enterFixture(service: fixture)
      }
    }
  }
  struct HomeShelfArtworkPreview: View {
    var cachePressure = false
    @State private var pressureResult: String?
    @State private var store = PlayerStore.preview()
    private let stacks: [(title: String, covers: [Int])] = [
      ("Three albums", [0, 4, 3, 1, 2]), ("One album", [0, 3]), ("Empty", []),
    ]
    var body: some View {
      let origin = store.playbackOrigin(library: store.browser?.authorizedLibrary)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          MusicShelfHeading(section: .recent, loading: false, enabled: false, action: {})
          HomeRecentGrid {
            ForEach([3, 7], id: \.self) { index in
              let album = CatalogFixtures.album(index)
              RecentAlbumTileLabel(title: album.title) {
                CatalogCover(store: store, item: album, origin: origin, cornerRadius: 0)
              }
            }
          }
          MusicShelfHeading(section: .playlists, loading: false, enabled: false, action: {})
          ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
              ForEach(stacks, id: \.title) { stack in
                HomeTile(title: stack.title, subtitle: nil, actionLabel: stack.title, action: {}) {
                  HomeCollectionArt(
                    store: store, origin: origin,
                    covers: stack.covers.map { CatalogFixtures.album($0) },
                    fallbackTitle: stack.title)
                }.frame(width: AppSize.musicShelfItem)
              }
            }.pagePadding()
          }.scrollIndicators(.hidden)
          if cachePressure, let origin {
            let visible = [0, 1, 2, 3, 7].filter {
              store.cover(CatalogFixtures.album($0), origin: origin) != nil
            }
            Text("\(visible.count) of 5 covers available")
            Button(pressureResult ?? "Load 80 more covers") {
              pressureResult = "Loading covers"
              Task {
                var inserted = 0
                var first: MusicItem?
                for index in 10..<110 {
                  let album = CatalogFixtures.album(index)
                  guard album.imageID != nil, store.cover(album, origin: origin) == nil else { continue }
                  await store.loadCover(album, origin: origin)
                  guard store.cover(album, origin: origin) != nil else { continue }
                  first = first ?? album
                  inserted += 1
                }
                let evicted = first.map { store.cover($0, origin: origin) == nil } == true
                pressureResult = "\(inserted) covers added, first " + (evicted ? "evicted" : "retained")
              }
            }.disabled(pressureResult != nil || visible.count != 5)
          }
        }
      }.background(AppColor.canvas).task {
        await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
        await store.browser?.loadLibraries()
      }
    }
  }
  #Preview("Home — recent titles and playlist covers") { HomeShelfArtworkPreview() }
  #Preview("Home — visible covers under cache pressure") {
    HomeShelfArtworkPreview(cachePressure: true)
  }
  private struct MusicComponentGallery: View {
    private let details = MusicDetails(
      year: 2014, genres: ["Instrumental"],
      overview: "An invented album used to review compact typography and progressive details.")
    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.section) {
          MusicHeroTitle(text: "A Long Invented Album Title for Readable Wrapping")
          MusicIdentityLabel(title: "Example Artist", subtitle: "Album artist")
          HStack(spacing: AppSpacing.group) {
            MusicChoiceLabel(title: "Albums", selected: true)
            MusicChoiceLabel(title: "Artists", selected: false)
            Spacer(minLength: 0)
          }
          HStack(spacing: AppSpacing.group) {
            Button {
            } label: {
              PageActionLabel(title: "Favorite", symbol: "heart")
            }
            Button {
            } label: {
              PageActionLabel(title: "More", symbol: AppSymbol.more)
            }
            Spacer(minLength: 0)
            Button {
            } label: {
              MusicPrimaryActionLabel(title: "Play", symbol: "play.fill")
            }
          }.buttonStyle(MusicButtonStyle())
          MusicDetailsDisclosure(
            title: "Album details", details: details,
            facts: [
              MusicFact(title: "Tracks", value: "12"),
              MusicFact(title: "Length", value: "48:12"),
            ])
          MusicMetadataContent(
            details: MusicDetails(year: 1947, overview: "An invented artist biography."),
            kind: "MusicArtist")
          MusicEmptyState(
            title: "No matching music", systemImage: "music.note",
            message: "Try another filter.")
        }.pagePadding().padding(.vertical, AppSpacing.section)
      }.background(AppColor.canvas).tint(AppColor.tint)
    }
  }
  #Preview("Home — shared artwork columns and heading baselines") {
    CatalogPreview().preferredColorScheme(.dark)
  }
  #Preview("Home — loading with two recent albums") { OpeningLibrary(recentCount: 2) }
  #Preview("Home — empty history, large type and RTL") {
    OpeningLibrary(recentCount: 0)
      .environment(\.dynamicTypeSize, .accessibility3)
      .environment(\.layoutDirection, .rightToLeft)
      .preferredColorScheme(.dark)
  }
  #Preview("Invented catalog — memory only") { CatalogPreview() }
  #Preview("Home — shelf shortcuts, large type and RTL") {
    CatalogPreview()
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
      .preferredColorScheme(.dark)
  }
  private struct LibraryFilterPreview: View {
    var favoritesOnly = false
    var shelf: HomeSection?
    @State private var store = PlayerStore.preview()
    var body: some View {
      NavigationStack {
        GeometryReader { canvas in
          if let browser = store.browser {
            MusicListView(
              store: store, browser: browser, open: { _, _ in }, isCurrent: { true },
              libraryBounds: canvas.frame(in: .global), openCollection: { _, _ in }, search: { _, _ in })
          }
        }
      }.tint(AppColor.tint).task {
        await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
        guard let browser = store.browser else { return }
        await browser.loadLibraries()
        browser.selectOptions(
          CatalogBrowseOptions(
            sort: .recentlyAdded, favoritesOnly: favoritesOnly,
            years: CatalogYearRange(lower: 1990, upper: 1999)!))
        if let shelf {
          if shelf == .recent {
            let ids = (0..<12).map { CatalogFixtures.album($0).id }
            await browser.loadRecentAlbums(ids, scope: browser.scope)
          }
          browser.showLibraryShelf(shelf)
        }
      }
    }
  }
  #Preview("Music Library — nineties, recently added") {
    LibraryFilterPreview().preferredColorScheme(.dark)
  }
  #Preview("Music Library — all recent albums from Home") {
    LibraryFilterPreview(shelf: .recent).preferredColorScheme(.dark)
  }
  #Preview("Music Library — genre index from Home, large RTL") {
    LibraryFilterPreview(shelf: .genres)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Music Library — reset year, favorites and order") {
    LibraryFilterPreview(favoritesOnly: true).preferredColorScheme(.dark)
  }
  #Preview("Music Library — active filters, large type and RTL") {
    LibraryFilterPreview()
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  struct QueuePreview: View {
    @State private var feed = DiscoveryFeed()
    @State private var search: MusicBrowser?
    private let storage: LibraryStorage
    enum Screen {
      case queue, lyrics, player, playerSheet, buffering, modes, photos, home, confirmation, albumNotice, halfway, transports, crossing, overpull, artist, devices, connectedPlayer, connectedQueue
      case pairMac, reviewMac, pairingEnded, library, discovery, genre, settings, playbackReport, liveSearch, remotePhotos, noMusic, collections

      var showsDevices: Bool { [.devices, .pairMac, .reviewMac, .pairingEnded].contains(self) }
    }
    private let screen: Screen
    private let docked: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var store: PlayerStore

    init(_ screen: Screen = .queue, docked: Bool = false) {
      self.screen = screen
      self.docked = docked
      let library = LibraryStorage()
      storage = library
      _store = State(initialValue: PlayerStore(
        storage: library, vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview"))
    }

    var body: some View {
      Group {
        if screen.showsDevices, let desktop = store.desktop, let browser = store.browser,
          desktop.phase != .initial {
          BrowserShell(store: store, browser: browser, playerDocked: docked)
            .sheet(isPresented: .constant(true)) {
              DesktopConnectionView(desktop: desktop, store: store,
                invitation: screen == .reviewMac ? DesktopInvitation(DesktopFixture.invitation) : nil)
                .environment(\.dynamicTypeSize, typeSize)
            }
        } else if screen == .settings, let browser = store.browser, let account = store.active {
          AccountSettings(store: store, browser: browser, account: account, openListening: {})
        } else if screen == .playbackReport, let account = store.active {
          NavigationStack { ConnectionDetails(store: store, connection: account) }
        } else if screen == .connectedQueue || (screen == .queue && store.browser?.authorizedLibrary != nil) {
          PlayerScreen(store: store, related: { _, _ in }, panel: .queue)
        } else if screen == .connectedPlayer || screen == .player || screen == .modes {
          PlayerScreen(store: store)
        } else if screen == .buffering {
          VStack {
            PlayerScreen(store: store)
            MiniPlayer(store: store, compact: .constant(false), hide: {}).standalone
          }.themeCanvas()
        } else if [.halfway, .transports, .crossing, .overpull].contains(screen) {
          GeometryReader { canvas in
            let layout = SplitBarLayout(width: canvas.size.width)
            ZStack(alignment: .bottom) {
              AppColor.canvas.ignoresSafeArea()
              let collapse: CGFloat = switch screen {
              case .crossing: 0.78
              case .transports: 0.25
              case .overpull: -0.5
              default: 0.5
              }
              SplitBar(preview: store, layout: layout, collapse: collapse)
            }
          }
        } else if screen == .albumNotice, let browser = store.browser, browser.authorizedLibrary != nil {
          BrowserShell(store: store, browser: browser, previewAlbum: CatalogFixtures.album(0)).tint(AppColor.tint)
        } else if screen == .collections, let browser = store.browser {
          BrowserShell(store: store, browser: browser, previewCollectionsFrom: .library).tint(AppColor.tint)
        } else if [.liveSearch, .noMusic].contains(screen), let browser = store.browser, let search {
          BrowserShell(store: store, browser: browser, previewSearch: search).tint(AppColor.tint)
        } else if [.photos, .remotePhotos, .home, .playerSheet, .confirmation].contains(screen), let browser = store.browser {
          BrowserShell(store: store, browser: browser, playerDocked: docked).tint(AppColor.tint)
            .overlay {
              if screen == .confirmation {
                Button("Queue a song") {
                  store.enqueue(CatalogFixtures.tracks(CatalogFixtures.album(0))[1], next: true)
                }.buttonStyle(.borderedProminent)
              }
            }
        } else if [.library, .discovery, .genre].contains(screen),
          let browser = store.browser, browser.authorizedLibrary != nil {
          GeometryReader { canvas in
            TabView {
              Tab("Music", systemImage: screen == .library ? AppSymbol.library : AppSymbol.overview) {
                NavigationStack {
                  if screen == .library {
                    MusicListView(
                      store: store, browser: browser, open: { _, _ in }, isCurrent: { true },
                      libraryBounds: canvas.frame(in: .global),
                      openCollection: { _, _ in }, search: { _, _ in })
                  } else if screen == .genre {
                    GenreAlbumsView(
                      store: store, browser: browser, scope: browser.scope,
                      genre: HomeGenre(id: "fixture-instrumental", name: "Instrumental"),
                      canvas: canvas.frame(in: .global), isCurrent: { true }, open: { _, _ in })
                      .defaultScrollAnchor(.bottom, for: .initialOffset)
                  } else {
                    DiscoveryView(store: store, browser: browser, scope: browser.scope,
                      isCurrent: { true }, open: { _, _ in }, find: { _, _ in }, feed: feed)
                      .modifier(DiscoverySource(feed: feed, store: store, browser: browser))
                      .defaultScrollAnchor(.bottom, for: .initialOffset)
                  }
                }
              }
            }.modifier(PlaybackInset(player: MiniPlayer(store: store, compact: .constant(false), hide: {}).standalone))
          }.tint(AppColor.tint)
        } else if screen == .artist, let browser = store.browser, browser.authorizedLibrary != nil {
          GeometryReader { canvas in
            NavigationStack {
              ArtistDetailView(
                store: store, parent: browser, artist: CatalogFixtures.artist(0),
                canvas: canvas.frame(in: .global), open: { _, _, _ in }, page: .profile { _, _ in },
                shellSheet: .constant(nil), isCurrent: { true }, search: { _, _, _ in })
                .modifier(PageNavigation.scrolling)
            }
            .modifier(PlaybackInset(player: MiniPlayer(store: store, compact: .constant(false), hide: {}).standalone))
          }.tint(AppColor.tint)
        } else {
          NavigationStack {
            if screen == .lyrics, let entry = store.current {
              PlayerLyricLines(store: store, lyrics: FixtureCatalog.verse, entry: entry)
                .navigationTitle("Lyrics").pageHeader()
            }
          }
        }
      }
      .task {
        try? await FixtureCatalog.savePausedAlbum(in: storage)
        let desktop = screen.showsDevices || [.settings, .connectedPlayer, .connectedQueue, .remotePhotos].contains(screen)
          ? LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture()) : nil
        await store.enterFixture(service: FixtureCatalog.preview(longAlbum: screen == .photos), desktop: desktop)
        if let desktop, let invitation = DesktopInvitation(DesktopFixture.invitation) {
          await desktop.restore()
          if screen == .pairMac || screen == .reviewMac { return }
          await desktop.pair(invitation, catalog: store.transferCatalog)
          if screen == .pairingEnded {
            await desktop.disconnect(revoked: true)
            return
          }
          await store.browser?.loadLibraries()
          await desktop.refresh(player: store)
        }
        if [.liveSearch, .noMusic].contains(screen) {
          await store.browser?.loadLibraries()
          if let model = store.browser?.searchBrowser() {
            model.selectLibrary("fixture-concerts")
            model.updateSearchText(screen == .noMusic ? "Orchard lights" : "Marchand")
            model.selectSearchCategory(.songs)
            search = model
          }
        }
        if screen == .photos || screen == .remotePhotos { store.browser?.mediaMode = .collection(.photos) }
        if screen == .playerSheet { store.showPlayer = true }
        if [.artist, .library, .discovery, .genre, .albumNotice, .queue, .player, .buffering, .modes].contains(screen) {
          await store.browser?.loadLibraries()
        }
        if screen == .buffering { store.previewBuffering() }
        if screen == .modes {
          if !store.shuffleEnabled { store.toggleShuffle() }
          store.setRepeatMode(.one)
        }
      }
    }
  }

  #Preview("Now playing — sustained buffering, full and mini controls") {
    QueuePreview(.buffering)
      .environment(\.appTheme, ThemeChoice(preset: .mochi))
      .preferredColorScheme(.light)
  }

  #Preview("Album — choose Play next for Undo beside Back") {
    QueuePreview(.albumNotice).preferredColorScheme(.light)
  }
  #Preview("Queue — tap to check Undo in the Home header (study)") {
    QueuePreview(.confirmation)
  }
  #Preview("Instrumental — album paging above the mini player") {
    QueuePreview(.genre)
  }
  #Preview("For you — last shelf with mini player") {
    QueuePreview(.discovery).preferredColorScheme(.dark)
  }
  #Preview("Library — category taps and horizontal scroll") {
    QueuePreview(.library).preferredColorScheme(.dark)
  }
  #Preview("Artist discography — North Window with a paused song") {
    QueuePreview(.artist).preferredColorScheme(.dark)
  }
  #Preview("Album artwork — open and return with a paused song") {
    QueuePreview(.home).preferredColorScheme(.dark)
  }
  #Preview("Photos Home — pull to refresh below the glass header") {
    QueuePreview(.photos).preferredColorScheme(.light)
  }
  #Preview("Home — pull to refresh below the glass header") {
    QueuePreview(.home).preferredColorScheme(.light)
  }
  #Preview("Lyrics — paused midway through a verse") { QueuePreview(.lyrics) }
  #Preview("Lyrics — large type") {
    QueuePreview(.lyrics).environment(\.dynamicTypeSize, .accessibility2)
  }
  #Preview("Now playing — compact landscape", traits: .landscapeLeft) {
    QueuePreview(.player)
  }
  #Preview("Now playing — reading size") {
    QueuePreview(.player).environment(\.dynamicTypeSize, .accessibility3)
  }
  private struct PlayerPreview: View {
    @State private var preferences: UserDefaults

    init(_ appearance: PlayerAppearance) {
      let defaults = UserDefaults(suiteName: "dev.jukebox.preview.\(appearance.rawValue)")!
      defaults.set(appearance.rawValue, forKey: PlayerAppearance.storageKey)
      _preferences = State(initialValue: defaults)
    }

    var body: some View {
      QueuePreview(.player).defaultAppStorage(preferences)
    }
  }

  #Preview("Now playing — Sleeve, paused") {
    PlayerPreview(.sleeve).preferredColorScheme(.dark)
  }
  #Preview("Now playing — drag down over the cover") {
    QueuePreview(.playerSheet).preferredColorScheme(.dark)
  }
  #Preview("Now playing — Immersive, synced verse") {
    PlayerPreview(.immersive).preferredColorScheme(.dark)
  }
  #Preview("Now playing — Immersive, short screen") {
    PlayerPreview(.immersive).preferredColorScheme(.dark)
      .frame(width: 375, height: 635)
  }
  #Preview("Now playing — Immersive, large type and RTL") {
    PlayerPreview(.immersive).environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Now playing — shuffle and repeat one") {
    QueuePreview(.modes).preferredColorScheme(.dark)
  }
  #Preview("Now playing — queue, thumbnail and favorite") {
    QueuePreview(.queue).tint(AppColor.tint).preferredColorScheme(.dark)
  }
  #Preview("Queue — large type") {
    QueuePreview().environment(\.dynamicTypeSize, .accessibility2)
  }

  private struct CollectionPreview: View {
    let section: MediaSection
    let page: MediaTab
    @State private var store = PlayerStore.preview()
    @State private var route: LibraryMedia?
    @State private var space: MediaSpace
    @State private var artwork: MediaArtwork
    @State private var path: [BrowseStep] = []
    private let initialQuery: String
    private let folders: [MediaFolder]
    @FocusState private var focused: Bool

    init(section: MediaSection, page: MediaTab = .home, query: String = "", folders: [MediaFolder] = []) {
      self.folders = folders
      initialQuery = query
      self.section = section
      self.page = page
      let service = FixtureCatalog.preview(singleLibrary: section == .books, longAlbum: section == .photos)
      _space = State(initialValue: MediaSpace(section: section, service: service))
      _artwork = State(initialValue: MediaArtwork(service: service))
    }

    var body: some View {
      NavigationStack(path: $path) {
        MediaLibraryScreen(space: space, page: page, store: store, artwork: artwork,
          focused: $focused, showLibrary: {}, route: $route)
      }.modifier(PhotoViewer(
        artwork: artwork, focus: $focused,
        navigation: section == .photos ? PhotoNavigation(space: space, page: page, path: $path) : nil)
      ).tint(AppColor.tint)
        .task {
          if section == .photos, page == .library, folders.isEmpty {
            await space.open()
            await space.loadFolders()
          }
          guard !initialQuery.isEmpty || !folders.isEmpty else { return }
          await space.open()
          if !initialQuery.isEmpty { space.searchText = initialQuery }
          if !folders.isEmpty {
            space.photoTab = .folders
            path = folders.map(\.browseStep)
          }
        }
    }
  }

  #Preview("Player collapse — drag slowly from the title to the tabs") {
    QueuePreview(.home).preferredColorScheme(.dark)
  }
  #Preview("Player collapse — trailing controls at one quarter") {
    QueuePreview(.transports).preferredColorScheme(.dark)
  }
  #Preview("Player collapse — level tabs as Play crosses Home at 78 percent") {
    QueuePreview(.crossing).preferredColorScheme(.dark)
  }
  #Preview("Player — pulling past full width with level tabs") {
    QueuePreview(.overpull).preferredColorScheme(.dark)
  }
  #Preview("Player collapse — halfway, tabs level with the picker") {
    QueuePreview(.halfway).preferredColorScheme(.dark)
  }
  #Preview("Docked player — tap the cover to open, swipe up to expand") {
    QueuePreview(.home, docked: true).preferredColorScheme(.dark)
  }
  #Preview("Corner menu — Library with docked player") {
    QueuePreview(.collections)
  }
  #Preview("Corner menu — large type and RTL") {
    QueuePreview(.collections).preferredColorScheme(.dark)
      .environment(\.dynamicTypeSize, .accessibility2).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Split bar — equal gaps, hold the title to choose") {
    QueuePreview(.home).preferredColorScheme(.dark)
  }
  #Preview("Split bar — hold the cover, narrow phone") {
    QueuePreview(.home, docked: true).frame(width: 375).preferredColorScheme(.light)
  }
  #Preview("Hold either corner — menus return to their buttons") {
    QueuePreview(.home, docked: true).preferredColorScheme(.light)
  }
  #Preview("Now playing — compact actions and pull to return") {
    QueuePreview(.playerSheet).preferredColorScheme(.light).frame(width: 375, height: 667)
  }
  #Preview("Navigation — glass toolbar, dark artwork and docked player") {
    QueuePreview(.home, docked: true).preferredColorScheme(.dark)
  }
  #Preview("Navigation — Bold Text and larger controls") {
    QueuePreview(.home).preferredColorScheme(.light)
      .environment(\.legibilityWeight, .bold)
      .environment(\.dynamicTypeSize, .xxxLarge)
  }
  #Preview("Split bar — icons and glass, expanded") {
    QueuePreview(.home).preferredColorScheme(.light)
  }
  #Preview("Collection navigation — Photos with a paused album, large RTL") {
    QueuePreview(.photos).preferredColorScheme(.dark)
      .environment(\.dynamicTypeSize, .accessibility1).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Music — no matching songs in Live recordings") {
    QueuePreview(.noMusic)
  }
  #Preview("Photos — no matching pictures") {
    CollectionPreview(section: .photos, page: .search, query: "Orchard lights")
  }
  #Preview("Photos — Show Breakwater in its folder from Search") {
    CollectionPreview(section: .photos, page: .search, query: "Breakwater")
  }
  #Preview("Music Search — Live recordings with a paused song") {
    QueuePreview(.liveSearch)
  }
  #Preview("Music Search — Live recordings, large text and RTL") {
    QueuePreview(.liveSearch).environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Photos — compact Mac player") {
    QueuePreview(.remotePhotos, docked: true).preferredColorScheme(.dark)
  }
  #Preview("Photos — compact Mac player, large text and RTL") {
    QueuePreview(.remotePhotos, docked: true)
      .environment(\.dynamicTypeSize, .accessibility2).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Split bar — Photos, expanded") {
    QueuePreview(.photos).preferredColorScheme(.dark)
  }
  #Preview("Split bar — Photos, docked") {
    QueuePreview(.photos, docked: true).preferredColorScheme(.dark)
  }
  #Preview("Photos — compact player, large right-to-left text") {
    QueuePreview(.photos, docked: true).preferredColorScheme(.light)
      .environment(\.layoutDirection, .rightToLeft).environment(\.dynamicTypeSize, .accessibility2)
  }

  private struct PhotoPreview: View {
    var details = false
    @State private var space = MediaSpace(section: .photos, service: FixtureCatalog.preview())
    var body: some View {
      NavigationStack {
        if let image = space.library.items.first(where: { $0.id == "light" }) {
          PhotoGallery(session: PhotoSession(item: image, browser: space.library, space: space),
            artwork: MediaArtwork(service: space.service), source: nil, details: details, close: {})
        }
      }.task {
        await space.open()
        if let query = space.libraryOptions { await space.library.prepare(query) }
      }
    }
  }

  #Preview("Photos — middle of a collection") { PhotoPreview() }
  #Preview("Photos — camera and file details") { PhotoPreview(details: true) }
  #Preview("Movies — partway through a film") {
    let catalog = FixtureCatalog.preview()
    let store = PlayerStore.preview()
    NavigationStack {
      MediaDetail(item: LibraryMedia(
        id: "tide", title: "The Turning Tide", kind: .movie, year: 2026, duration: 6,
        overview: "A short study of light moving over water.", imageTag: "square", format: "mp4",
        resume: 2), artwork: MediaArtwork(service: catalog), access: nil, store: store)
    }.preferredColorScheme(.dark)
  }
  #Preview("Reader — find a page") {
    bookReaderPreview()
  }

  #Preview("Reader — embedded PDF information") {
    BookInformation(
      item: LibraryMedia(
        id: "coast", title: "On distant shores", kind: .book, year: 2020, format: "pdf"),
      pages: 184, attributes: [
        PDFDocumentAttribute.authorAttribute: "A. Rowan",
        PDFDocumentAttribute.subjectAttribute: "A study of changing shorelines",
      ])
  }

  #Preview("Reader — Amber page thumbnails") {
    var guide = BookGuide()
    let _ = guide.update(count: 3, chapters: [])
    let url = Bundle.main.resourceURL!.appendingPathComponent("Fixtures/shores.pdf")
    BookPages(publication: .pdf(PDFPageIndex(url: url)), guide: guide, current: 1,
      preferences: ReaderPreferences(pageColors: .amber), choose: { _ in })
  }

  #Preview("Reader — search results, large text") {
    BookPages(
      url: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/shores.pdf"),
      count: 3, current: 0, text: "water", choose: { _ in })
      .environment(\.dynamicTypeSize, .accessibility1)
  }

  #Preview("Books — PDF page and progress after returning from search") {
    MediaDetailColumn {
      MediaDetailHero(
        item: LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
        artwork: MediaArtwork(service: FixtureCatalog.preview()),
        bookProgress: BookProgress(page: 2, pageCount: 3)
      ) {
        MediaStartButton(title: "Resume", reading: true) {}
      }
    }
  }

  #Preview("Books — PDF first page and supplied cover") {
    let service = FixtureCatalog.preview()
    let artwork = MediaArtwork(service: service)
    HStack(spacing: 14) {
      MediaCover(
        item: LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
        artwork: artwork, aspect: 2.0 / 3.0)
      MediaCover(
        item: LibraryMedia(
          id: "photo", title: "A coastline", kind: .book, imageTag: "portrait", format: "pdf"),
        artwork: artwork, aspect: 2.0 / 3.0)
    }.padding()
  }

  #Preview("Books — refresh below category tabs") {
    CollectionPreview(section: .books, page: .library).preferredColorScheme(.dark)
  }

  #Preview("Books — Library header, large type and RTL") {
    CollectionPreview(section: .books, page: .library)
      .environment(\.layoutDirection, .rightToLeft)
      .dynamicTypeSize(.accessibility1)
      .preferredColorScheme(.light)
  }

  #Preview("Books — documents and audiobooks") { CollectionPreview(section: .books) }
  #Preview("Home — opening featured and regular shelves") {
    ScrollView {
      VStack(spacing: 20) {
        PhotoShelfLoading(section: .timeline)
        PhotoShelfLoading(section: .favorites)
        BookShelfLoading(title: "Discover books")
      }
    }
  }
  #Preview("Photos — Show in folder from Home and Favorites") { CollectionPreview(section: .photos) }
  #Preview("Photos — Show in folder from Library with two roots") {
    CollectionPreview(section: .photos, page: .library)
  }
  #Preview("Photos — Search across folders") {
    CollectionPreview(section: .photos, page: .search).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Audiobook — transport") {
    let catalog = FixtureCatalog.preview()
    AudiobookPlayer(item: LibraryMedia(id: "story", title: "Between two shores",
      kind: .audioBook, duration: 8703, imageTag: "square", authors: ["R. Newell"]),
      artwork: MediaArtwork(service: catalog), session: .init())
      .preferredColorScheme(.dark)
  }
  #Preview("Movies — Home shelves") { CollectionPreview(section: .movies) }
  #Preview("Photos — compact collection, larger text") {
    CollectionPreview(section: .photos, page: .library).environment(\.dynamicTypeSize, .accessibility1)
  }
  #Preview("Books — Search, right to left") {
    CollectionPreview(section: .books, page: .search).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Movies — title and poster") { CollectionPreview(section: .movies, page: .library) }
  #Preview("Movies — opening the library") {
    MediaPlaceholders(section: .movies, page: .library, layout: .grid)
  }
  #Preview("Pair a Mac — scan or paste") {
    QueuePreview(.pairMac)
  }
  #Preview("Pair a Mac — confirm address and song history") {
    QueuePreview(.reviewMac).preferredColorScheme(.dark)
  }
  #Preview("Pair a Mac — disconnected") {
    QueuePreview(.pairingEnded)
  }
  #Preview("Now Playing — on a Mac") {
    QueuePreview(.connectedPlayer).preferredColorScheme(.dark)
  }
  #Preview("Queue — repeated song on Mac") {
    QueuePreview(.connectedQueue).preferredColorScheme(.dark)
  }
  #Preview("Queue — Mac, large text and RTL") {
    QueuePreview(.connectedQueue)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Playback devices — Mac selected") {
    QueuePreview(.devices).preferredColorScheme(.dark)
  }
  #Preview("Playback devices — large text") {
    QueuePreview(.devices).environment(\.dynamicTypeSize, .accessibility2)
  }
  #Preview("Settings — paired account") {
    QueuePreview(.settings).preferredColorScheme(.dark)
  }
  #Preview("Settings — paired account, light") {
    QueuePreview(.settings).preferredColorScheme(.light)
  }
  #Preview("Connection details — playback report with a paused queue") {
    QueuePreview(.playbackReport).preferredColorScheme(.dark)
  }
  #Preview("Settings — large text and RTL") {
    QueuePreview(.settings).environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Connection — saved server") {
    SettingsDetailSheet {
      ConnectionDetails(
        store: PlayerStore.preview(),
        connection: Connection(server: try! ServerAddress("https://music.invalid/library"),
          userID: "invented", username: "Demo listener"))
    }
  }
  #Preview("Library Timeline — horizontal year scrubber") { LibraryTimelinePreview() }
  #Preview("Library Timeline — open year collage") {
    LibraryTimelinePreview(showYear: true)
  }
  #Preview("Library Timeline — larger text collage") {
    LibraryTimelinePreview(showYear: true).environment(\.dynamicTypeSize, .accessibility2)
  }
  #Preview("Shared components — light") {
    MusicComponentGallery().preferredColorScheme(.light)
  }
  #Preview("Shared components — dark") {
    MusicComponentGallery().preferredColorScheme(.dark)
  }
  #Preview("Shared components — accessible RTL") {
    MusicComponentGallery().environment(\.dynamicTypeSize, .accessibility3)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Home — short and long names on the same shelf") {
    @Previewable @Environment(\.dynamicTypeSize) var type
    let service = FixtureCatalog.preview()
    let books = MediaSpace(section: .books, service: service)
    let artwork = MediaArtwork(service: service)
    let store = PlayerStore.preview()
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HomeShelfSkeleton(section: .artists)
        CardShelf {
          ForEach([1, 5], id: \.self) { index in
            let artist = CatalogFixtures.artist(index)
            HomeTile(title: artist.title, subtitle: nil, actionLabel: artist.title, action: {}) {
              CatalogCover(store: store, item: artist, origin: nil)
            }.frame(width: AppSize.musicShelfItem)
          }
        }
        BookShelfLoading(title: "Discover books")
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach([
              LibraryMedia(id: "a", title: "Shores", kind: .book, authors: ["A. Rowan"]),
              LibraryMedia(id: "b", title: "A survey of the islands off the western coast",
                kind: .book, authors: ["The Birdwatching Collective", "A. Rowan"]),
            ]) { book in
              MediaTile(
                item: book, space: books, layout: .grid, artwork: artwork,
                bookProgress: MediaPlace(id: book.id, position: 17, pageCount: 180).bookProgress)
                .frame(width: MediaSection.books.shelfWidth(type))
            }
          }.pagePadding()
        }
      }
    }.background(AppColor.canvas)
  }
  #Preview("Home — native pull below the pinned controls") {
    CatalogPreview().preferredColorScheme(.dark)
  }
  #Preview("Home waiting for music") {
    OpeningLibrary()
  }
  #Preview("Photos Home — returning account before folders load") {
    OpeningLibrary(mode: .collection(.photos))
  }
  #Preview("Movies Home — returning account before playback history") {
    OpeningLibrary(mode: .collection(.movies))
  }
  #Preview("Books Home — returning account before reading history") {
    OpeningLibrary(mode: .collection(.books))
  }
  #Preview("Playlist songs arriving") {
    VStack(spacing: 0) {
      ForEach(0..<2) { _ in PlaylistSongSkeleton() }
      PlaylistSongLayout {
        CoverArt(data: nil, demo: true)
      } identity: {
        MusicIdentityLabel(title: "First light", subtitle: "North Window", context: .inactive)
      } duration: {
        MusicDurationLabel(seconds: 184)
      }
    }.padding(.horizontal, 16).background(AppColor.canvas)
  }

  #Preview("Photos — an open folder loses library access") {
    let removed = MediaLibrary(id: "removed", title: "Former library", section: .photos)
    CollectionPreview(section: .photos, page: .library, folders: [.root(removed)])
  }

  #Preview("Photos — Coast toolbar after closing a picture") {
    let camera = MediaLibrary(id: "demo", title: "Camera roll", section: .photos)
    CollectionPreview(section: .photos, page: .library, folders: [
      MediaFolder(id: "trips", name: "Trips", parentID: camera.id, library: camera),
      MediaFolder(id: "shore", name: "Coast", parentID: "trips", library: camera),
    ]).preferredColorScheme(.dark)
  }

  #Preview("Photos — upload to an open folder") {
    @Previewable @State var space = MediaSpace(
      section: .photos, service: FixtureCatalog.preview(longAlbum: true))
    Group {
      if let library = space.selected, let coast = space.folders?.folder(id: "shore", in: library) {
        PhotoImportSheet(space: space, folder: coast, items: [PhotosPickerItem(itemIdentifier: "sample")])
      } else {
        Skeleton.status("Checking destination")
      }
    }.task {
      await space.open()
      await space.loadFolders()
    }
  }

  private struct PhotoInboxPreview: HTTPTransport {
    let status: Int

    func send(_ request: URLRequest) async throws -> HTTPReply {
      HTTPReply(data: Data(), status: status)
    }

    @MainActor var sheet: some View {
      let client = try! JellyfinClient(
        connection: Connection(server: ServerAddress("https://example.invalid"),
          userID: "preview", username: "Preview"),
        token: "preview", deviceID: "preview", transport: self)
      return PhotoImportSheet(space: MediaSpace(section: .photos, service: client),
        folder: nil, items: [PhotosPickerItem(itemIdentifier: "sample")])
    }
  }

  #Preview("Photos — stock Jellyfin, choose a folder in Files") {
    PhotoInboxPreview(status: 404).sheet
  }

  #Preview("Photos — Files setup on a narrow phone, large text") {
    PhotoInboxPreview(status: 404).sheet
      .frame(width: 375).environment(\.dynamicTypeSize, .accessibility2)
  }

  #Preview("Photos — photo inbox access denied") {
    PhotoInboxPreview(status: 403).sheet
  }
#endif
