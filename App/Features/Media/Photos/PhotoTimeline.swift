import SwiftUI

#if DEBUG
  #Preview("Photos — a sparse archive while a selected year loads") {
    @Previewable @State var year = 1996
    let years = [1982, 1996, 1997, 2000, 2004, 2005, 2006, 2009, 2012, 2014, 2015, 2016, 2017, 2021, 2025]
    PhotoTimeline(years: years, year: year, collage: nil, select: { year = $0 }) { _, _, _ in EmptyView() }
      .pagePadding().themeCanvas()
  }

  #Preview("Photos — a year of four pictures and a pinned folder") {
    let artwork = MediaArtwork(service: FixtureCatalog.preview())
    @Previewable @State var year = 2025
    let items = [2005, 2007, 2010, 2012, 2016, 2018, 2020, 2022, 2025].flatMap { (year: Int) in
      ["wide", "square", "portrait", "print"].map { tag in
        LibraryMedia(id: "\(year)-\(tag)", title: tag, kind: .photo, year: year, imageTag: tag)
      }
    }
    let sample = PhotoSample(items)
    VStack(alignment: .leading, spacing: 0) {
      PhotoTimeline(years: sample.years, year: year, collage: sample.collage(year: year, day: 3),
        select: { year = $0 }) { item, aspect, _ in
        MediaCover(item: item, artwork: artwork, aspect: aspect, radius: 2)
      }
      HomeSectionTitle(title: "Pinned folders")
      PhotoFolderArt(id: "trips") { aspect in
        MediaCover(item: items[0], artwork: artwork, aspect: aspect, radius: AppRadius.thumbnail)
      }.frame(width: 128)
    }.pagePadding().themeCanvas().preferredColorScheme(.dark)
  }
#endif

struct PhotoTimeline<Tile: View>: View {
  let years: [Int]
  let year: Int
  let collage: PhotoCollage?
  let select: (Int) -> Void
  var retry: (() -> Void)?
  @ViewBuilder let tile: (LibraryMedia, CGFloat, PhotoCollage) -> Tile
  @GestureState private var scrubbing: Int?

  var body: some View {
    let focus = scrubbing ?? year
    VStack(spacing: 0) {
      if let collage, collage.year == focus {
        GeometryReader { area in
          let frames = PhotoMosaic.frames(for: collage, in: area.size)
          ForEach(Array(zip(collage.items, frames)), id: \.0.id) { item, frame in
            tile(item, frame.width / frame.height, collage)
              .frame(width: frame.width, height: frame.height)
              .position(x: frame.midX, y: frame.midY)
          }
        }
        .frame(height: PhotoMosaic.height)
        .overlay(alignment: .bottomLeading) {
          EllipticalGradient(
            colors: [AppColor.artworkBadge, .clear], center: UnitPoint(x: 0.07, y: 1.06),
            startRadiusFraction: 0, endRadiusFraction: 0.5)
            .scaleEffect(x: 0.9, y: 1.4, anchor: .bottomLeading)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomLeading) {
          Text(String(collage.year)).font(.largeTitle.bold()).tracking(-0.8)
            .foregroundStyle(AppColor.onArtwork).shadow(color: AppColor.scrim.opacity(0.13), radius: 3, y: 1)
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(.leading, AppSpacing.block).padding(.bottom, 7)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(.rect(cornerRadius: AppRadius.feature))
      } else {
        Skeleton(radius: AppRadius.feature)
          .frame(height: PhotoMosaic.height)
          .overlay {
            if let retry, scrubbing == nil {
              RetryNotice(message: "Couldn’t load photos for \(String(year)).", retry: retry).pagePadding()
            } else {
              Text(String(focus)).font(.largeTitle.bold()).foregroundStyle(AppColor.supporting)
            }
          }
      }
      if years.count > 1 {
        PhotoYearDial(years: years, selected: focus, scrubbing: $scrubbing, select: select)
      }
    }.padding(.top, PhotoMosaic.top).padding(.bottom, years.count == 1 ? AppSpacing.block : 0)
  }
}

enum PhotoMosaic {
  static let top: CGFloat = 9 - AppSpacing.detail
  static let height: CGFloat = 196
  static let gap: CGFloat = 3

  static func dialHeight(_ labelWidth: CGFloat) -> CGFloat { 40 + labelWidth / 2 }

