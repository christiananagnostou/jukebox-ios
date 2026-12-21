import SwiftUI

#if DEBUG
  #Preview("For you — daily mix and repeat plays") {
    DiscoveryPreview()
  }
  #Preview("For you — large text and RTL") {
    DiscoveryPreview()
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Listening — Mac and iPhone this month") {
    DiscoveryPreview(showTime: true)
  }
  #Preview("For you — cold library") {
    DiscoveryLoading()
  }
  struct DiscoveryPreview: View {
    var showTime = false
    @State private var seeded = false
    @State private var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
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
      NavigationStack {
        if seeded, let browser = store.browser {
          DiscoveryView(
            store: store, browser: browser, scope: browser.scope, isCurrent: { true },
            open: { _, _ in }, find: { _, _ in }, page: showTime ? .listening : .music)
        }
      }
      .task {
        let desktop = LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture())
        await store.enterFixture(service: FixtureCatalog(
          source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
          singleLibrary: true), desktop: desktop)
        if let invitation = DesktopInvitation(DesktopFixture.invitation) {
          await desktop.restore()
          await desktop.pair(invitation, catalog: store.transferCatalog)
        }
        await store.browser?.loadLibraries()
        guard !seeded, let library = store.browser?.authorizedLibrary, let access = store.mediaStorage else { return }
        for index in (0..<21).reversed() {
          let song = CatalogFixtures.tracks(CatalogFixtures.album(index % 5))[index % 3]
          let play = ListeningHistory.Play(
            song: song.id, album: song.albumID, date: .now.addingTimeInterval(-Double(index) * 172800))
          try? await access.storage.recordListening(
            play, occurrence: UUID(), start: .new, in: library, access: access)
        }
        _ = try? await access.storage.listeningTime(access, adding: Self.sampleDays(125), now: .now)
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

private struct DiscoveryLoading: View {
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem)
      CatalogLoadingRows(rows: 6)
    }.pagePadding().accessibilityElement(children: .ignore).accessibilityLabel("Loading your mix")
  }
}

