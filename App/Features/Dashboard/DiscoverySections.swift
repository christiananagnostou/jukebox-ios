import SwiftUI

#if DEBUG
  #Preview("Album discovery — Music Home") {
    DiscoveryPreview(home: true).preferredColorScheme(.dark)
  }
  #Preview("Album discovery — For You, narrow") {
    DiscoveryPreview().frame(maxWidth: 320)
  }
  #Preview("Album discovery — For You, large RTL") {
    DiscoveryPreview()
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif

extension HomeSection {
  var discoveryAnchor: DiscoveryAnchor? {
    switch self {
    case .forYou: .top
    case .gems: .gems
    case .rediscover: .rediscover
    case .standalone: .standalone
    default: nil
    }
  }
}

extension HomeLayout {
  var firstDiscovery: DiscoveryAnchor? { visible.lazy.compactMap(\.discoveryAnchor).first }
}

enum DiscoveryAnchor: String, Hashable {
  case top, gems, rediscover, standalone

  fileprivate var title: String {
    switch self {
    case .top: HomeSection.forYou.title
    case .gems: HomeSection.gems.title
    case .rediscover: HomeSection.rediscover.title
    case .standalone: HomeSection.standalone.title
    }
  }

  fileprivate var detail: String? {
    switch self {
    case .gems: "Albums you’ve played at most once"
    case .rediscover: "Last played 30 days ago or more"
    case .top, .standalone: nil
    }
  }

  @MainActor @ViewBuilder fileprivate var subtitle: some View {
    if let detail {
      Text(detail).font(AppType.notice).foregroundStyle(AppColor.supporting)
    }
  }

  @MainActor fileprivate func heading(home: Bool) -> some View {
    ShelfTitle(title: title, showsChevron: home, destination: "For You")
  }
}

@MainActor @Observable final class DiscoveryPicks {
  var topic = DiscoveryTopic.time
  var failedCovers = Set<MusicItem>()
  private var turns: [DiscoveryTopic: (first: Int, second: Int)] = [:]
  private var seed: String?
  private(set) var relatedTurn = 0

  func related(in suggestions: [AlbumRecommendations.RelatedAlbums]) -> AlbumRecommendations.RelatedAlbums? {
    suggestions.first { $0.id == seed } ?? suggestions.first
  }

  func chooseSeed(_ id: String?) {
    seed = id
    relatedTurn = 0
  }

  func refreshRelated(in suggestions: [AlbumRecommendations.RelatedAlbums]) {
    guard let current = related(in: suggestions) else { return }
    if current.canRotate {
      relatedTurn += 1
    } else if let index = suggestions.firstIndex(where: { $0.id == current.id }), suggestions.count > 1 {
      chooseSeed(suggestions[(index + 1) % suggestions.count].id)
    }
  }

  func shuffle(_ topic: DiscoveryTopic, replacing index: Int? = nil) {
    var turn = turns[topic] ?? (first: 0, second: 0)
    if index == nil || index == 0 { turn.first += 1 }
    if index == nil || index == 1 { turn.second += 1 }
    turns[topic] = turn
  }

  func feature(in recommendations: AlbumRecommendations, for topic: DiscoveryTopic) -> AlbumFeature? {
    let turn = turns[topic] ?? (first: 0, second: 0)
    return recommendations.feature(topic, turn: turn.first, secondTurn: turn.second)
  }
}

@MainActor struct DiscoverySections {
  let store: PlayerStore
  let browser: MusicBrowser
  let picks: DiscoveryPicks
  let recommendations: AlbumRecommendations
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  let show: ((DiscoveryAnchor) -> Void)?
  let origin: PlaybackOrigin?
  let topics: [DiscoveryTopic]
  let linkShelf: DiscoveryAnchor?
  var activeTopic: DiscoveryTopic? { topics.contains(picks.topic) ? picks.topic : topics.first }

