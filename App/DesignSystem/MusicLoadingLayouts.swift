import SwiftUI

struct ArtworkPlayGlyph: View {
  var preparing = false
  var onArtwork = false
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let solid = reduceTransparency || contrast == .increased
    Image(systemName: preparing ? "ellipsis" : "play.fill")
      .symbolSwap(preparing)
      .font(.system(size: 12, weight: .semibold))
      .foregroundStyle(.white)
      .frame(width: 28, height: 28)
      .background(.black.opacity(solid ? 1 : 0.72), in: .circle)
      .overlay { Circle().strokeBorder(.white.opacity(solid ? 0.65 : 0.24), lineWidth: 1) }
      .padding(onArtwork ? [.bottom, .trailing] : [], 5)
      .frame(width: AppSize.target, height: AppSize.target, alignment: onArtwork ? .bottomTrailing : .center)
      .contentShape(.rect)
      .accessibilityHidden(true)
  }
}

struct RecentAlbumTileLabel<Artwork: View>: View {
  let title: String
  var placeholder = false
  @ViewBuilder let artwork: () -> Artwork
  @ScaledMetric(relativeTo: .subheadline) private var edge = AppSize.recentAlbumCover
  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      artwork().frame(width: edge, height: edge).clipped().accessibilityHidden(true)
      if placeholder {
        Skeleton().frame(maxWidth: 72).frame(height: 10)
      } else {
        Text(title).font(.footnote.weight(.medium)).foregroundStyle(.primary)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.trailing, AppSpacing.compact)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.primary.opacity(0.075))
    .clipShape(.rect(cornerRadius: AppRadius.artwork))
    .contentShape(.rect)
  }
}

extension EnvironmentValues {
  @Entry var homeTilePressed = false
}

struct CollectionSleeves<Cover: View>: View {
  let count: Int
  @ViewBuilder let cover: (Int) -> Cover
  @Environment(\.homeTilePressed) private var pressed
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    let spread: CGFloat = pressed && !reduced ? (direction == .rightToLeft ? -3 : 3) : 0
    let reveal: CGFloat = 15
    let front = AppSize.musicShelfItem - 2 * reveal
    ZStack(alignment: .leading) {
      ForEach((0..<max(1, min(count, 3))).reversed(), id: \.self) { index in
        let step = CGFloat(index)
        let edge = front - step * 14
        sleeve(index, edge: edge)
          .padding(.leading, front - edge + step * reveal)
          .offset(x: step * spread / 2)
      }
    }
    .animation(reduced ? nil : AppMotion.feedback, value: pressed)
    .frame(width: AppSize.musicShelfItem, height: front, alignment: .leading)
    .accessibilityHidden(true)
  }

  private func sleeve(_ index: Int, edge: CGFloat) -> some View {
    cover(index).frame(width: edge, height: edge).clipShape(.rect(cornerRadius: AppRadius.artwork))
      .overlay { RoundedRectangle(cornerRadius: AppRadius.artwork).strokeBorder(.primary.opacity(0.12)) }
  }
}

struct PlaylistSongLayout<Cover: View, Identity: View, Duration: View>: View {
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let identity: () -> Identity
  @ViewBuilder let duration: () -> Duration
  var body: some View {
    HStack(spacing: AppSpacing.group) {
      cover().frame(width: AppSize.trackCover, height: AppSize.trackCover)
      identity().frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
      Spacer(minLength: 4)
      duration().fixedSize(horizontal: true, vertical: false)
    }.frame(minHeight: 60).contentShape(.rect)
  }
}

struct PlaylistSongSkeleton: View {
  var body: some View {
    PlaylistSongLayout {
      Skeleton(radius: AppRadius.artwork)
    } identity: {
      MusicIdentityLabel(title: "A place to return", subtitle: "North Window", context: .inactive)
        .redacted(reason: .placeholder)
    } duration: {
      MusicDurationLabel(seconds: 180).redacted(reason: .placeholder)
    }.accessibilityHidden(true)
  }
}

struct MusicLoadingRows: View {
  let label: LocalizedStringKey
  var count = 3
  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<count, id: \.self) { _ in PlaylistSongSkeleton() }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(label))
    .allowsHitTesting(false)
  }
}

struct OpeningLibrary: View {
  var layout = HomeLayout()
  var recentCount = RecentAlbumPhase.homeLimit

  var body: some View {
    NavigationStack {
      ScrollView {
        HomeShelfStack {
          ForEach(layout.visible.prefix(4)) { section in
            if section == .forYou {
              DiscoveryLoading(home: true)
            } else if section == .standalone {
              DiscoveryShelfSkeleton(anchor: .standalone)
            } else if section == .listening {
              HomeListeningLabel().redacted(reason: .placeholder).pagePadding()
            } else {
              VStack(alignment: .leading, spacing: 0) {
                HomeShelfHeading(section: section, loading: true, enabled: false, action: {})
                  .redacted(reason: .placeholder)
                HomeShelfSkeleton(section: section, recentCount: recentCount)
              }
            }
          }
        }
      }
      .scrollDisabled(true)
      .background(AppColor.canvas)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Skeleton(radius: AppRadius.panel).frame(width: 76, height: 24)
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
          HStack(spacing: 32) {
            ForEach(0..<2) { _ in Skeleton(radius: 11).frame(width: 22, height: 22) }
          }
        }.sharedBackgroundVisibility(.hidden)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Opening your music")
      .accessibilityIdentifier("account-opening")
    }
  }
}

#if DEBUG
  #Preview("Song rows and metadata — loading") {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      MusicLoadingRows(label: "Loading songs")
      LoadingText(label: "Loading details")
    }.pagePadding()
  }
#endif
