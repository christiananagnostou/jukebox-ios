import SwiftUI

#if DEBUG
  #Preview("Album play buttons — list and covers in Nord") {
    HStack {
      ArtworkPlayGlyph()
      ArtworkPlayGlyph(playing: true)
      ForEach([Color.white, .black], id: \.self) { color in
        color.frame(width: AppSize.thumbnail, height: AppSize.thumbnail)
          .overlay(alignment: .bottomTrailing) { ArtworkPlayGlyph(onArtwork: true) }
      }
    }
    .padding().themeCanvas()
    .environment(\.appTheme, ThemeChoice(preset: .nord))
    .preferredColorScheme(.dark)
  }
#endif

struct ArtworkPlayGlyph: View {
  var preparing = false
  var playing = false
  var onArtwork = false
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let solid = reduceTransparency || contrast == .increased
    let ink = onArtwork ? AppColor.onTint : AppColor.tint
    let symbol = preparing ? "ellipsis" : playing ? "pause.fill" : "play.fill"
    Image(systemName: symbol)
      .symbolSwap(symbol)
      .font(AppSymbol.badge)
      .foregroundStyle(ink)
      .frame(width: AppSize.badge, height: AppSize.badge)
      .background(onArtwork ? AppColor.tint : AppColor.panel, in: .circle)
      .overlay { Circle().strokeBorder(ink.opacity(solid ? 0.65 : 0.24), lineWidth: 1) }
      .padding(onArtwork ? [.bottom, .trailing] : [], AppSpacing.inset)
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
        Skeleton().frame(maxWidth: AppSize.captionPlaceholder.width).frame(height: AppSize.captionPlaceholder.height)
      } else {
        Text(title).font(AppType.notice).foregroundStyle(AppColor.foreground)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.trailing, AppSpacing.compact)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(AppColor.subdued)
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
      .overlay { RoundedRectangle(cornerRadius: AppRadius.artwork).strokeBorder(AppColor.selected) }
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
    }.frame(minHeight: AppSize.mediaRow).contentShape(.rect)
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
    .loadingPlaceholder(label)
  }
}

struct OpeningLibrary: View {
  var mode = MediaMode.music
  var layout = HomeLayout()
  var recentCount = RecentAlbumPhase.homeLimit

  var body: some View {
    NavigationStack {
      Group {
        if case .collection(let section) = mode {
          MediaPlaceholders(section: section, page: .home, layout: .grid)
        } else {
          ScrollView {
            HomeShelfStack {
              ForEach(layout.reserved(recentCount: recentCount).prefix(4)) { section in
                if let anchor = section.discoveryAnchor {
                  DiscoveryLoading(home: anchor)
                } else if section == .listening {
                  HomeListeningLabel().redacted(reason: .placeholder).pagePadding()
                } else {
                  VStack(alignment: .leading, spacing: 0) {
                    MusicShelfHeading(section: section, loading: true, enabled: false, action: {})
                      .redacted(reason: .placeholder)
                    HomeShelfSkeleton(section: section, recentCount: recentCount)
                  }
                }
              }
            }
          }
          .scrollDisabled(true)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .themeCanvas()
      .pageHeader()
      .toolbar {
        BrowseIdentity(title: mode.title) { PageActionLabel.settings }
        PageIconItem(placement: .topBarTrailing) {
          switch mode {
          case .music: PageActionLabel.downloads
          case .collection(.photos): PageActionLabel.addPhotos
          case .collection(.books): PageActionLabel.downloads
          case .collection(.movies): EmptyView()
          }
        }
        PageIconItem(placement: .topBarTrailing) { PageActionLabel.customize }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(mode == .music ? "Opening your music" : "Opening your library")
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
