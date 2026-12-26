import SwiftUI

#if DEBUG
  #Preview("Music Home — album pairs and listening") {
    DiscoveryPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("Music Home — multiple sources and large type") {
    DiscoveryPreview(home: true, multipleLibraries: true).environment(\.dynamicTypeSize, .accessibility1)
  }
  #Preview("For you — album pair and daily mix") {
    DiscoveryPreview()
  }
  #Preview("For You — opened from Artist on Home") {
    DiscoveryPreview(initialTopic: .artist).preferredColorScheme(.dark)
  }
  #Preview("For you — large text and RTL") {
    DiscoveryPreview()
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Listening — Mac and iPhone this week") {
    DiscoveryPreview(showTime: true)
  }
  #Preview("Listening — paired, large type and RTL") {
    DiscoveryPreview(showTime: true)
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
      .preferredColorScheme(.light)
  }
  #Preview("Listening — local history only") {
    DiscoveryPreview(showTime: true, paired: false)
  }
  #Preview("For you — cold library") {
    DiscoveryLoading()
  }
  struct DiscoveryPreview: View {
    var showTime = false
    var paired = true
    var home = false
    var multipleLibraries = false
    var initialTopic: DiscoveryTopic = .time
    @State private var seeded = false
    @State private var feed = DiscoveryFeed()
    @State private var store = PlayerStore.preview()
    nonisolated static func sampleDays(_ base: Int) -> [String: Double] {
      Dictionary(uniqueKeysWithValues: (0..<30).map { index in
        let date = ListeningDay.calendar.date(byAdding: .day, value: -index, to: .now) ?? .now
        return (ListeningDay.key(date), Double(base * ((index * base) % 11 + 1)))
      })
    }

    nonisolated static var mac: ListeningDevice {
      ListeningDevice(deviceId: String(repeating: "a", count: 32), name: "Mac", kind: .desktop,
        days: sampleDays(258).map { .init(date: $0.key, listenedMs: Int($0.value * 1000)) })
    }

    var body: some View {
      ZStack {
        AppColor.canvas.ignoresSafeArea()
        if seeded, let browser = store.browser {
          if home {
            BrowserShell(store: store, browser: browser)
          } else {
            NavigationStack {
              DiscoveryView(
                store: store, browser: browser, scope: browser.scope, isCurrent: { true },
                open: { _, _ in }, find: { _, _ in }, feed: feed, page: showTime ? .listening : .music(.top))
                .modifier(DiscoverySource(feed: feed, store: store, browser: browser))
            }
          }
        }
      }
      .task {
        guard !seeded else { return }
        let desktop = LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture())
        await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: !multipleLibraries), desktop: desktop)
        if paired, let invitation = DesktopInvitation(DesktopFixture.invitation) {
          await desktop.restore()
          await desktop.pair(invitation, catalog: store.transferCatalog)
        }
        await store.browser?.loadLibraries()
        guard let library = store.browser?.authorizedLibrary, let access = store.mediaStorage else { return }
        for index in (0..<21).reversed() {
          let song = CatalogFixtures.tracks(CatalogFixtures.album(index % 5))[index % 3]
          let play = ListeningHistory.Play(
            song: song.id, album: song.albumID, date: .now.addingTimeInterval(-Double(index) * 172800))
          try? await access.storage.recordListening(
            play, occurrence: UUID(), start: .new, in: library, access: access)
        }
        _ = try? await access.storage.listeningTime(access, adding: Self.sampleDays(125), now: .now)
        feed.picks.topic = initialTopic
        seeded = true
      }
    }
  }
#endif

struct MixArtwork: View {
  var body: some View {
    Canvas { context, size in
      let unit = size.width
      let center = CGPoint(x: unit / 2, y: unit / 2)
      let ink = Color(red: 0.13, green: 0.08, blue: 0.15)
      let gold = Color(red: 1, green: 0.82, blue: 0.53)
      let rose = Color(red: 0.92, green: 0.38, blue: 0.35)
      context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
        Gradient(colors: [gold, rose]), startPoint: .zero, endPoint: CGPoint(x: unit, y: unit)))
      for index in 0..<14 {
        let t = Double(index) / 13
        let rect = CGRect(x: unit * (0.08 + 0.46 * t), y: unit * 0.12,
          width: unit * 0.38, height: unit * 0.76)
        let path = Path(ellipseIn: rect).applying(
          CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: -.pi / 5).translatedBy(x: -center.x, y: -center.y))
        context.stroke(path, with: .color(ink), lineWidth: unit * 0.012)
      }
    }
    .aspectRatio(1, contentMode: .fit)
    .clipShape(.rect(cornerRadius: AppRadius.album))
    .accessibilityHidden(true)
  }
}