  init(
    store: PlayerStore, browser: MusicBrowser, picks: DiscoveryPicks,
    recommendations: AlbumRecommendations, isCurrent: @escaping () -> Bool,
    open: @escaping (MusicItem, Namespace.ID?) -> Void, show: ((DiscoveryAnchor) -> Void)? = nil
  ) {
    self.store = store
    self.browser = browser
    self.picks = picks
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    let missing = picks.failedCovers.compactMap { store.cover($0, origin: origin) == nil ? $0.id : nil }
    let recommendations = recommendations.excludingFailedCovers(Set(missing))
    self.recommendations = recommendations
    self.isCurrent = isCurrent
    self.open = open
    self.show = show
    self.origin = origin
    let topics = DiscoveryTopic.allCases.filter { recommendations.feature($0) != nil }
    self.topics = topics
    let belowPair = browser.homeLayout.visible.drop(while: { $0 != .forYou }).dropFirst()
    linkShelf = show == nil || topics.isEmpty ? nil
      : belowPair.prefix(while: { $0.discoveryAnchor != nil }).compactMap(\.discoveryAnchor).first { anchor in
        switch anchor {
        case .top: false
        case .gems: !recommendations.shelfGems.isEmpty
        case .rediscover: !recommendations.shelfRediscover.isEmpty
        case .standalone: !recommendations.standalone.isEmpty
        }
      }
  }

  @ViewBuilder var hero: some View {
    DiscoveryHero(discovery: self).pagePadding().id(DiscoveryAnchor.top)
    DiscoveryContinuation(discovery: self)
  }

  var similar: some View { RelatedShelf(discovery: self) }

  @ViewBuilder var gems: some View {
    let albums = recommendations.shelfGems
    if !albums.isEmpty {
      shelf(.gems) {
        DiscoveryCovers(discovery: self, albums: show == nil ? albums : Array(albums.prefix(3)))
      }
    }
  }

  @ViewBuilder var rediscover: some View {
    let albums = recommendations.shelfRediscover
    if !albums.isEmpty {
      shelf(.rediscover) {
        ForEach(albums.prefix(show == nil ? 2 : 1)) { album in
          DiscoveryRecord(discovery: self, album: album)
        }
      }
    }
  }

  @ViewBuilder var standalone: some View {
    if !recommendations.standalone.isEmpty {
      let songs = recommendations.standalone.prefix(show == nil ? 8 : 3)
      shelf(.standalone) {
        VStack(spacing: 0) {
          ForEach(songs) { track in
            DiscoveryTrack(discovery: self, track: track)
          }
        }
        if show == nil, let record = songs.lazy.compactMap({ recommendations.fullAlbum(for: $0) }).first {
          Text("Full album")
            .font(AppType.control).padding(.top, AppSpacing.compact)
          DiscoveryRecord(discovery: self, album: record, related: true)
            .accessibilityIdentifier("standalone-album-" + record.id)
        }
      }
    }
  }

  private func shelf(_ anchor: DiscoveryAnchor, @ViewBuilder content: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      VStack(alignment: .leading, spacing: 0) {
        if let show {
          DiscoveryHeading {
            Button {
              if isCurrent() { show(anchor) }
            } label: {
              anchor.heading(home: anchor != linkShelf)
            }
            .buttonStyle(.plain).accessibilityLabel(anchor.title + ", For You")
            .accessibilityIdentifier("home-" + anchor.rawValue)
            if anchor == linkShelf { DiscoveryLink(discovery: self) }
          }
        } else {
          anchor.heading(home: false)
        }
        anchor.subtitle
      }
      content()
    }
    .pagePadding().id(anchor)
  }
}

private struct DiscoveryHeading<Content: View>: View {
  @Environment(\.dynamicTypeSize) private var type
  @ViewBuilder let content: () -> Content

  var body: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    layout { content() }
  }
}

private struct DiscoveryContinuation: View {
  let discovery: DiscoverySections

  var body: some View {
    if let boundary = discovery.store.albumBoundary(origin: discovery.origin, recommendations: discovery.recommendations) {
      NextAlbumCard(
        store: discovery.store, boundary: boundary, recommendations: discovery.recommendations,
        isCurrent: discovery.isCurrent, open: discovery.open)
    }
  }
}

