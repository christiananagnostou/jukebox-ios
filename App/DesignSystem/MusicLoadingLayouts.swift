import SwiftUI

struct MusicSkeleton: View {
  var radius: CGFloat = 4
  var body: some View {
    RoundedRectangle(cornerRadius: radius).fill(.primary.opacity(0.105))
      .accessibilityHidden(true)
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
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
          .lineLimit(2)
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

struct CollectionSleeves<Cover: View>: View {
  let count: Int
  @ViewBuilder let cover: (Int) -> Cover

  var body: some View {
    ZStack(alignment: .leading) {
      if count > 2 { sleeve(2, edge: 70).padding(.leading, 49) }
      if count > 1 { sleeve(1, edge: 82).padding(.leading, 24) }
      sleeve(0, edge: 94)
    }.frame(width: 119, height: 94, alignment: .leading).accessibilityHidden(true)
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
