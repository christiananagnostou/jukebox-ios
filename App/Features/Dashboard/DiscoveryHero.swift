import SwiftUI

#if DEBUG
  #Preview("Music Home — evening pair, Hidden gems and Rediscover") {
    DiscoveryShelfPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("For You — evening pair and related albums") {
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
  #Preview("For You — two square covers on Music Home") {
    DiscoveryPreview(home: true).preferredColorScheme(.dark)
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

  #Preview("Album discovery — loading and controls") {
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
          VStack(spacing: AppSpacing.compact) {
            DiscoveryFeatureHeading(discovery: discovery, topic: active, feature: feature)
            DiscoveryFeatureArtwork(discovery: discovery, topic: active, feature: feature)
          }
          .id(active).transition(.opacity)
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
        if discovery.show != nil, discovery.linkShelf == nil {
          DiscoveryLink(discovery: discovery)
        }
      }
    } else if let show = discovery.show {
      Button {
        if discovery.isCurrent() { show(.top) }
      } label: {
        HStack(spacing: AppSpacing.group) {
          MixArtwork().frame(width: AppSize.sheetTarget)
          MusicIdentityLabel(title: "For You", subtitle: "Daily mix and discovery")
          Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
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
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    layout {
      VStack(alignment: .leading, spacing: AppSpacing.hair) {
        Text(feature?.title ?? "Good evening").font(AppType.identity)
          .accessibilityAddTraits(.isHeader).accessibilityIdentifier("discovery-heading")
        Text(notice ?? feature?.caption ?? "2 albums").font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .redacted(reason: feature == nil ? .placeholder : [])
      HStack(spacing: 0, content: actions).fixedSize(horizontal: true, vertical: false)
    }
  }
}

struct DiscoveryLink: View {
  let discovery: DiscoverySections

  var body: some View {
    if let show = discovery.show, let topic = discovery.activeTopic,
      let feature = discovery.picks.feature(in: discovery.recommendations, for: topic) {
      Button {
        guard discovery.isCurrent() else { return }
        discovery.picks.topic = topic
        show(.top)
      } label: {
        HStack(spacing: AppSpacing.detail) {
          Text("For You").font(AppType.notice)
          Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
        }
        .foregroundStyle(AppColor.supporting)
        .frame(minWidth: AppSize.target, minHeight: AppSize.target)
        .contentShape(.rect)
      }
      .buttonStyle(.plain).accessibilityLabel("For you")
      .accessibilityValue(feature.title + ", " + feature.caption)
      .accessibilityIdentifier("music-discovery")
    }
  }
}

private struct DiscoveryFeatureHeading: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature

  var body: some View {
    let albums = feature.albums
    let origin = discovery.origin
    let playback = discovery.store.albumPairState(albums, origin: origin)
    FeatureHeading(feature: feature, notice: playback.notice) {
      if albums.count == 2 {
        PairButton(state: playback) {
          guard discovery.isCurrent(), discovery.store.albumPairState(albums, origin: origin) == playback else { return }
          discovery.store.toggleAlbumPair(albums, origin: origin)
        }
        .disabled(origin == nil || playback == .loading || discovery.store.outputBusy)
        .accessibilityValue(albums.map(\.title).joined(separator: ", then "))
      }
      if discovery.show == nil { options }
    }
  }

  @ViewBuilder private var options: some View {
    if discovery.recommendations.canShuffle(topic) {
      Menu {
        DiscoveryActions(discovery: discovery, topic: topic)
      } label: {
        PageActionLabel(title: "Recommendation options", symbol: AppSymbol.more)
      }
      .buttonStyle(.plain).accessibilityIdentifier("discovery-options")
    }
    if let artist = feature.artist {
      Button {
        if discovery.isCurrent() { discovery.open(artist, nil) }
      } label: {
        Image(systemName: "person").font(AppType.primary)
          .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
      }
      .buttonStyle(.plain).accessibilityLabel("View artist").accessibilityIdentifier("discovery-view-artist")
    }
  }
}

private struct PairArtwork<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    HStack(spacing: AppSpacing.section, content: content)
      .overlay {
        Image(systemName: "arrow.forward").font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
      .padding(AppSpacing.compact)
      .themePanel(radius: AppRadius.album + AppSpacing.compact)
  }
}

private struct DiscoveryFeatureArtwork: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature
  @Namespace private var artwork

  var body: some View {
    let albums = feature.albums
    let origin = discovery.origin
    PairArtwork {
      ForEach(albums.enumerated(), id: \.element.id) { index, album in
        Button {
          if discovery.isCurrent() { discovery.open(album, artwork) }
        } label: {
          CatalogCover(
            store: discovery.store, item: album, origin: origin, cornerRadius: AppRadius.album,
            showsBorder: false
          ) {
            if discovery.isCurrent() {
              discovery.picks.failedCovers.insert(album)
            }
          }
          .matchedTransitionSource(id: album.id, in: artwork) {
            $0.clipShape(.rect(cornerRadius: AppRadius.album))
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Explore album " + album.title)
        .accessibilityValue(discoveryCaption(album))
        .accessibilityIdentifier("featured-album-" + album.id)
        .albumMenu(
          album, store: discovery.store, browser: discovery.browser, origin: origin,
          action: .init(isCurrent: discovery.isCurrent)
        ) {
          DiscoveryActions(discovery: discovery, topic: topic, index: index)
        }
      }
    }
  }
}

private struct DiscoveryActions: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  var index: Int?
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    if discovery.recommendations.canShuffle(topic) {
      if topic != .artist {
        if let index {
          Button("Replace album", systemImage: "arrow.left.arrow.right") { replace(index) }
            .accessibilityIdentifier("discovery-replace-album")
        } else if let feature = discovery.picks.feature(in: discovery.recommendations, for: topic) {
          ForEach(feature.albums.prefix(2).enumerated(), id: \.element.id) { index, album in
            Button("Replace “\(album.title)”", systemImage: "arrow.left.arrow.right") { replace(index) }
          }
        }
      }
      Button(topic == .artist ? "Next artist" : "New pair", systemImage: "shuffle") { replace(nil) }
        .accessibilityIdentifier(topic == .artist ? "discovery-next-artist" : "discovery-new-pair")
    }
  }

  private func replace(_ index: Int?) {
    guard discovery.isCurrent() else { return }
    withAnimation(reduced ? nil : AppMotion.feedback) { discovery.picks.shuffle(topic, replacing: index) }
  }
}

private extension AlbumPairState {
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
    .buttonStyle(.plain)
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
      PairArtwork {
        ForEach(0..<2) { _ in
          Skeleton(radius: AppRadius.album).aspectRatio(1, contentMode: .fit)
        }
      }
      LibraryCategoryTabs(
        choices: DiscoveryTopic.allCases, selection: .time, idPrefix: "loading-topic-",
        title: { $0.rawValue.capitalized }, select: { _ in }
      )
      .redacted(reason: .placeholder)
    }
    .pagePadding().allowsHitTesting(false)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading recommendations")
  }
}