struct DiscoveryView: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let scope: UUID
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  let find: (String, MusicCategory) -> Void
  private enum Content {
    case loading, ready(MusicDiscovery), failed
    var waiting: Bool { if case .loading = self { true } else { false } }
    var loaded: Bool { if case .ready = self { true } else { false } }
  }
  enum Page { case music, listening }
  @State private var content = Content.loading
  @State var page = Page.music
  private struct RankingRequest: Equatable {
    let window: ListeningWindow
    let revision: UInt64
    let attempt: Int
  }
  private enum Rankings {
    case loading, ready(ListeningSummary, [String: MusicItem]), failed
  }
  @State private var window = ListeningWindow(.month)
  @State private var selectedDevice: String?
  @State private var rankingAttempt = 0
  @State private var rankings = Rankings.loading
  @State private var expanded = false
  @State private var attempt = 0
  @Namespace private var artwork
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    VStack(spacing: AppSpacing.block) {
      Picker("For you", selection: $page) {
        Text("Music").tag(Page.music)
        Text("Listening").tag(Page.listening)
      }.pickerStyle(.segmented).pagePadding()
      BrowseScrollViewport { insets, _ in
        ScrollView {
          VStack(alignment: .leading, spacing: AppSpacing.section) {
            switch page {
            case .music:
              Group {
                switch content {
                case .loading: DiscoveryLoading()
                case .failed:
                  RetryNotice(message: "Your mix couldn’t load.") { attempt += 1 }.pagePadding()
                case .ready(let music): selections(music)
                }
              }.revealAfterLoading(waiting: content.waiting, populated: content.loaded)
            case .listening:
              ListeningDashboard(store: store, window: $window, selected: $selectedDevice)
              if showsLocalHistory {
                VStack(alignment: .leading, spacing: AppSpacing.block) { localHistory }
                  .task(id: RankingRequest(
                    window: window, revision: store.listeningRevision, attempt: rankingAttempt)
                  ) { await loadRankings() }
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.bottom, insets.bottom + AppSpacing.section)
        }.id(page)
      }
    }
    .onChange(of: window) { rankings = .loading }
    .navigationTitle("For you").navigationBarTitleDisplayMode(.inline)
    .task(id: attempt) {
      guard browser.scope == scope, let library = browser.authorizedLibrary else { return }
      if case .ready = content { return }
      content = .loading
      let history = try? await store.listeningHistory(in: library)
      guard !Task.isCancelled else { return }
      do {
        let result = try await browser.discovery(scope: scope, history: history)
        if !Task.isCancelled { content = .ready(result) }
      } catch {
        if !Task.isCancelled, browser.scope == scope { content = .failed }
      }
    }
  }

  @ViewBuilder private func selections(_ music: MusicDiscovery) -> some View {
    if music.daily.isEmpty {
      ContentUnavailableView("No songs yet", systemImage: "music.note",
        description: Text("Your mix starts with songs from this library."))
    } else {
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
      albumShelf("Rediscover", music.rediscover, caption: "From songs you played over a month ago")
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
          withAnimation(reduceMotion ? nil : .snappy) { expanded.toggle() }
        } label: {
          HStack(spacing: AppSpacing.detail) {
            Text(tracks.count == 1 ? "1 song" : "\(tracks.count) songs")
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
              .font(.caption.weight(.semibold))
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
        queueIndex: index, subtitle: counts[track.id].map { playCount($0) + " · " + track.artist } ?? track.artist)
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
              open: open, isCurrent: isCurrent, subtitle: counts[album.id].map(playCount))
              .frame(width: AppSize.musicShelfItem)
          }
        }
      }
    }
  }

  private func playCount(_ value: Int) -> String {
    value == 1 ? "1 play" : "\(value.formatted()) plays"
  }

  private var showsLocalHistory: Bool {
    guard let selectedDevice, case .available(let peers) = store.desktop?.listening else { return true }
    return !peers.contains { $0.id == selectedDevice }
  }

  private func loadRankings() async {
    guard let library = browser.authorizedLibrary else { return }
    let period = window
    do {
      let history = try await store.listeningHistory(in: library)
      let summary = await history.summary(in: period)
      guard !Task.isCancelled, browser.metadataIsCurrent(scope: scope, library: library) else { return }
      var known: [String: MusicItem] = [:]
      if case .ready(let music) = content { known = music.tracks.merging(music.albums) { song, _ in song } }
      rankings = .ready(summary, known)
      let items = await browser.rankedItems(summary, excluding: Set(known.keys), scope: scope)
      guard !Task.isCancelled, browser.metadataIsCurrent(scope: scope, library: library) else { return }
      if !items.isEmpty {
        for item in items { known[item.id] = item }
        rankings = .ready(summary, known)
      }
    } catch {
      if !Task.isCancelled { rankings = .failed }
    }
  }

  @ViewBuilder private var localHistory: some View {
    switch rankings {
    case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem).pagePadding()
    case .failed:
      RetryNotice(message: "Listening history couldn’t load.") { rankingAttempt += 1 }.pagePadding()
    case .ready(let summary, let known):
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          HStack {
            Text("On this iPhone")
            if browser.libraries.count > 1, let library = browser.libraries.first(where: { $0.id == browser.authorizedLibrary }) {
              Spacer()
              Text(library.title).lineLimit(1)
            }
          }.font(AppType.control).foregroundStyle(.secondary)
          Text(playCount(summary.plays)).font(.title2.bold()).monospacedDigit()
          if summary.plays == 0 {
            Text("No plays in this period.").font(AppType.primary)
          } else {
            let songs = summary.songCount == 1 ? "1 song" : "\(summary.songCount.formatted()) songs"
            let albums = summary.albumCount == 1 ? "1 album" : "\(summary.albumCount.formatted()) albums"
            let days = summary.activeDays == 1 ? "1 active day" : "\(summary.activeDays.formatted()) active days"
            Text([songs, albums, days].joined(separator: " · ")).font(AppType.primary)
          }
          Text("A play counts after 30 seconds or half of a shorter song.")
            .font(AppType.notice).foregroundStyle(.secondary)
          if summary.isPartial {
            Text("Some older plays aren’t included.").font(AppType.notice)
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(AppSpacing.block)
          .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
        let top = summary.topSongs
        let items = top.compactMap { known[$0.id] }
        if !items.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ShelfTitle(title: "Top songs", showsChevron: false)
            songs(items, counts: Dictionary(uniqueKeysWithValues: top.map { ($0.id, $0.plays) }))
          }
        }
      }.pagePadding()
      let albums = summary.topAlbums
      albumShelf("Top albums", albums.compactMap { known[$0.id] },
        counts: Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0.plays) }))
    }
  }
}
