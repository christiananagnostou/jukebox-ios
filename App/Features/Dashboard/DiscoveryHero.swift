import SwiftUI

#if DEBUG
  #Preview("Music Home — connected albums and first artist") {
    DiscoveryPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("Music Home — short titles and long titles at the same height") {
    VStack(spacing: AppSpacing.compact) {
      ForEach([0, 2], id: \.self) { index in
        let pair = AlbumFeature.pair(CatalogFixtures.album(index), CatalogFixtures.album(index + 1), title: "Focus")
        DiscoveryAlbumStack(feature: pair) { album in
          CoverArt(data: nil, demo: true, fallbackTitle: album?.title, cornerRadius: AppRadius.tile)
        }
      }
    }
    .pagePadding().themeCanvas()
  }
  #Preview("For You — Focus with recommendation tools in the toolbar") {
    DiscoveryPreview(initialTopic: .focus)
  }
  #Preview("Music Home and For You — same album bar, two destinations") {
    TabView {
      DiscoveryShelfPreview(home: true)
      DiscoveryShelfPreview(home: false)
    }
    .tabViewStyle(.page)
  }
  #Preview("Music Home — compact staggered pair above Hidden gems") {
    DiscoveryShelfPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("For You — ordered albums and recommendations") {
    DiscoveryShelfPreview(home: false).preferredColorScheme(.light)
  }
  #Preview("For You — Daily mix over a paused album") {
    QueuePreview(.discovery).preferredColorScheme(.light)
  }
  private struct DiscoveryShelfPreview: View {
    let home: Bool
    @State private var store = PlayerStore.preview()
    @State private var picks = DiscoveryPicks()

    var body: some View {
      if let browser = store.browser, browser.authorizedLibrary != nil {
        let calendar = ListeningDay.calendar
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 18))!
        let records = (0..<24).map { DiscoveryAlbum(item: CatalogFixtures.album($0), plays: $0 < 6 ? 8 - $0 : 0) }
        let recommendations = AlbumRecommendations(
          entries: records, songs: [], recent: [records[0].item.id],
          lastPlayed: [records[1].item.id: date.addingTimeInterval(-60 * 86400)],
          now: date, calendar: calendar)
        let sections = DiscoverySections(
          store: store, browser: browser, picks: picks, recommendations: recommendations,
          isCurrent: { true }, open: { _, _ in }, show: home ? { _ in } : nil)
        ScrollView {
          VStack(spacing: AppSpacing.section) {
            sections.hero
            if !home { sections.similar }
            sections.gems
            sections.rediscover
          }
        }.themeCanvas()
      } else {
        DiscoveryHeroSkeleton().task {
          await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
          await store.browser?.loadLibraries()
        }
      }
    }
  }

  #Preview("Music Home — long press a recent or featured album") {
    DiscoveryPreview(paired: false, home: true, recent: [0, 1]).preferredColorScheme(.light)
  }
  #Preview("For You — evening with one illustrated album") {
    @Previewable @State var store = PlayerStore.preview()
    @Previewable @State var picks = DiscoveryPicks()
    if let browser = store.browser, browser.authorizedLibrary != nil {
      let entries = [0, 4, 9].map { DiscoveryAlbum(item: CatalogFixtures.album($0)) }
      let recommendations = AlbumRecommendations(
        entries: entries, songs: [], recent: [], lastPlayed: [:],
        now: ListeningDay.calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 18))!,
        calendar: ListeningDay.calendar)
      let sections = DiscoverySections(
        store: store, browser: browser, picks: picks, recommendations: recommendations,
        isCurrent: { true }, open: { _, _ in }, show: { _ in })
      VStack(spacing: AppSpacing.section) {
        sections.hero
        sections.gems
      }
    } else {
      DiscoveryHeroSkeleton().task {
        await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
        await store.browser?.loadLibraries()
      }
    }
  }
  #Preview("For You — Gruvbox topic rail on Music Home") {
    DiscoveryPreview(home: true)
      .environment(\.appTheme, ThemeChoice(preset: .gruvbox))
      .preferredColorScheme(.light)
  }
  #Preview("Music Home — open For You from the greeting, hold Play for both albums") {
    DiscoveryPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("For You — hold either album to queue both") {
    DiscoveryPreview(paired: false).preferredColorScheme(.dark)
  }
  #Preview("For You — Focus pair on a narrow page") {
    DiscoveryPreview(initialTopic: .focus).frame(maxWidth: 320).preferredColorScheme(.light)
  }
  #Preview("For You — large RTL on narrow Home") {
    DiscoveryPreview(home: true)
      .frame(maxWidth: 320)
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Double feature — Play both, loading, pause, resume and retry") {
    PairButtonPreview()
  }
  struct PairButtonPreview: View {
    var body: some View {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        ForEach([AlbumPairState.ready, .loading, .playing, .paused, .failed(album: "Slow tide")], id: \.self) { state in
          if let notice = state.notice { Text(notice).font(AppType.notice) }
          PairButton(state: state) {}
        }
      }
      .padding().themeCanvas().preferredColorScheme(.dark)
    }
  }

  #Preview("Music Home — loading the compact pair") {
    VStack(spacing: AppSpacing.section) {
      DiscoveryHeroSkeleton()
      DiscoveryShelfSkeleton(anchor: .gems)
      DiscoveryShelfSkeleton(anchor: .standalone)
    }
  }
