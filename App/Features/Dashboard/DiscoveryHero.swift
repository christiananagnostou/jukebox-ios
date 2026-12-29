import SwiftUI

#if DEBUG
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
    let topics = DiscoveryTopic.allCases.filter { recommendations.feature($0)?.albums.isEmpty == false }
    if let first = topics.first {
      let active = topics.contains(discovery.picks.topic) ? discovery.picks.topic : first
      VStack(spacing: AppSpacing.compact) {
        if let feature = discovery.picks.feature(in: recommendations, for: active) {
          DiscoveryFeatureCard(discovery: discovery, topic: active, feature: feature)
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

private struct DiscoveryFeatureCard: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature
  @Namespace private var artwork

  var body: some View {
    let albums = Array(feature.albums.prefix(2))
    let origin = discovery.origin
    let playback = discovery.store.albumPairState(albums, origin: origin)
    VStack(spacing: AppSpacing.compact) {
      FeatureHeading(feature: feature, notice: playback.notice) {
        if albums.count == 2 {
          PairButton(state: playback) {
            if discovery.isCurrent() { discovery.store.toggleAlbumPair(albums, origin: origin) }
          }
          .disabled(origin == nil || playback == .loading || discovery.store.outputBusy)
        }
        if let show = discovery.show {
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
            .padding(.leading, AppSpacing.compact)
            .frame(minWidth: AppSize.target, minHeight: AppSize.target)
            .contentShape(.rect)
          }
          .buttonStyle(.plain).accessibilityLabel("For you")
          .accessibilityValue(feature.title + ", " + (playback.notice ?? feature.caption))
          .accessibilityIdentifier("music-discovery")
        } else {
          options
        }
      }
      HStack(spacing: AppSpacing.compact) {
        ForEach(albums.enumerated(), id: \.element.id) { index, album in
          Button {
            if discovery.isCurrent() { discovery.open(album, artwork) }
          } label: {
            CatalogCover(
              store: discovery.store, item: album, origin: origin, cornerRadius: AppRadius.album,
              showsBorder: false
            ) {
              if discovery.isCurrent() {
                discovery.picks.failedCovers.insert(album.id)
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
      HStack(spacing: AppSpacing.compact) {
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