private struct RelatedShelf: View {
  let discovery: DiscoverySections
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let options = discovery.recommendations.moreLike
    let picks = discovery.picks
    if let selected = picks.related(in: options) {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        let title = "More like " + selected.seed.title
        if options.count > 1 || selected.canRotate {
          Menu {
            if selected.canRotate {
              Button("Refresh suggestions", systemImage: "arrow.clockwise") {
                guard discovery.isCurrent() else { return }
                withAnimation(reduced ? nil : AppMotion.feedback) { picks.refreshRelated(in: options) }
              }
            }
            if options.count > 1 {
              Picker("Based on", selection: Binding(get: { selected.id }, set: { id in
                guard discovery.isCurrent() else { return }
                withAnimation(reduced ? nil : AppMotion.feedback) { picks.chooseSeed(id) }
              })) {
                ForEach(options) { option in
                  Text(option.seed.title + " · " + option.seed.artist).tag(option.id)
                }
              }.pickerStyle(.inline)
            }
          } label: {
            HStack(spacing: AppSpacing.compact) {
              ShelfTitle(title: title, showsChevron: false)
              Image(systemName: "chevron.down").font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
            }.contentShape(.rect)
          }
          .buttonStyle(.plain).accessibilityLabel(title)
          .accessibilityHint("Change recommendations")
          .accessibilityIdentifier("related-options")
        } else {
          ShelfTitle(title: title, showsChevron: false)
        }
        DiscoveryCovers(discovery: discovery, albums: selected.page(picks.relatedTurn))
      }.pagePadding()
    }
  }
}

struct DiscoveryShelfSkeleton: View {
  let anchor: DiscoveryAnchor
  var home = true
  var body: some View {
    if anchor == .top {
      DiscoveryHeroSkeleton()
    } else {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        VStack(alignment: .leading, spacing: 0) {
          anchor.heading(home: home)
          anchor.subtitle
        }
        switch anchor {
        case .gems:
          DiscoveryGrid(total: 3) {
            ForEach(0..<3) { _ in AlbumCardSkeleton() }
          }
        case .rediscover:
          Skeleton(radius: AppRadius.panel).frame(height: AppSize.trackCover + AppSpacing.block + 2 * AppSpacing.group)
        case .standalone:
          CatalogLoadingRows(rows: 3, spacing: 0)
        case .top:
          EmptyView()
        }
      }
      .pagePadding().allowsHitTesting(false)
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading " + anchor.title)
    }
  }
}

struct DiscoveryGrid<Content: View>: View {
  let total: Int
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let count = type.isAccessibilitySize ? 1 : min(total, type >= .xxLarge ? 2 : 3)
    let column = GridItem(.flexible(), spacing: AppSpacing.group, alignment: .topLeading)
    LazyVGrid(columns: Array(repeating: column, count: max(1, count)), spacing: AppSpacing.block, content: content)
  }
}

struct DiscoveryCovers: View {
  let discovery: DiscoverySections
  let albums: [MusicItem]
  @Namespace private var artwork

  var body: some View {
    DiscoveryGrid(total: albums.count) {
      ForEach(albums) { album in
        AlbumCard(
          store: discovery.store, album: album, browser: discovery.browser, artwork: artwork,
          open: discovery.open, isCurrent: discovery.isCurrent, source: .recommendation)
      }
    }
  }
}

func discoveryCaption(_ album: MusicItem) -> String {
  guard album.duration >= 60, let minutes = Int(exactly: (album.duration / 60).rounded())
  else { return album.artist }
  return [album.artist, "\(minutes) min"].filter { !$0.isEmpty }.joined(separator: " · ")
}

private struct DiscoveryRecord: View {
  let discovery: DiscoverySections
  let album: MusicItem
  var related = false
  @Namespace private var artwork

