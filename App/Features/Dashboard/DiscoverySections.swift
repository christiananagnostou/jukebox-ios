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

  @MainActor fileprivate func heading(home: Bool) -> some View {
    ShelfTitle(title: title, showsChevron: home, destination: "For You")
  }
}

@MainActor @Observable final class DiscoveryPicks {
  var topic = DiscoveryTopic.time
  var failedCovers = Set<MusicItem>()
  private var turns: [DiscoveryTopic: (first: Int, second: Int)] = [:]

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
  private let boundary: AlbumBoundary?
  private let gemAlbums: [MusicItem]
  private let pastAlbums: [MusicItem]
  private let relatedAlbums: [MusicItem]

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
    boundary = store.albumBoundary(origin: origin, recommendations: recommendations)
    var used = Set(DiscoveryTopic.allCases.flatMap {
      picks.feature(in: recommendations, for: $0)?.albums.map(\.id) ?? []
    })
    if let current = store.outputEntry?.track.albumID { used.insert(current) }
    if let next = boundary?.queued { used.insert(next.id) }
    gemAlbums = Self.records(recommendations.gems, count: show == nil ? 6 : 3, avoiding: used)
    pastAlbums = Self.records(recommendations.rediscover, count: show == nil ? 2 : 1, avoiding: used)
    used.formUnion(gemAlbums.map(\.id))
    used.formUnion(pastAlbums.map(\.id))
    relatedAlbums = show == nil ? Self.records(recommendations.similar, count: 3, avoiding: used) : []
  }

  private static func records(_ source: [MusicItem], count: Int, avoiding used: Set<String>) -> [MusicItem] {
    var fresh: [MusicItem] = []
    var fallback: [MusicItem] = []
    for album in source {
      if used.contains(album.id) { fallback.append(album) }
      else { fresh.append(album) }
      if fresh.count == count { return fresh }
    }
    return fresh + fallback.prefix(count - fresh.count)
  }

  @ViewBuilder var hero: some View {
    DiscoveryHero(discovery: self).pagePadding().id(DiscoveryAnchor.top)
    if let boundary {
      NextAlbumCard(store: store, boundary: boundary, recommendations: recommendations,
        isCurrent: isCurrent, open: open)
    }
  }

  @ViewBuilder var similar: some View {
    if let anchor = recommendations.anchor, !relatedAlbums.isEmpty {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        ShelfTitle(title: "More like " + anchor.title, showsChevron: false)
        DiscoveryCovers(discovery: self, albums: relatedAlbums)
      }.pagePadding()
    }
  }

  @ViewBuilder var gems: some View {
    if !gemAlbums.isEmpty {
      shelf(.gems) {
        DiscoveryCovers(discovery: self, albums: gemAlbums)
      }
    }
  }

  @ViewBuilder var rediscover: some View {
    if !pastAlbums.isEmpty {
      shelf(.rediscover) {
        ForEach(pastAlbums) { album in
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
      if let show {
        Button {
          if isCurrent() { show(anchor) }
        } label: {
          anchor.heading(home: true)
        }
        .buttonStyle(.plain).accessibilityLabel(anchor.title + ", For You")
        .accessibilityIdentifier("home-" + anchor.rawValue)
      } else {
        anchor.heading(home: false)
      }
      content()
    }
    .pagePadding().id(anchor)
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
        anchor.heading(home: home)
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
        HomeTile(
          title: album.title, subtitle: album.artist,
          actionLabel: "Explore album " + album.title,
          action: { if discovery.isCurrent() { discovery.open(album, artwork) } }
        ) {
          CatalogCover(store: discovery.store, item: album, origin: discovery.origin, cornerRadius: AppRadius.tile)
            .matchedTransitionSource(id: album.id, in: artwork) {
              $0.clipShape(.rect(cornerRadius: AppRadius.tile))
            }
        }
        .accessibilityIdentifier("recommended-album-" + album.id)
        .albumMenu(album, store: discovery.store, browser: discovery.browser, origin: discovery.origin,
          action: .init(isCurrent: discovery.isCurrent))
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
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting)
      }
      .padding(AppSpacing.group)
      .themePanel().contentShape(.rect)
    }
    .buttonStyle(.plain).accessibilityLabel("Explore album " + album.title)
    .accessibilityValue(album.artist + (date.map { ", last played " + $0.formatted(date: .long, time: .omitted) } ?? ""))
    .albumMenu(album, store: discovery.store, browser: discovery.browser, origin: discovery.origin,
      action: .init(isCurrent: discovery.isCurrent))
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
      Button {
        if discovery.isCurrent(), let selection { discovery.store.playSelection(selection) }
      } label: {
        MusicTransportSymbol(name: "play.fill", size: AppSymbol.inlineSize)
          .foregroundStyle(AppColor.tint)
          .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
      }
      .buttonStyle(.plain).disabled(selection == nil).accessibilityLabel("Play " + track.title)
      .accessibilityIdentifier("standalone-play-" + track.id)
    }
  }
}