struct DiscoveryLoading: View {
  var home: DiscoveryAnchor?
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.section) {
      if let home {
        DiscoveryShelfSkeleton(anchor: home)
      } else {
        DiscoveryHeroSkeleton(home: false)
        DiscoveryShelfSkeleton(anchor: .gems, home: false)
      }
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading recommendations")
  }
}

struct DiscoveryView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let scope: UUID
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  let find: (String, MusicCategory) -> Void
  enum Page: Hashable { case music(DiscoveryAnchor), listening }
  let feed: DiscoveryFeed
  var page = Page.music(.top)
  @State private var positioned = false
  private struct RankingContext: Equatable {
    let scope: UUID
    let window: ListeningWindow
    let revision: UInt64
    let device: String?
    let sharedRevision: Int?
  }
  private struct RankingRequest: Equatable {
    let context: RankingContext
    let attempt: Int
  }
  private var rankingRequest: RankingRequest {
    RankingRequest(context: .init(scope: scope, window: window, revision: store.listeningRevision,
      device: selectedDevice, sharedRevision: store.desktop?.rankingSync.revision), attempt: rankingAttempt)
  }
  private func current(_ request: RankingRequest, library: String) -> Bool {
    !Task.isCancelled && request == rankingRequest && browser.metadataIsCurrent(scope: scope, library: library)
  }
  private enum Rankings {
    case loading, ready(ListeningHighlights, RankingRequest), failed
  }
  @State private var metadata: [String: MusicItem] = [:]
  @State private var newArtistsOnly = false
  @State private var window = ListeningWindow(.week)
  @State private var selectedDevice: String?
  @State private var rankingAttempt = 0
  @State private var rankings = Rankings.loading
  @State private var expanded = false
  @Namespace private var artwork
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    BrowseScrollViewport { insets, _ in
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: AppSpacing.section) {
            switch page {
            case .music:
              Group {
                switch feed.content {
                case .loading: DiscoveryLoading()
                case .failed:
                  RetryNotice(message: "Recommendations couldn’t load.") { feed.reload() }.pagePadding()
                case .ready(let music): selections(music)
                }
              }
            case .listening:
              ListeningDashboard(store: store, highlight: highlight, window: $window, selected: $selectedDevice)
              if selectedPeer == nil || shared?.devices.contains(where: { $0.deviceId == selectedPeer?.id }) == true {
                VStack(alignment: .leading, spacing: AppSpacing.block) { listeningHistory }
                  .task(id: rankingRequest) { await loadRankings() }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, AppSpacing.compact)
          .padding(.bottom, insets.bottom + AppSpacing.section)
        }
        .scrollEdgeEffectStyle(.soft, for: .vertical)
        .onChange(of: feed.content.loaded, initial: true) { _, ready in
          guard ready, !positioned, case .music(let anchor) = page, anchor != .top else { return }
          positioned = true
          proxy.scrollTo(anchor, anchor: .top)
        }
      }
    }
    .onChange(of: window) { rankings = .loading; newArtistsOnly = false }
    .onChange(of: selectedDevice) { rankings = .loading; newArtistsOnly = false }
    .onChange(of: store.desktop?.rankingSync.revision) {
      if shared == nil { rankings = .loading; metadata = [:] }
    }
    .navigationTitle(page == .listening ? "Listening" : "For You").navigationBarTitleDisplayMode(.inline)
  }

  @ViewBuilder private func selections(_ music: MusicDiscovery) -> some View {
    let parts = DiscoverySections(
      store: store, browser: browser, picks: feed.picks, recommendations: music.recommendations,
      isCurrent: isCurrent, open: open)
    parts.hero
    parts.similar
    parts.gems
    parts.rediscover
    parts.standalone
    if music.daily.isEmpty && music.recommendations.feature(.time) == nil {
      ContentUnavailableView("No songs yet", systemImage: "music.note",
        description: Text("Your mix starts with songs from this library."))
    } else if !music.daily.isEmpty {
      VStack(spacing: AppSpacing.compact) {
        dailyMix(music.daily)
        if expanded { songs(music.daily) }
      }.pagePadding()
      if !music.onRepeat.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          ShelfTitle(title: "On repeat", showsChevron: false)
          songs(music.onRepeat)
        }.pagePadding()
      }
      albumShelf("Albums on repeat", music.repeatAlbums)
    }
  }

  private func dailyMix(_ tracks: [MusicItem]) -> some View {
    let selection = store.playbackSelection(tracks, library: browser.authorizedLibrary)
    var seen = Set<String>()
    let artists = Array(tracks.map(\.artist).filter { seen.insert($0).inserted }.prefix(3)).formatted(.list(type: .and))
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.group))
      : AnyLayout(HStackLayout(spacing: AppSpacing.block))
    return layout {
      MixArtwork().frame(width: AppSize.sheetTarget * 2)
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Daily mix").font(AppType.identity)
        Text(artists).font(AppType.notice).foregroundStyle(.secondary).lineLimit(2)
        Button {
          withAnimation(reduceMotion ? nil : AppMotion.feedback) { expanded.toggle() }
        } label: {
          HStack(spacing: AppSpacing.detail) {
            Text(tracks.count == 1 ? "1 song" : "\(tracks.count) songs")
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
              .font(AppType.secondary.weight(.semibold))
          }.font(AppType.control).frame(minHeight: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Hide mix songs" : "Show mix songs")
        .accessibilityIdentifier("daily-tracks")
      }.frame(maxWidth: .infinity, alignment: .leading)
      Button {
        if isCurrent(), let selection { store.playSelection(selection) }
      } label: {
        Image(systemName: "play.fill").font(.body.weight(.semibold))
          .frame(width: AppSize.target, height: AppSize.target)
          .foregroundStyle(AppColor.onTint).background(AppColor.tint, in: .circle)
      }.buttonStyle(.plain).disabled(selection == nil)
        .accessibilityLabel("Play daily mix").accessibilityIdentifier("daily-play")
    }
    .padding(AppSpacing.block)
    .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
  }

  private func songs(_ items: [MusicItem], counts: [String: Int] = [:]) -> some View {
    let selection = store.playbackSelection(items, library: browser.authorizedLibrary)
    return ForEach(items.enumerated(), id: \.element.id) { index, track in
      CatalogSongRow(
        song: CatalogSong(
          store: store, track: track, selection: selection, action: .init(isCurrent: isCurrent),
          open: { open($0, nil) }, find: find),
        queueIndex: index, subtitle: counts[playlistTrackKey(track.id)].map { playCount($0) + " · " + track.artist } ?? track.artist)
    }
  }

  @ViewBuilder private func albumShelf(
    _ name: String, _ albums: [MusicItem], caption: String? = nil, counts: [String: Int] = [:]
  ) -> some View {
    if !albums.isEmpty {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        VStack(alignment: .leading, spacing: 0) {
          ShelfTitle(title: name, showsChevron: false)
          if let caption { Text(caption).font(AppType.notice).foregroundStyle(.secondary) }
        }.pagePadding()
        CardShelf {
          ForEach(albums) { album in
            AlbumCard(
              store: store, album: album, browser: browser, artwork: artwork,
              open: open, isCurrent: isCurrent, subtitle: counts[playlistTrackKey(album.id)].map(playCount))
              .frame(width: AppSize.musicShelfItem)
          }
        }
      }
    }
  }

  private func playCount(_ value: Int) -> String {
    value == 1 ? "1 play" : "\(value.formatted()) plays"
  }

  private var selectedPeer: ListeningDevice? {
    guard let selectedDevice else { return nil }
    return store.desktop?.listeningPeers.first { $0.id == selectedDevice }
  }

  private var shared: RankingExchange? { store.desktop?.rankingSync.state.results }

  private var highlight: ListeningHighlight? {
    guard case .ready(let summary, _) = rankings,
      let favorite = summary.songs.first, let song = metadata[favorite.id] else { return nil }
    return ListeningHighlight(scope: historyTitle, song: song.title, artist: song.artist, count: playCount(favorite.plays))
  }

  private var historyTitle: String {
    if let selectedPeer { return "On " + selectedPeer.name }
    return selectedDevice == nil && shared?.devices.isEmpty == false ? "All devices" : "On this iPhone"
  }

  private func loadRankings() async {
    guard let library = browser.authorizedLibrary else { return }
    let request = rankingRequest
    if case .ready(let summary, let prior) = rankings, prior.context == request.context,
      prior.attempt != request.attempt {
      await loadAlbums(summary, known: metadata, request: request, library: library)
      return
    }
    let period = window
    let exchange = shared
    let device = selectedDevice
    do {
      var entries = selectedPeer == nil ? try await store.listeningItems(in: library) : ListeningItems()
      if let exchange {
        for remote in exchange.devices where device == nil || device == remote.deviceId {
          entries.items.append(contentsOf: remote.items)
          entries.partial = entries.partial || exchange.partial == true
        }
      }
      try Task.checkCancellation()
      var known = metadata
      let requested = await ListeningHighlights.trackIDs(entries, window: period, known: known)
      if !requested.isEmpty {
        let tracks = try await browser.rankingMetadata(requested, category: .songs, scope: scope)
        known.merge(tracks) { _, new in new }
      }
      let summary = await ListeningHighlights.build(window: period, items: entries, tracks: known)
      await loadAlbums(summary, known: known, request: request, library: library)
    } catch {
      if current(request, library: library) { rankings = .failed }
    }
  }

  private func loadAlbums(_ summary: ListeningHighlights, known: [String: MusicItem],
    request: RankingRequest, library: String) async {
    guard current(request, library: library) else { return }
    let wanted = summary.missingAlbums(in: known)
    var known = known
    if !wanted.isEmpty, let albums = try? await browser.rankingMetadata(wanted.sorted(), category: .albums, scope: scope) {
      known.merge(albums) { _, new in new }
    }
    guard current(request, library: library) else { return }
    metadata = known
    rankings = .ready(summary, request)
  }

  @ViewBuilder private var listeningHistory: some View {
    switch rankings {
    case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem).pagePadding()
    case .failed:
      RetryNotice(message: "Listening history couldn’t load.") { rankingAttempt += 1 }.pagePadding()
    case .ready(let summary, _):
      let known = metadata
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        Divider()
        let layout = typeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AppSpacing.compact))
        layout {
          Text(historyTitle).font(AppType.identity).frame(maxWidth: .infinity, alignment: .leading)
          let albums = summary.albumCount == 1 ? "1 album" : "\(summary.albumCount.formatted()) albums"
          Text(playCount(summary.plays) + " · " + albums).font(AppType.notice).foregroundStyle(.secondary)
        }.padding(.top, AppSpacing.compact)
        if browser.libraries.count > 1, let library = browser.libraries.first(where: { $0.id == browser.authorizedLibrary }) {
          Text(library.title).font(AppType.notice).foregroundStyle(.secondary)
        }
        if summary.partial {
          Text("Some plays are outside this library or unavailable.").font(AppType.notice).foregroundStyle(.secondary)
        }
        if summary.plays == 0 {
          Text("No plays in this period.").font(AppType.primary).foregroundStyle(.secondary)
        } else {
          let top = summary.songs
          VStack(alignment: .leading, spacing: 0) {
            ShelfTitle(title: "Top songs", showsChevron: false)
            songs(top.compactMap { known[$0.id] }, counts: Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0.plays) }))
          }
        }
      }.pagePadding()
      if !summary.missingAlbums(in: known).isEmpty {
        RetryNotice(message: "Some albums couldn’t load.") { rankingAttempt += 1 }.pagePadding()
      }
      let albums = summary.albums
      albumShelf("Top albums", albums.compactMap { known[$0.id] },
        counts: Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0.plays) }))
      if !summary.artists.isEmpty { artists(summary) }
      if !summary.rediscovered.isEmpty {
        let found = summary.rediscovered.prefix(6)
        albumShelf("Back in rotation", found.compactMap { known[$0.id] },
          caption: "You returned after 30 days or more.",
          counts: Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.plays) }))
      }
    }
  }

  private func artists(_ summary: ListeningHighlights) -> some View {
    let fresh = newArtistsOnly && !summary.discovered.isEmpty
    return VStack(alignment: .leading, spacing: AppSpacing.compact) {
      HStack {
        ShelfTitle(title: fresh ? "New artists" : "Top artists", showsChevron: false)
        if !summary.discovered.isEmpty {
          Button {
            newArtistsOnly.toggle()
          } label: {
            Text(fresh ? "Show top" : "\(summary.discovered.count) new")
              .font(AppType.control).frame(minHeight: AppSize.target)
          }.buttonStyle(.plain).accessibilityIdentifier("listening-artists")
        }
      }.pagePadding()
      if fresh {
        Text("First heard this \(window.period.title.lowercased()) in the last 365 days of history.")
          .font(AppType.notice).foregroundStyle(.secondary).pagePadding()
      }
      CardShelf {
        ForEach(fresh ? summary.discovered : summary.artists) { rank in
          if let credit = summary.credits[rank.id] {
            HomeTile(title: credit.name, subtitle: playCount(rank.plays), actionLabel: "Open " + credit.name,
              action: { if isCurrent() { open(credit.item, nil) } }
            ) {
              CatalogCover(store: store, item: credit.item, origin: store.playbackOrigin(library: browser.authorizedLibrary))
                .clipShape(.circle)
            }.frame(width: AppSize.musicShelfItem)
          }
        }
      }
    }
  }
}
