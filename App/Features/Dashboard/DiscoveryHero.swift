import SwiftUI

#if DEBUG
  #Preview("Album discovery — loading and controls") {
    VStack(spacing: AppSpacing.section) {
      DiscoveryHeroSkeleton(home: true)
      DiscoveryShelfSkeleton(anchor: .gems)
      DiscoveryShelfSkeleton(anchor: .standalone)
    }
  }
#endif

struct DiscoveryHero: View {
  let discovery: DiscoverySections
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var touched = false

  var body: some View {
    let recommendations = discovery.recommendations
    let topics = DiscoveryTopic.allCases.filter { recommendations.feature($0) != nil }
    if let first = topics.first {
      let active = topics.contains(discovery.picks.topic) ? discovery.picks.topic : first
      let selection = Binding<DiscoveryTopic?>(
        get: { active },
        set: { topic in
          guard let topic, topic != discovery.picks.topic, discovery.isCurrent() else { return }
          discovery.picks.topic = topic
        })
      VStack(spacing: AppSpacing.detail) {
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 0) {
            ForEach(topics) { topic in
              if let feature = discovery.picks.feature(in: recommendations, for: topic) {
                DiscoveryFeatureCard(discovery: discovery, topic: topic, feature: feature)
                  .containerRelativeFrame(.horizontal)
                  .accessibilityHidden(topic != active)
                  .id(topic)
              }
            }
          }
          .scrollTargetLayout()
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(.paging).scrollIndicators(.hidden)
        .scrollPosition(id: selection, anchor: .center)
        if topics.count > 1 {
          TopicGrid(count: topics.count) {
            ForEach(topics) { topic in
              Button {
                guard topic != active, discovery.isCurrent() else { return }
                touched.toggle()
                withAnimation(reduced ? nil : AppMotion.reveal) { selection.wrappedValue = topic }
              } label: {
                Text(recommendations.label(for: topic))
                  .font(AppType.notice.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.9)
                  .foregroundStyle(topic == active ? Color.primary : AppColor.supporting)
                  .frame(maxWidth: .infinity, minHeight: AppSize.target - AppSpacing.group)
                  .background(topic == active ? AppColor.panel : Color.clear, in: .capsule)
                  .frame(minHeight: AppSize.target).contentShape(.rect)
              }
              .buttonStyle(.plain).accessibilityAddTraits(topic == active ? .isSelected : [])
              .accessibilityIdentifier("discovery-topic-" + topic.rawValue)
            }
          }
          .selectionHaptic(trigger: touched)
        }
      }
    } else if let show = discovery.show {
      Button {
        if discovery.isCurrent() { show(.top) }
      } label: {
        HStack(spacing: AppSpacing.group) {
          MixArtwork().frame(width: AppSize.sheetTarget)
          MusicIdentityLabel(title: "For You", subtitle: "Daily mix and discovery")
          Image(systemName: "chevron.forward").font(AppType.secondary)
        }
        .padding(AppSpacing.group).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
      }
      .buttonStyle(.plain).accessibilityLabel("For you").accessibilityIdentifier("music-discovery")
    }
  }
}

private struct TopicGrid<Content: View>: View {
  let count: Int
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let columns = type.isAccessibilitySize ? 1 : type >= .xxLarge ? 2 : count
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AppSpacing.detail), count: columns),
      spacing: 0, content: content)
  }
}

private struct BannerIntro<Artwork: View>: View {
  let title: String
  let caption: String
  @ViewBuilder let artwork: () -> Artwork
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let stack = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) :
      AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    stack {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        HStack(spacing: AppSpacing.detail) {
          Text("For You")
          Image(systemName: "chevron.forward").font(AppType.support)
        }.font(AppType.primary.weight(.semibold))
        Text(title).font(.title2.bold()).lineLimit(type.isAccessibilitySize ? nil : 1)
          .minimumScaleFactor(0.85).padding(.top, AppSpacing.compact)
        Text(caption).font(AppType.notice).foregroundStyle(.white.opacity(0.87))
          .lineLimit(type.isAccessibilitySize ? nil : 1)
        if !type.isAccessibilitySize { Spacer(minLength: AppSize.target + AppSpacing.compact) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .multilineTextAlignment(.leading)
      artwork().frame(maxWidth: AppSize.musicShelfItem, minHeight: AppSize.musicShelfItem - AppSpacing.compact)
    }
    .contentShape(.rect)
  }
}

private struct DiscoveryFeatureCard: View {
  let discovery: DiscoverySections
  let topic: DiscoveryTopic
  let feature: AlbumFeature
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @State private var explaining = false
  @State private var devices = false

