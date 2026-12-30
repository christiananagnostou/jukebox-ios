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
  #Preview("For You — opened from Songs on their own") {
    DiscoveryPreview(initialShelf: .standalone)
  }
  #Preview("For You — opened from Artist on Home") {
    DiscoveryPreview(initialTopic: .artist).preferredColorScheme(.dark)
  }
  #Preview("For you — large text and RTL") {
    DiscoveryPreview()
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Listening — ranked artists and missing portraits") {
    DiscoveryPreview(showTime: true, paired: false).preferredColorScheme(.dark)
  }
  #Preview("Listening — Mac and this device this week") {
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
    var recent = [Int]()
    var initialTopic: DiscoveryTopic = .time
    var initialShelf: DiscoveryAnchor = .top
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
                open: { _, _ in }, find: { _, _ in }, feed: feed, page: showTime ? .listening : .music(initialShelf))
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
        if !recent.isEmpty, let browser = store.browser {
          await browser.loadRecentAlbums(recent.map { CatalogFixtures.album($0).id }, scope: browser.scope)
        }
        guard let library = store.browser?.authorizedLibrary, let access = store.mediaStorage else { return }
        for index in (0..<21).reversed() {
          let album = showTime ? (index < 4 ? index : index % 3) : index % 5
          let song = CatalogFixtures.tracks(CatalogFixtures.album(album))[index % 3]
          let daysAgo = showTime ? max(0, index - 3) : index * 2
          let date = ListeningDay.calendar.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
          let play = ListeningHistory.Play(song: song.id, album: song.albumID, date: date)
          try? await access.storage.recordListening(
            play, occurrence: UUID(), start: .new, in: library, access: access)
          if showTime, index < 4 {
            let slice = ListeningSlice(day: ListeningDay.key(date), library: library)
            try? await access.storage.addItemTime([song.id: Double(50 - index * 12)], for: slice, now: .now, access: access)
          }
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
      context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
        Gradient(colors: [AppColor.desktopTime, AppColor.phoneTime]),
        startPoint: .zero, endPoint: CGPoint(x: unit, y: unit)))
      for index in 0..<14 {
        let t = Double(index) / 13
        let rect = CGRect(x: unit * (0.08 + 0.46 * t), y: unit * 0.12,
          width: unit * 0.38, height: unit * 0.76)
        let path = Path(ellipseIn: rect).applying(
          CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: -.pi / 5).translatedBy(x: -center.x, y: -center.y))
        context.stroke(path, with: .color(AppColor.canvas), lineWidth: unit * 0.012)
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
        DiscoveryHeroSkeleton()
        DiscoveryShelfSkeleton(anchor: .gems)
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
  var canvas: CGRect?
  @State private var positioned = false
  private struct RankingContext: Equatable {
    let scope: UUID
    let window: ListeningWindow
    let revision: UInt64
    let lease: UUID?
    let sources: ListeningHighlights.Sources
    let device: String?
    let sharedRevision: Int?
  }
  private struct RankingRequest: Equatable {
    let context: RankingContext
    let attempt: Int
  }
  private var rankingRequest: RankingRequest {
    RankingRequest(context: .init(scope: scope, window: window, revision: store.listeningRevision,
      lease: store.mediaStorage?.lease, sources: rankingSources,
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
  private static let artistPageSize = 6
  @State private var artistPage = 1
  @State private var window = ListeningWindow(.week)
  @State private var selectedDevice: String?
  @State private var rankingAttempt = 0
  @State private var rankings = Rankings.loading
  @State private var refreshFailed = false
  @State private var expanded = false
  @Namespace private var artwork
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    BrowseScrollViewport(canvas: canvas) { insets, _ in
      AlbumScrollReader { proxy in
        let loaded = feed.content.loaded
        let expectsHeader = canvas != nil
        ScrollView {
          VStack(alignment: .leading, spacing: page == .listening ? AppSpacing.compact : AppSpacing.section) {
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
              let available = rankingSources.permits(selectedPeer)
              ListeningDashboard(store: store, highlight: available ? highlight : nil, rankingsAvailable: available,
                window: $window, selected: $selectedDevice)
                .id(store.mediaStorage?.lease)
              if available {
                VStack(alignment: .leading, spacing: AppSpacing.block) { listeningHistory }
                  .task(id: rankingRequest) { await loadRankings() }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, AppSpacing.compact)
          .padding(.bottom, AppSpacing.section)
        }
        .pageMargins(insets)
        .modifier(DiscoveryRefresh(feed: feed, page: page, isCurrent: isCurrent))
        .onScrollGeometryChange(for: Bool.self) { geometry in
          loaded && geometry.contentSize.height > 0 && (!expectsHeader || geometry.contentInsets.top > 0)
        } action: { _, ready in
          guard ready, !positioned, case .music(let anchor) = page, anchor != .top else { return }
          proxy.scrollTo(anchor, anchor: .top)
          positioned = true
        }
      }
    }
    .onChange(of: store.mediaStorage?.lease) {
      resetRankings()
      metadata = [:]
    }
    .onChange(of: window) { resetRankings() }
    .onChange(of: selectedDevice) { resetRankings() }
    .onChange(of: rankingSources) { prior, current in
      if !current.retains(prior) {
        rankings = .loading
        metadata = [:]
      }
    }
    .themeCanvas()
    .navigationTitle(page == .listening ? "Listening" : "For You").pageHeader()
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
    if music.daily.isEmpty && !DiscoveryTopic.allCases.contains(where: { parts.recommendations.feature($0) != nil }) {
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
    let artists = Array(tracks.map(\.artist).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(3))
      .formatted(.list(type: .and))
    let songs = tracks.count == 1 ? "1 song" : "\(tracks.count) songs"
    let seconds = tracks.reduce(0) { $0 + $1.duration }
    let length = tracks.allSatisfy { $0.duration > 0 } ? Int(exactly: (seconds / 60).rounded()) : nil
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.group))
      : AnyLayout(HStackLayout(spacing: AppSpacing.block))
    return layout {
      MixArtwork().frame(width: AppSize.sheetTarget * 2)
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Daily mix").font(AppType.identity).accessibilityAddTraits(.isHeader)
        if !artists.isEmpty {
          Text(artists).font(AppType.notice).foregroundStyle(AppColor.supporting)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        }
        Button {
          withAnimation(reduceMotion ? nil : AppMotion.feedback) { expanded.toggle() }
        } label: {
          HStack(spacing: AppSpacing.detail) {
            Text(length.map { songs + " · " + String(max(1, $0)) + " min" } ?? songs)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
              .font(AppType.secondary.weight(.semibold))
          }.font(AppType.control).frame(minHeight: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Hide mix songs" : "Show mix songs")
        .accessibilityIdentifier("daily-tracks")
      }.frame(maxWidth: .infinity, alignment: .leading)
      DiscoveryPlayControl(store: store, selection: selection, title: "daily mix", isCurrent: isCurrent, prominent: true)
        .accessibilityIdentifier("daily-play")
    }
    .padding(AppSpacing.block)
    .themePanel(radius: AppRadius.feature)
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
          if let caption { Text(caption).font(AppType.notice).foregroundStyle(AppColor.supporting) }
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
  private var rankingSources: ListeningHighlights.Sources { .init(shared) }

  private var highlight: ListeningHighlight? {
    guard case .ready(let summary, _) = rankings,
      let favorite = summary.songs.first, let song = metadata[favorite.id] else { return nil }
    return ListeningHighlight(scope: historyTitle, song: song.title, artist: song.artist, count: playCount(favorite.plays))
  }

  private var historyTitle: String {
    if let selectedPeer { return "On " + selectedPeer.name }
    return selectedDevice == nil && shared?.devices.isEmpty == false ? "All devices" : "On this \(LocalPlaybackDevice.model)"
  }

  private func resetRankings() {
    rankings = .loading
    newArtistsOnly = false
    artistPage = 1
  }

  private func loadRankings() async {
    guard let library = browser.authorizedLibrary else { return }
    let request = rankingRequest
    if !refreshFailed, case .ready(let summary, let prior) = rankings, prior.context == request.context,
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
      guard current(request, library: library) else { return }
      if case .ready(_, let previous) = rankings,
        previous.context.window == period, previous.context.device == device, previous.context.scope == scope,
        previous.context.lease == request.context.lease, rankingSources.retains(previous.context.sources) {
        refreshFailed = true
      } else {
        rankings = .failed
      }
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
    refreshFailed = false
    rankings = .ready(summary, request)
  }

  @ViewBuilder private var listeningHistory: some View {
    switch rankings {
    case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem).pagePadding()
    case .failed:
      RetryNotice(message: "Listening history couldn’t load.") { rankingAttempt += 1 }.pagePadding()
    case .ready(let summary, _):
      let known = metadata
      if !summary.artists.isEmpty { artists(summary) }
      if refreshFailed {
        RetryNotice(message: "Listening history couldn’t refresh.") { rankingAttempt += 1 }.pagePadding()
      } else if !summary.missingAlbums(in: known).isEmpty {
        RetryNotice(message: "Some albums couldn’t load.") { rankingAttempt += 1 }.pagePadding()
      }
      let albums = summary.albums
      albumShelf("Albums", albums.compactMap { known[$0.id] },
        counts: Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0.plays) }))
      VStack(alignment: .leading, spacing: 0) {
        if summary.plays == 0 {
          Text("No plays in this period.").font(AppType.primary).foregroundStyle(AppColor.supporting)
        } else {
          let top = summary.songs
          ShelfTitle(title: "Songs", showsChevron: false)
          songs(top.compactMap { known[$0.id] }, counts: Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0.plays) }))
        }
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          let albums = summary.albumCount == 1 ? "1 album" : "\(summary.albumCount.formatted()) albums"
          Text(historyTitle)
          Text(playCount(summary.plays) + " · " + albums)
          if browser.libraries.count > 1, let library = browser.libraries.first(where: { $0.id == browser.authorizedLibrary }) {
            Text(library.title)
          }
          if summary.partial { Text("Some plays are outside this library or unavailable.") }
        }.font(AppType.notice).foregroundStyle(AppColor.supporting).padding(.top, AppSpacing.group)
      }.pagePadding()
      if !summary.rediscovered.isEmpty {
        let found = summary.rediscovered.prefix(6)
        albumShelf("Back in rotation", found.compactMap { known[$0.id] },
          caption: "You returned after 30 days or more.",
          counts: Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0.plays) }))
      }
    }
  }

  private func artists(_ summary: ListeningHighlights) -> some View {
    let all = newArtistsOnly ? summary.discovered : summary.artists
    let ranks = Array(all.prefix(artistPage * Self.artistPageSize))
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    return VStack(alignment: .leading, spacing: AppSpacing.group) {
      layout {
        ShelfTitle(title: "Artists", showsChevron: false)
        Picker("Artist ranking", selection: $newArtistsOnly) {
          Text("Top").tag(false)
          Text("New").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden()
        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        .frame(minWidth: AppSize.target * 2, minHeight: AppSize.target)
        .accessibilityIdentifier("listening-artists")
        .onChange(of: newArtistsOnly) { artistPage = 1 }
      }
      if newArtistsOnly {
        Text(ranks.isEmpty ? "No new artists this period." : "First heard this period, based on the last 365 days.")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
          .accessibilityIdentifier("listening-first-heard")
      } else if selectedDevice == nil && shared?.devices.isEmpty != false && store.desktop?.listeningPeers.isEmpty == false {
        Text("Rankings from this \(LocalPlaybackDevice.model)").font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
      ForEach(ranks) { rank in
        if let credit = summary.credits[rank.id] {
          let artist = metadata[rank.id] ?? credit.item
          Button {
            if isCurrent() { open(artist, nil) }
          } label: {
            HStack(spacing: AppSpacing.group) {
              CatalogCover(store: store, item: artist, origin: store.playbackOrigin(library: browser.authorizedLibrary))
                .frame(width: AppSize.recentAlbumCover, height: AppSize.recentAlbumCover)
              layout {
                Text(credit.name).font(AppType.control).multilineTextAlignment(.leading)
                  .frame(maxWidth: .infinity, alignment: .leading)
                Text(rank.listenedMs > 0 ? listeningDuration(rank.listenedMs) : playCount(rank.plays))
                  .font(AppType.notice.monospacedDigit()).foregroundStyle(AppColor.supporting)
              }
            }.contentShape(.rect)
          }
          .buttonStyle(.plain).accessibilityLabel("Open " + credit.name)
          .accessibilityValue(playCount(rank.plays)
            + (rank.listenedMs > 0 ? ", " + listeningDuration(rank.listenedMs, width: .wide) : ""))
        }
      }
      if ranks.count < all.count {
        Button("Show more artists") { artistPage += 1 }
          .font(AppType.control).frame(minHeight: AppSize.target)
      }
    }
    .pagePadding()
    .task(id: ranks.map(\.id)) {
      let request = rankingRequest
      let ids = ranks.map(\.id).filter { metadata[$0] == nil }
      guard !ids.isEmpty, let library = browser.authorizedLibrary,
        current(request, library: library),
        let portraits = try? await browser.rankingMetadata(ids, category: .artists, scope: scope),
        current(request, library: library) else { return }
      metadata.merge(portraits) { _, fresh in fresh }
    }
  }
}

private struct DiscoveryRefresh: ViewModifier {
  let feed: DiscoveryFeed
  let page: DiscoveryView.Page
  let isCurrent: () -> Bool

  func body(content: Content) -> some View {
    if case .music = page {
      content.refreshable {
        if isCurrent() { await feed.refreshAndWait() }
      }
    } else {
      content
    }
  }
}