#endif

struct DiscoveryHero: View {
  let discovery: DiscoverySections
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let recommendations = discovery.recommendations
    let topics = discovery.topics
    if let active = discovery.activeTopic {
      VStack(spacing: AppSpacing.compact) {
        if let feature = discovery.picks.feature(in: recommendations, for: active) {
          DiscoveryFeature(discovery: discovery, topic: active, feature: feature)
        }
        if topics.count > 1 {
          LibraryCategoryTabs(
            choices: topics, selection: active, idPrefix: "discovery-topic-", idSuffix: { $0.rawValue },
            title: recommendations.label(for:)
          ) { topic in
            guard discovery.isCurrent() else { return }
            withAnimation(reduced ? nil : AppMotion.selection) { discovery.picks.topic = topic }
          }
        }
      }
    } else if let show = discovery.show {
      Button {
        if discovery.isCurrent() { show(.top) }
      } label: {
        HStack(spacing: AppSpacing.group) {
          MixArtwork().frame(width: AppSize.sheetTarget)
          MusicIdentityLabel(title: "For You", subtitle: "Daily mix and discovery")
        }
        .padding(AppSpacing.group).themePanel(radius: AppRadius.feature).contentShape(.rect)
      }
      .buttonStyle(.plain).accessibilityLabel("For you").accessibilityIdentifier("music-discovery")
    }
  }
}

private struct FeatureHeading<Actions: View>: View {
  let feature: AlbumFeature?
  var notice: String?
  var open: (() -> Void)?
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dynamicTypeSize) private var type

  private var caption: String {
    guard let feature else { return "2 albums · 75 min" }
    guard feature.artist != nil, feature.albums.count == 2 else { return feature.caption }
    return AlbumFeature.pair(feature.albums[0], feature.albums[1], title: feature.title).caption
  }

  private var title: some View {
    HomeSectionTitle(title: feature?.title ?? "Good evening", hasSubtitle: true)
      .foregroundStyle(AppColor.foreground)
      .lineLimit(type.isAccessibilitySize ? nil : 1)
  }

  var body: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(alignment: .bottom, spacing: AppSpacing.compact))
    layout {
      VStack(alignment: .leading, spacing: 0) {
        if let open, let feature {
          Button(action: open) { title }
            .buttonStyle(.plain)
            .accessibilityLabel(feature.title)
            .accessibilityValue(caption)
            .accessibilityHint("Opens For You")
            .accessibilityIdentifier("music-discovery")
        } else {
          title.accessibilityIdentifier("discovery-heading")
        }
        HomeSectionSubtitle(text: caption).accessibilityHidden(open != nil)
        if let notice { Text(notice).padding(.top, AppSpacing.detail) }
      }
      .font(AppType.notice)
      .foregroundStyle(AppColor.supporting)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .redacted(reason: feature == nil ? .placeholder : [])
      HStack(spacing: 0, content: actions).fixedSize(horizontal: true, vertical: false)
    }
  }
}

struct DiscoveryAlbumStack<Cover: View>: View {
  let feature: AlbumFeature?
  var queued = false
  @ViewBuilder let cover: (MusicItem?) -> Cover