  var body: some View {
    Group {
      if let show = discovery.show {
        banner(show)
      } else {
        detail
      }
    }
    .padding(AppSpacing.block)
    .frame(maxWidth: .infinity, alignment: .leading)
    .environment(\.colorScheme, .dark)
    .background { colors }
    .clipShape(.rect(cornerRadius: AppRadius.feature))
    .sheet(isPresented: $explaining) {
      MusicInformationSheet(title: "Why these picks?", closeID: "discovery-why-close") {
        Text(feature.reason)
        if discovery.recommendations.canShuffle(topic) {
          Text("New picks won’t change what’s playing or replace your queue.")
            .font(AppType.primary).foregroundStyle(.secondary)
        }
        if let desktop = discovery.store.desktop {
          Button {
            if discovery.isCurrent() { devices = true }
          } label: {
            HStack(spacing: AppSpacing.group) {
              Image(systemName: "laptopcomputer.and.iphone")
              VStack(alignment: .leading, spacing: AppSpacing.detail) {
                Text("Playback devices").font(AppType.control)
                Text("Synced plays can help pick music from this library.")
                  .font(AppType.notice).foregroundStyle(.secondary).multilineTextAlignment(.leading)
              }
              Spacer(minLength: 0)
              Image(systemName: "chevron.forward").font(AppType.secondary)
            }
            .padding(AppSpacing.group).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
          }
          .buttonStyle(.plain).accessibilityIdentifier("discovery-devices")
          .sheet(isPresented: $devices) {
            DesktopConnectionView(desktop: desktop, store: discovery.store, context: .listening)
          }
        }
      }.presentationDetents([.medium, .large])
    }
  }

  private var colors: some View {
    let tones = feature.albums.compactMap { discovery.store.coverTone($0, origin: discovery.origin) }
      .map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
    let primary = tones.first?.mix(with: topic.tint, by: 0.46) ?? topic.tint
    let light = topic == .time ? Color(red: 0.88, green: 0.54, blue: 0.32) : topic.tint
    let glow = tones.last?.mix(with: light, by: 0.57) ?? light
    let subdued = contrast == .increased || opaque
    return LinearGradient(
      colors: [glow.mix(with: .black, by: 0.76), glow.mix(with: .black, by: 0.52),
        glow.mix(with: .black, by: subdued || discovery.show == nil ? 0.54 : 0.10)],
      startPoint: .leading, endPoint: .bottomTrailing)
      .overlay {
        EllipticalGradient(colors: [primary, .clear], center: .topTrailing, endRadiusFraction: 0.88)
          .opacity(subdued ? 0.28 : discovery.show == nil ? 0.55 : 0.95)
      }
      .animation(reduced ? nil : AppMotion.reveal, value: tones)
  }

  private func banner(_ show: @escaping (DiscoveryAnchor) -> Void) -> some View {
    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) :
      AnyLayout(ZStackLayout(alignment: .bottomLeading))
    return layout {
      Button {
        if discovery.isCurrent() { show(.top) }
      } label: {
        BannerIntro(title: feature.title, caption: feature.caption) {
          FeatureArtwork(discovery: discovery, feature: feature)
        }
      }
      .buttonStyle(.plain).accessibilityLabel("For you")
      .accessibilityValue(feature.title + ", " + feature.caption)
      .accessibilityIdentifier("music-discovery")
      primaryAction
    }
  }

  private var detail: some View {
    VStack(alignment: .leading, spacing: AppSpacing.group) {
      HStack(spacing: AppSpacing.compact) {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(feature.artist == nil ? "Double feature" : "Artist spotlight")
            .textCase(.uppercase).font(AppType.secondary.bold()).foregroundStyle(AppColor.supporting)
          Text(feature.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        }
        Spacer(minLength: 0)
        Button { explaining = true } label: {
          Image(systemName: "info.circle").font(.title3)
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityLabel("Why these picks?")
        .accessibilityIdentifier("discovery-why")
      }
      Text(feature.subtitle).font(AppType.primary).foregroundStyle(AppColor.supporting)
      DiscoveryCovers(discovery: discovery, albums: feature.albums, featured: true)
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppSpacing.compact) { controls }.fixedSize(horizontal: true, vertical: false)
        VStack(alignment: .leading, spacing: AppSpacing.compact) { controls }
      }
    }
  }

  @ViewBuilder private var controls: some View {
    primaryAction
    if discovery.recommendations.canShuffle(topic) {
      Button {
        guard discovery.isCurrent() else { return }
        withAnimation(reduced ? nil : AppMotion.feedback) { discovery.picks.shuffle(topic) }
      } label: {
        Label(feature.artist == nil ? "New pair" : "Next artist", systemImage: "arrow.triangle.2.circlepath")
          .font(AppType.control).padding(.horizontal, AppSpacing.group).frame(minHeight: AppSize.target)
          .background(.black.opacity(0.22), in: .capsule)
          .overlay { Capsule().strokeBorder(.white.opacity(0.28)) }
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier(feature.artist == nil ? "discovery-new-pair" : "discovery-next-artist")
    }
  }

  @ViewBuilder private var primaryAction: some View {
    if let artist = feature.artist {
      Button {
        if discovery.isCurrent() { discovery.open(artist, nil) }
      } label: {
        Label("View artist", systemImage: "person.fill").featureAction()
      }
      .buttonStyle(.plain).accessibilityIdentifier("discovery-view-artist")
    } else {
      let origin = discovery.origin
      let state = discovery.store.albumPairState(feature.albums, origin: origin)
      let name = state == .playing ? "Pause" : state == .paused ? "Resume" : state == .loading ? "Loading" : "Play both"
      Button {
        if discovery.isCurrent() { discovery.store.toggleAlbumPair(feature.albums, origin: origin) }
      } label: {
        HStack(spacing: AppSpacing.compact) {
          MusicTransportSymbol(name: state == .playing ? "pause.fill" : state == .loading ? "ellipsis" : "play.fill",
            size: AppSpacing.group)
          ZStack {
            Text("Play both").hidden().accessibilityHidden(true)
            Text(name).textSwap(name)
          }
        }.featureAction()
      }
      .buttonStyle(.plain).disabled(origin == nil || state == .loading || discovery.store.outputBusy)
      .accessibilityLabel(name).accessibilityIdentifier("discovery-play-both")
    }
  }
}

