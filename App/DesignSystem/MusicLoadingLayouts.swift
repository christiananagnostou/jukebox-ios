import SwiftUI

#if DEBUG
  #Preview("Loading status — one accessible row") {
    VStack {
      MusicSkeleton.status("Searching subfolders")
      MusicSkeleton.status("Checking destination")
    }.musicPagePadding()
  }
#endif

struct MusicSkeleton: View {
  var radius: CGFloat = 4
  var body: some View {
    RoundedRectangle(cornerRadius: radius).fill(MusicUI.placeholder)
      .accessibilityHidden(true)
  }

  static func status(_ label: LocalizedStringKey) -> some View {
    VStack { MusicSkeleton().frame(height: MusicUI.target) }
      .accessibilityElement(children: .ignore).accessibilityLabel(label)
  }
}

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
      .frame(width: 44, height: 44, alignment: onArtwork ? .bottomTrailing : .center)
      .contentShape(.rect)
      .accessibilityHidden(true)
  }
}

struct RecentAlbumTileLabel<Artwork: View>: View {
  let title: String
  var placeholder = false
  @ViewBuilder let artwork: () -> Artwork
  @ScaledMetric(relativeTo: .subheadline) private var edge: CGFloat = 46
  var body: some View {
    HStack(spacing: 9) {
      artwork().frame(width: edge, height: edge).clipped().accessibilityHidden(true)
      if placeholder {
        MusicSkeleton().frame(maxWidth: 72).frame(height: 10)
      } else {
        Text(title).font(.footnote.weight(.medium)).foregroundStyle(.primary)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(.trailing, 7)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.primary.opacity(0.075))
    .clipShape(.rect(cornerRadius: 6))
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
    ZStack(alignment: .leading) {
      if count > 2 { sleeve(2, edge: 70).padding(.leading, 49).offset(x: spread) }
      if count > 1 { sleeve(1, edge: 82).padding(.leading, 24).offset(x: spread / 2) }
      sleeve(0, edge: 94)
    }
    .animation(reduced ? nil : AppMotion.feedback, value: pressed)
    .frame(width: 119, height: 94, alignment: .leading).accessibilityHidden(true)
  }

  private func sleeve(_ index: Int, edge: CGFloat) -> some View {
    cover(index).frame(width: edge, height: edge).clipShape(.rect(cornerRadius: 6))
      .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)) }
  }
}

struct PlaylistSongLayout<Cover: View, Identity: View, Duration: View>: View {
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let identity: () -> Identity
  @ViewBuilder let duration: () -> Duration
  var body: some View {
    HStack(spacing: 12) {
      cover().frame(width: 44, height: 44)
      identity().frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
      Spacer(minLength: 4)
      duration().fixedSize(horizontal: true, vertical: false)
    }.frame(minHeight: 60).contentShape(.rect)
  }
}

struct PlaylistSongSkeleton: View {
  var body: some View {
    PlaylistSongLayout {
      MusicSkeleton(radius: 6)
    } identity: {
      VStack(alignment: .leading, spacing: 5) {
        MusicSkeleton().frame(maxWidth: 126).frame(height: 11)
        MusicSkeleton().frame(maxWidth: 80).frame(height: 8)
      }
    } duration: {
      MusicSkeleton().frame(width: 28, height: 8)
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

struct MusicLoadingText: View {
  let label: LocalizedStringKey
  var lines = 3
  @ScaledMetric(relativeTo: .body) private var height = 11
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      ForEach(0..<lines, id: \.self) { index in
        MusicSkeleton().frame(height: height)
          .padding(.trailing, index == lines - 1 ? 82 : 14)
      }
    }.padding(.vertical, 8)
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
        VStack(alignment: .leading, spacing: 28) {
          ForEach(layout.visible.prefix(4)) { section in
            VStack(alignment: .leading, spacing: 9) {
              HomeShelfHeading(section: section, loading: true, enabled: false, action: {})
                .redacted(reason: .placeholder)
              HomeShelfSkeleton(section: section, recentCount: recentCount)
            }
          }
        }.padding(.top, 12)
      }
      .scrollDisabled(true)
      .background(MusicUI.canvas)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          MusicSkeleton(radius: 12).frame(width: 76, height: 24)
        }.sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
          HStack(spacing: 32) {
            ForEach(0..<3) { _ in MusicSkeleton(radius: 11).frame(width: 22, height: 22) }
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
    VStack(alignment: .leading, spacing: 16) {
      MusicLoadingRows(label: "Loading songs")
      MusicLoadingText(label: "Loading details")
    }.musicPagePadding()
  }
#endif