  var body: some View {
    let date = related ? nil : discovery.recommendations.lastPlayed(for: album)
    HStack(spacing: AppSpacing.compact) {
      Button {
        if discovery.isCurrent() { discovery.open(album, artwork) }
      } label: {
        HStack(spacing: AppSpacing.group) {
          CatalogCover(store: discovery.store, item: album, origin: discovery.origin, cornerRadius: AppRadius.tile)
            .frame(width: AppSize.trackCover + AppSpacing.block)
            .matchedTransitionSource(id: album.id, in: artwork)
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            MusicIdentityLabel(title: album.title, subtitle: related ? discoveryCaption(album) : album.artist,
              context: .album(album.id))
            if let date {
              Text("Last played \(date.formatted(.dateTime.day().month().year()))")
                .font(AppType.secondary).foregroundStyle(AppColor.supporting)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
      }
      .buttonStyle(.plain).accessibilityLabel("Explore album " + album.title)
      .accessibilityValue(album.artist + (date.map { ", last played " + $0.formatted(date: .long, time: .omitted) } ?? ""))
      .albumMenu(album, store: discovery.store, browser: discovery.browser, origin: discovery.origin,
        action: .init(isCurrent: discovery.isCurrent))
      AlbumPlaybackControl(
        store: discovery.store, album: album, origin: discovery.origin, action: .init(isCurrent: discovery.isCurrent))
    }
    .padding(AppSpacing.group)
    .themePanel()
  }
}

private struct DiscoveryTrack: View {
  let discovery: DiscoverySections
  let track: MusicItem
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let selection = discovery.store.playbackSelection([track], library: discovery.browser.authorizedLibrary)
    let album = discovery.recommendations.album(for: track)
    HStack(spacing: AppSpacing.group) {
      let identity = HStack(spacing: AppSpacing.group) {
        CatalogCover(store: discovery.store, item: track, origin: selection?.origin)
          .catalogRowArtwork(.songs)
        MusicIdentityLabel(title: track.title, subtitle: track.artist, context: .track(track.id))
      }
      .frame(minHeight: CatalogItemMetrics(category: .songs, typeSize: typeSize).rowHeight).contentShape(.rect)
      let song = CatalogSong(
        store: discovery.store, track: track, selection: selection, action: .init(isCurrent: discovery.isCurrent),
        open: { discovery.open($0, nil) }, find: nil)
      Group {
        if let album {
          Button { if discovery.isCurrent() { discovery.open(album, nil) } } label: { identity }
            .buttonStyle(MusicButtonStyle())
            .accessibilityHint("Open " + album.title)
        } else {
          identity.accessibilityElement(children: .combine)
        }
      }
      .accessibilityLabel(track.title + " by " + track.artist)
      .accessibilityIdentifier("standalone-song-" + track.id)
      .contextMenu { CatalogSongMenu(song: song) }
      .accessibilityActions { CatalogSongMenu(song: song) }
      DiscoveryPlayControl(store: discovery.store, selection: selection, title: track.title, isCurrent: discovery.isCurrent)
        .accessibilityIdentifier("standalone-play-" + track.id)
    }
  }
}

struct DiscoveryPlayControl: View {
  let store: PlayerStore
  let selection: PlaybackSelection?
  let title: String
  let isCurrent: () -> Bool
  var prominent = false

  var body: some View {
    let current = selection.map { store.selectionIsCurrent($0) } == true
    let playing = current && store.outputRequested
    let action = playing ? "Pause" : current ? "Resume" : "Play"
    Button {
      guard isCurrent(), let selection, !store.outputBusy, store.selectionIsCurrent(selection) == current else { return }
      store.toggleSelection(selection)
    } label: {
      MusicTransportSymbol(name: playing ? "pause.fill" : "play.fill", size: AppSymbol.inlineSize)
        .foregroundStyle(prominent ? AppColor.onTint : AppColor.tint)
        .frame(width: AppSize.target, height: AppSize.target)
        .background(prominent ? AppColor.tint : Color.clear, in: .circle)
        .contentShape(.rect)
    }
    .buttonStyle(.plain).disabled(selection == nil || store.outputBusy)
    .accessibilityLabel(action + " " + title)
  }
}