private extension View {
  func featureAction() -> some View {
    font(AppType.control.weight(.semibold)).padding(.horizontal, AppSpacing.block)
      .frame(minHeight: AppSize.target).foregroundStyle(.black).background(.white, in: .capsule)
  }
}

private extension DiscoveryTopic {
  var tint: Color {
    switch self {
    case .time: Color(red: 0.34, green: 0.49, blue: 0.72)
    case .artist: Color(red: 0.68, green: 0.38, blue: 0.52)
    case .focus: Color(red: 0.17, green: 0.55, blue: 0.54)
    case .move: Color(red: 0.88, green: 0.44, blue: 0.24)
    }
  }
}

private struct FeatureArtwork: View {
  let discovery: DiscoverySections
  let feature: AlbumFeature
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    GeometryReader { proxy in
      let size = min(proxy.size.width * 0.69, proxy.size.height * 0.76)
      let sign: CGFloat = direction == .leftToRight ? 1 : -1
      ZStack {
        if feature.artist != nil {
          Circle().fill(AngularGradient(colors: [.black, .gray, .black, .gray, .black], center: .center))
            .overlay { Circle().fill(.black.opacity(0.72)) }
            .overlay { Circle().fill(Color(red: 0.82, green: 0.2, blue: 0.21)).scaleEffect(0.35) }
            .frame(width: size, height: size)
            .offset(x: size * 0.22 * sign)
        } else if let second = feature.albums.dropFirst().first {
          cover(second, size).rotationEffect(.degrees(11 * Double(sign)))
            .offset(x: size * 0.20 * sign, y: -size * 0.11)
        }
        if let first = feature.albums.first {
          cover(first, size).rotationEffect(.degrees(-8 * Double(sign)))
            .offset(x: -size * 0.16 * sign, y: feature.artist == nil ? size * 0.10 : 0)
        }
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .accessibilityHidden(true)
  }

  private func cover(_ album: MusicItem, _ size: CGFloat) -> some View {
    CatalogCover(store: discovery.store, item: album, origin: discovery.origin, cornerRadius: AppRadius.tile)
      .frame(width: size, height: size)
      .shadow(color: .black.opacity(0.30), radius: AppSpacing.compact, y: AppSpacing.detail)
  }
}

struct DiscoveryHeroSkeleton: View {
  let home: Bool
  @Environment(\.dynamicTypeSize) private var type
  var body: some View {
    VStack(spacing: AppSpacing.detail) {
      if home {
        VStack(alignment: .leading) {
          BannerIntro(title: "For You", caption: "Two albums") { Color.clear }
          if type.isAccessibilitySize { Text("Play both").featureAction() }
        }
        .padding(AppSpacing.block).hidden().overlay { Skeleton(radius: AppRadius.feature) }
      } else {
        VStack(alignment: .leading, spacing: AppSpacing.group) {
          LoadingText(label: "Loading recommendations", lines: 4)
          DiscoveryGrid(total: 2) {
            AlbumCardSkeleton()
            AlbumCardSkeleton()
          }
          HStack(spacing: AppSpacing.compact) {
            Skeleton(radius: AppSize.target / 2)
            Skeleton(radius: AppSize.target / 2)
          }.frame(height: AppSize.target)
        }
        .padding(AppSpacing.block).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
      }
      TopicGrid(count: DiscoveryTopic.allCases.count) {
        ForEach(DiscoveryTopic.allCases) { _ in
          Skeleton(radius: AppSpacing.block).frame(height: AppSize.target - AppSpacing.group)
            .frame(height: AppSize.target)
        }
      }
    }
    .pagePadding().allowsHitTesting(false)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading recommendations")
  }
}