  private let front = AppSize.sheetTarget
  private let back = AppSize.control
  private let inset = AppSpacing.block
  private let overlap = AppSpacing.group
  private var exposed: CGFloat { back - overlap }

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      artwork.accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 0) {
        let first = feature?.albums.first
        MusicIdentityLabel(title: first?.title ?? "The quiet hours", subtitle: first?.artist ?? "Mira Sol")
          .frame(minHeight: front)
        let second = feature?.albums.last?.title ?? "Slow tide"
        MusicOverflowText(text: queued ? "Queued next · \(second)" : second)
          .font(AppType.notice)
          .foregroundStyle(AppColor.supporting)
          .frame(minHeight: exposed)
          .padding(.leading, AppSpacing.compact)
      }
      .multilineTextAlignment(.leading)
      .redacted(reason: feature == nil ? .placeholder : [])
    }
    .padding(.horizontal, AppSpacing.group)
    .padding(.vertical, AppSpacing.compact)
    .themePanel().contentShape(.rect)
  }

  private var artwork: some View {
    ZStack(alignment: .topLeading) {
      cover(feature?.albums.last)
        .frame(width: back, height: back)
        .padding(.leading, inset)
        .padding(.top, front - overlap)
      cover(feature?.albums.first)
        .frame(width: front, height: front)
        .appShadow(.subtle)
      Path { path in
        let gap = AppSpacing.detail
        let x = inset / 3
        let y = exposed / 2
        path.move(to: CGPoint(x: x, y: gap))
        path.addLine(to: CGPoint(x: x, y: y - gap))
        path.addQuadCurve(to: CGPoint(x: x + gap, y: y), control: CGPoint(x: x, y: y))
        path.addLine(to: CGPoint(x: inset - gap, y: y))
      }
      .stroke(AppColor.supporting, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
      .frame(width: inset, height: exposed)
      .padding(.top, front)
    }
  }
}

@MainActor struct FeaturedPair {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature
  @Binding var pending: Task<Void, Never>?

  var queuedBoundary: AlbumBoundary? {
    guard let boundary = discovery.store.albumBoundary(
      origin: discovery.origin, recommendations: discovery.recommendations),
      boundary.album.id == feature.albums.first?.id, boundary.queued?.id == feature.albums.last?.id
    else { return nil }
    return boundary
  }

  var playback: AlbumPairState {
    discovery.store.albumPairState(feature.albums, origin: discovery.origin)
  }

  var isCurrent: Bool {
    let picks = discovery.picks
    guard discovery.isCurrent(), discovery.activeTopic == topic,
      picks.feature(in: discovery.recommendations, for: topic)?.albums == feature.albums,
      discovery.store.playbackOrigin(library: discovery.browser.authorizedLibrary) == discovery.origin
    else { return false }
    return !feature.albums.contains {
      picks.failedCovers.contains($0) && discovery.store.cover($0, origin: discovery.origin) == nil
    }
  }

  func cancel() {
    pending?.cancel()
    pending = nil
  }

  func toggle(_ expected: AlbumPairState) {
    guard isCurrent, playback == expected else { return }
    cancel()
    discovery.store.toggleAlbumPair(feature.albums, origin: discovery.origin)
  }

  func enqueue(next: Bool) {
    let store = discovery.store
    guard playback != .loading, !store.outputBusy else { return }
    let current = store.queueEditIsCurrent()
    withTracks { selection in
      guard current() else { return }
      store.enqueueSelection(selection, next: next)
    }
  }

  func withTracks(_ perform: @escaping (PlaybackSelection) -> Void) {
    let store = discovery.store
    guard isCurrent, let origin = discovery.origin else { return }
    func valid() -> Bool { !Task.isCancelled && isCurrent }
    cancel()
    pending = Task {
      defer { if !Task.isCancelled { pending = nil } }
      guard valid() else { return }
      do {
        let selection = try await store.albumPairSelection(feature.albums, origin: origin)
        guard valid(), selection.origin == origin else { return }
        perform(selection)
      } catch is CancellationError {
        return
      } catch {
        if valid() { store.showError(error.localizedDescription) }
      }
    }
  }
}