  static func frames(for collage: PhotoCollage, in size: CGSize) -> [CGRect] {
    let w = size.width, h = size.height
    guard w > 2 * gap, h > gap else { return [] }
    let half = (h - gap) / 2
    let bottom = half + gap
    func full(_ x: CGFloat, _ width: CGFloat) -> CGRect {
      CGRect(x: x, y: 0, width: width, height: h)
    }
    func pair(_ x: CGFloat, _ width: CGFloat) -> [CGRect] {
      [CGRect(x: x, y: 0, width: width, height: half), CGRect(x: x, y: bottom, width: width, height: half)]
    }
    let flipped = collage.layout == .trailing || collage.layout == .trailingStack
    switch collage.items.count {
    case 1: return [full(0, w)]
    case 2:
      let first = (w - gap) * (flipped ? 0.5 : 0.6)
      return [full(0, first), full(first + gap, w - gap - first)]
    case 3:
      let first = (w - gap) * 0.6
      return [full(flipped ? w - first : 0, first)] + pair(flipped ? 0 : first + gap, w - gap - first)
    default:
      let content = w - 2 * gap
      switch collage.layout {
      case .centerStack:
        return [full(0, 0.48 * content), full(w - 0.30 * content, 0.30 * content)]
          + pair(0.48 * content + gap, 0.22 * content)
      case .trailingStack:
        return [full(0.25 * content + gap, 0.50 * content), full(0, 0.25 * content)]
          + pair(w - 0.25 * content, 0.25 * content)
      case .leading, .trailing:
        let first = content * 0.56
        let small = content * 0.22
        let x = flipped ? 0 : first + gap
        return [
          full(flipped ? w - first : 0, first),
          CGRect(x: x, y: flipped ? bottom : 0, width: 2 * small + gap, height: half),
          CGRect(x: x, y: flipped ? 0 : bottom, width: small, height: half),
          CGRect(x: x + small + gap, y: flipped ? 0 : bottom, width: small, height: half),
        ]
      }
    }
  }
}

private struct PhotoYearDial: View {
  let years: [Int]
  let selected: Int
  let scrubbing: GestureState<Int?>
  let select: (Int) -> Void
  @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 34
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    GeometryReader { area in
      let width = max(1, area.size.width - labelWidth)
      let steps = max(1, years.count - 1)
      let interval = min(steps, max(1, min(4, Int(width / (labelWidth + AppSpacing.group)))))
      let labels = Set((0...interval).map { Int((Double($0 * steps) / Double(interval)).rounded()) })
      ZStack(alignment: .topLeading) {
        Capsule().fill(AppColor.subdued).frame(width: width, height: 2)
          .offset(x: labelWidth / 2, y: 17)
        ForEach(years.indices, id: \.self) { index in
          let year = years[index]
          let active = year == selected
          let x = labelWidth / 2 + CGFloat(index) / CGFloat(steps) * width
          Capsule().fill(AppColor.supporting.opacity(0.72))
            .frame(width: 2, height: labels.contains(index) ? 13 : 7)
            .position(x: x, y: 18)
          if labels.contains(index) {
            Text(String(year)).font(AppType.notice.monospacedDigit().weight(active ? .semibold : .medium))
              .foregroundStyle(active ? AppColor.foreground : AppColor.supporting)
              .lineLimit(1).fixedSize()
              .position(x: x, y: 28 + labelWidth / 4)
          }
          if active {
            Circle().fill(AppColor.tint).frame(width: 15, height: 15)
              .background(Circle().fill(AppColor.canvas).padding(-3))
              .shadow(color: AppColor.scrim.opacity(0.23), radius: 4, y: 2)
              .position(x: x, y: 18)
          }
        }
      }
      .frame(width: area.size.width, height: area.size.height)
      .contentShape(.rect)
      .onTapGesture { point in select(year(at: point.x, width: width)) }
      .simultaneousGesture(DragGesture(minimumDistance: 6)
        .updating(scrubbing) { drag, preview, _ in
          if abs(drag.translation.width) > abs(drag.translation.height) {
            preview = year(at: drag.location.x, width: width)
          }
        }
        .onEnded { drag in
          if abs(drag.translation.width) > abs(drag.translation.height) {
            select(year(at: drag.location.x, width: width))
          }
        })
    }
    .frame(height: PhotoMosaic.dialHeight(labelWidth))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Photo year")
    .accessibilityValue(String(selected))
    .accessibilityIdentifier("photo-year-picker")
    .accessibilityAdjustableAction { adjustment in
      guard let index = years.firstIndex(of: selected) else { return }
      switch adjustment {
      case .increment where index < years.count - 1: select(years[index + 1])
      case .decrement where index > 0: select(years[index - 1])
      default: break
      }
    }
  }

  private func year(at x: CGFloat, width: CGFloat) -> Int {
    let progress = min(1, max(0, (x - labelWidth / 2) / width))
    let value = direction == .rightToLeft ? 1 - progress : progress
    let index = Int((value * CGFloat(years.count - 1)).rounded())
    return years[index]
  }
}
