import SwiftUI

struct MovieResumeCard: View {
  let item: LibraryMedia
  let active: Bool
  let space: MediaSpace
  let artwork: MediaArtwork
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.dynamicTypeSize) private var type
  @State private var displayed: (key: PictureKey, picture: MediaArtwork.MoviePicture)?

  private struct PictureKey: Equatable {
    let slot: MediaArtwork.Slot
    let stills: [MovieStill]?
  }

  static func height(_ type: DynamicTypeSize) -> CGFloat {
    if type.isAccessibilitySize { return type >= .accessibility3 ? 346 : 254 }
    return type >= .xxLarge ? 193 : 178
  }

  var body: some View {
    let key = PictureKey(slot: artwork.slot(for: item), stills: item.movieStills)
    let picture = displayed?.key == key ? displayed?.picture : artwork.cachedMoviePicture(item)
    let point = MediaResumePoint(space.localPlace(for: item)?.position ?? item.resume, duration: item.duration)
    ZStack(alignment: .bottomTrailing) {
      MediaItemButton(item: item, space: space, source: space.library, open: open) {
        MovieResumeFace(item: item, point: point, picture: picture)
      }
      Button { resume(item) } label: {
        Image(systemName: "play.fill").font(AppSymbol.primaryAction)
          .foregroundStyle(AppColor.scrim)
          .frame(width: AppSize.target, height: AppSize.target)
          .background(AppColor.onArtwork, in: .circle)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Resume " + item.title)
      .accessibilityValue(musicClockText(point.seconds))
      .accessibilityIdentifier("movie-resume-" + item.id)
      .padding(.trailing, AppSpacing.block)
      .padding(.bottom, AppSpacing.roomy)
    }
    .task(id: active ? key : nil) {
      guard active, displayed?.key != key else { return }
      if let result = try? await artwork.moviePicture(item), !Task.isCancelled {
        displayed = (key, result)
      }
    }
    .onDisappear { displayed = nil }
  }
}

struct MovieResumeFace: View {
  let item: LibraryMedia
  let point: MediaResumePoint
  let picture: MediaArtwork.MoviePicture?
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .title2) private var titleSize: CGFloat = 25
  @ScaledMetric(relativeTo: .subheadline) private var textSize: CGFloat = 14

  private var caption: String {
    var parts: [String] = []
    if let duration = item.duration, duration.isFinite, duration > point.seconds, duration < Double(Int.max) {
      parts.append("\(Int(ceil((duration - point.seconds) / 60))) min left")
    } else {
      parts.append(musicClockText(point.seconds))
    }
    if let year = item.year { parts.append(String(year)) }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    let poster = (picture?.wide == false || (picture == nil && item.movieStills == nil && item.imageTag != nil))
      && !type.isAccessibilitySize
    Rectangle().fill(AppColor.artworkFallback)
      .frame(height: MovieResumeCard.height(type))
      .overlay {
        if let picture, picture.wide {
          Image(uiImage: picture.image).resizable().scaledToFill()
        } else {
          RadialGradient(
            colors: [AppColor.tint.mix(with: AppColor.artworkFallback, by: 0.50), AppColor.artworkFallback],
            center: .topLeading, startRadius: 0, endRadius: 280)
        }
      }
      .overlay {
        LinearGradient(colors: [AppColor.scrim.opacity(0.90), .clear],
          startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.26))
        LinearGradient(colors: [AppColor.scrim.opacity(0.27), .clear],
          startPoint: .leading, endPoint: UnitPoint(x: 0.70, y: 0.5))
      }
      .overlay(alignment: .leading) {
        if let picture, poster {
          Image(uiImage: picture.image).resizable().scaledToFit()
            .clipShape(.rect(cornerRadius: AppRadius.tile)).appShadow(.cover)
            .frame(width: 95, height: 143)
            .padding(.leading, 15).padding(.bottom, 11)
        }
      }
      .overlay(alignment: poster ? .leading : .bottomLeading) {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(item.title).font(.system(size: titleSize, weight: .semibold)).tracking(-0.8)
            .lineLimit(2).minimumScaleFactor(0.85)
          Text(caption).font(.system(size: textSize)).lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(AppColor.onArtwork)
        .padding(.leading, poster ? 125 : AppSpacing.block)
        .padding(.trailing, AppSpacing.block + AppSize.target + AppSpacing.compact)
        .padding(.bottom, poster ? AppSpacing.group : 17)
      }
      .overlay(alignment: .bottom) {
        if let fraction = point.fraction {
          Capsule().fill(AppColor.onArtwork.opacity(0.29)).frame(height: 3)
            .overlay(alignment: .leading) {
              GeometryReader { proxy in
                Capsule().fill(AppColor.onArtwork).frame(width: proxy.size.width * fraction)
              }
            }
            .padding(.horizontal, AppSpacing.block)
            .padding(.bottom, AppSpacing.compact)
        }
      }
      .clipShape(.rect(cornerRadius: AppRadius.feature))
  }
}