private struct DiscoveryFeature: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature
  @Namespace private var artwork
  @State private var pending: Task<Void, Never>?
  @State private var showAlbums = false

  var body: some View {
    let pair = FeaturedPair(discovery: discovery, topic: topic, feature: feature, pending: $pending)
    let albums = feature.albums
    VStack(spacing: AppSpacing.group) {
      DiscoveryFeatureHeading(pair: pair)
      if albums.count == 2 {
        let live = pair.queuedBoundary
        Button {
          if pair.isCurrent { showAlbums = true }
        } label: {
          DiscoveryAlbumStack(feature: feature, queued: live != nil) { item in
            if let item { cover(item) }
          }
          .id(topic).transition(.opacity)
        }
        .modifier(PairMenu(pair: pair, suggestions: true))
        .accessibilityLabel(albums.map { $0.title + ", " + discoveryCaption($0) }.joined(separator: ", then "))
        .accessibilityHint("Opens Next Album")
        .accessibilityIdentifier("discovery-pair")
        .nextAlbumDrawer(isPresented: $showAlbums, pair: pair, live: live)
      } else if let album = albums.first {
        Button {
          if pair.isCurrent { discovery.open(album, artwork) }
        } label: {
          AlbumBar {
            cover(album)
              .frame(width: AppSize.largeControl, height: AppSize.largeControl)
              .matchedTransitionSource(id: album.id, in: artwork) {
                $0.clipShape(.rect(cornerRadius: AppRadius.tile))
              }
          } identity: {
            MusicIdentityLabel(title: album.title, subtitle: album.artist, context: .album(album.id))
          }
        }
        .albumMenu(
          album, store: discovery.store, browser: discovery.browser, origin: discovery.origin,
          action: .init(isCurrent: { pair.isCurrent }))
        .accessibilityLabel("Explore album " + album.title)
        .accessibilityValue(discoveryCaption(album))
        .accessibilityIdentifier("featured-album-" + album.id)
      }
    }
    .onChange(of: topic) {
      pair.cancel()
      showAlbums = false
    }
    .onChange(of: feature.albums) { pair.cancel() }
    .onDisappear { pair.cancel() }
  }

  private func cover(_ album: MusicItem) -> some View {
    CatalogCover(
      store: discovery.store, item: album, origin: discovery.origin,
      cornerRadius: AppRadius.tile, showsBorder: false
    ) {
      if discovery.isCurrent() { discovery.picks.failedCovers.insert(album) }
    }
  }
}

private struct DiscoveryFeatureHeading: View {
  let pair: FeaturedPair
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var discovery: DiscoverySections { pair.discovery }

  private var open: (() -> Void)? {
    guard let show = discovery.show else { return nil }
    return {
      guard pair.isCurrent else { return }
      discovery.picks.topic = pair.topic
      show(.top)
    }
  }

  var body: some View {
    let albums = pair.feature.albums
    let playback = pair.playback
    FeatureHeading(feature: pair.feature, notice: playback.notice, open: open) {
      if albums.count == 2 {
        PairButton(state: playback) { pair.toggle(playback) }
          .disabled(discovery.origin == nil || playback == .loading || discovery.store.outputBusy)
          .accessibilityValue(albums.map(\.title).joined(separator: ", then "))
          .modifier(PairMenu(pair: pair))
      }
    }
    .toolbar {
      if discovery.show == nil {
        if discovery.recommendations.canShuffle(pair.topic) {
          PageIconItem(placement: .topBarTrailing) {
            Menu {
              MusicCommands(items: DiscoveryActions(pair: pair, reduced: reduced).items)
            } label: {
              PageActionLabel(title: "Recommendation options", symbol: AppSymbol.more)
            }
            .accessibilityIdentifier("discovery-options")
          }
        }
        if let artist = pair.feature.artist {
          PageIconItem(placement: .topBarTrailing) {
            Button {
              if pair.isCurrent { discovery.open(artist, nil) }
            } label: {
              PageActionLabel(title: "View artist", symbol: "person")
            }
            .accessibilityIdentifier("discovery-view-artist")
          }
        }
      }
    }
  }
}

private struct PairMenu: ViewModifier {
  let pair: FeaturedPair
  var suggestions = false
  @Environment(\.playlistPicker) private var playlistPicker
  @Environment(\.accessibilityReduceMotion) private var reduced

  func body(content: Content) -> some View {
    content.musicMenu { actions }
  }

  private var actions: [MusicCommand] {
    let store = pair.discovery.store
    var items: [MusicCommand] = []
    if pair.discovery.origin != nil {
      let playback = pair.playback
      let disabled = playback == .loading || store.outputBusy
      items.append(MusicCommand(
        playback.actionTitle, systemImage: playback == .playing ? "pause.fill" : "play.fill",
        id: "discovery-pair-toggle", disabled: disabled
      ) {
        pair.toggle(playback)
      })
      items.append(MusicCommand("Add both to queue", systemImage: "text.badge.plus", disabled: disabled) {
        pair.enqueue(next: false)
      })
      items.append(MusicCommand(
        "Play both next", systemImage: "text.line.first.and.arrowtriangle.forward", disabled: disabled
      ) {
        pair.enqueue(next: true)
      })
      if let playlistPicker {
        items.append(MusicCommand("Add both to playlist", systemImage: "music.note.list") {
          pair.withTracks { playlistPicker.present($0.items, from: $0.origin, store: store) }
        })
      }
    }
    if suggestions {
      items += DiscoveryActions(pair: pair, reduced: reduced).items
    }
    return items
  }
}

@MainActor private struct DiscoveryActions {
  let pair: FeaturedPair
  let reduced: Bool

  var items: [MusicCommand] {
    let topic = pair.topic
    guard pair.discovery.recommendations.canShuffle(topic) else { return [] }
    var items: [MusicCommand] = []
    if topic != .artist {
      for (index, album) in pair.feature.albums.enumerated() {
        items.append(MusicCommand("Replace “\(album.title)”", systemImage: "arrow.left.arrow.right") {
          replace(index)
        })
      }
    }
    items.append(MusicCommand(
      topic == .artist ? "Next artist" : "New pair", systemImage: "shuffle",
      id: topic == .artist ? "discovery-next-artist" : "discovery-new-pair"
    ) { replace(nil) })
    return items
  }

  private func replace(_ index: Int?) {
    guard pair.isCurrent else { return }
    pair.cancel()
    withAnimation(reduced ? nil : AppMotion.feedback) { pair.discovery.picks.shuffle(pair.topic, replacing: index) }
  }
}

extension AlbumPairState {
  var notice: String? {
    guard case .failed(let album) = self else { return nil }
    return "Couldn’t load “\(album)”"
  }

  var actionTitle: String {
    switch self {
    case .ready, .loading: "Play both"
    case .playing: "Pause"
    case .paused: "Resume"
    case .failed: "Try again"
    }
  }
}

private struct PairButton: View {
  let state: AlbumPairState
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Group {
        if state == .loading {
          ProgressView().controlSize(.mini).tint(AppColor.onTint)
        } else if state.notice != nil {
          Image(systemName: "arrow.clockwise")
        } else {
          MusicTransportSymbol(name: state == .playing ? "pause.fill" : "play.fill", size: AppSymbol.inlineSize)
        }
      }
      .foregroundStyle(AppColor.onTint)
      .frame(width: AppSize.control, height: AppSize.control)
      .background(AppColor.tint, in: .circle)
      .frame(width: AppSize.target, height: AppSize.target)
      .contentShape(.rect)
    }
    .accessibilityLabel(state == .loading ? "Loading albums" : state.actionTitle)
    .accessibilityHint(state.notice ?? "")
    .accessibilityIdentifier("discovery-play-both")
  }
}

struct DiscoveryHeroSkeleton: View {
  var body: some View {
    VStack(spacing: AppSpacing.compact) {
      FeatureHeading(feature: nil) {
        Skeleton(radius: AppRadius.pill).frame(width: AppSize.control, height: AppSize.control)
          .frame(width: AppSize.target, height: AppSize.target)
      }
      .padding(.bottom, AppSpacing.detail)
      DiscoveryAlbumStack(feature: nil) { _ in Skeleton(radius: AppRadius.tile) }
      LibraryCategoryTabs(
        choices: DiscoveryTopic.allCases, selection: .time, idPrefix: "loading-topic-",
        title: { $0.rawValue.capitalized }, select: { _ in }
      )
      .redacted(reason: .placeholder)
    }
    .pagePadding().loadingPlaceholder("Loading recommendations")
  }
}
