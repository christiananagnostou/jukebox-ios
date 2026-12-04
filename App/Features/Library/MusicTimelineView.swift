import SwiftUI
import UIKit

struct MusicTimelineView: View {
  @Bindable var catalog: MusicWebCatalog
  let insets: EdgeInsets
  let open: (MusicItem) -> Void
  @ScaledMetric(relativeTo: .subheadline) private var labelWidth: CGFloat = 112
  @ScaledMetric(relativeTo: .body) private var laneHeight: CGFloat = 61
  @State private var albums: AlbumChoices?
  @State private var pending: MusicItem?
  @State private var pinchStart: MusicYearAxis?

  private struct AlbumChoices: Identifiable {
    let id = UUID()
    let title: String
    let albums: [MusicItem]
  }

  var body: some View {
    GeometryReader { geometry in
      let rail = min(labelWidth, geometry.size.width * 0.42)
      let width = max(1, geometry.size.width - rail - 24)
      if let timeline = catalog.timeline, !timeline.rows.isEmpty {
        let axis = catalog.yearAxis ?? timeline.range.map { MusicYearAxis.fit($0, width: width) }
        VStack(spacing: 0) {
          ruler(axis, range: timeline.range, rail: rail, width: width)
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(timeline.rows) { row in
                lane(row, axis: axis, rail: rail, width: width)
                  .id(row.id)
              }
            }.scrollTargetLayout()
          }
          .scrollPosition(id: $catalog.timelineAnchor, anchor: .top)
          .contentMargins(.bottom, insets.bottom + 58, for: .scrollContent)
          .accessibilityIdentifier("music-timeline")
        }.padding(.horizontal, 12).padding(.top, insets.top)
          .gesture(
            HorizontalYearPan { delta in
              if let range = timeline.range, let axis {
                catalog.yearAxis = (catalog.yearAxis ?? axis).transformed(
                  scale: 1, from: 0, to: delta, width: width, range: range)
              }
            }
          )
          .simultaneousGesture(
            MagnifyGesture().onChanged { value in
              guard let range = timeline.range, let axis else { return }
              if pinchStart == nil { pinchStart = axis }
              let anchor = min(width, max(0, value.startLocation.x - rail - 12))
              catalog.yearAxis = pinchStart?.transformed(
                scale: value.magnification, from: anchor, to: anchor, width: width, range: range)
            }.onEnded { _ in pinchStart = nil }
          )
          .overlay(alignment: .bottomTrailing) {
            if let range = timeline.range, let axis {
              HStack(spacing: 0) {
                zoomButton("Zoom out", "minus", "out") {
                  zoom(axis, by: 1 / 1.6, width: width, range: range)
                }
                zoomButton("Zoom in", "plus", "in") {
                  zoom(axis, by: 1.6, width: width, range: range)
                }
                zoomButton("Fit years", "viewfinder", "fit") { catalog.yearAxis = nil }
              }.modifier(BrowseControlGlass()).padding(.trailing, 12).padding(
                .bottom, insets.bottom + 6)
            }
          }
      } else if catalog.phase == .ready, catalog.timeline != nil {
        MusicEmptyState(
          title: "No album releases", systemImage: "calendar",
          message: "Albums in this library will appear along their release years."
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        VStack(alignment: .leading, spacing: 24) {
          ForEach([0.52, 0.36, 0.64], id: \.self) { fraction in
            Capsule().fill(MusicUI.quiet).frame(width: width * fraction, height: 6)
          }
        }.padding(.leading, rail).padding(.top, insets.top + 24)
          .accessibilityElement(children: .ignore).accessibilityLabel("Loading release years")
      }
    }
    .task(id: catalog.projectionBatch) { await catalog.prepareTimeline() }
    .sheet(item: $albums, onDismiss: finishSelection) { choices in
      NavigationStack {
        List(choices.albums) { album in
          Button {
            pending = album
            albums = nil
          } label: {
            VStack(alignment: .leading) {
              Text(album.title)
              if let year = album.details?.year {
                Text(String(year)).font(.caption).foregroundStyle(.secondary)
              }
            }
          }.accessibilityIdentifier("music-timeline-album-" + album.id)
        }.navigationTitle(choices.title).navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { albums = nil } }
          }
      }.presentationDetents([.medium, .large])
    }
  }

  private func finishSelection() {
    guard let pending else { return }
    self.pending = nil
    open(pending)
  }

  private func zoom(
    _ axis: MusicYearAxis, by factor: CGFloat, width: CGFloat, range: ClosedRange<Int>
  ) {
    catalog.yearAxis = axis.transformed(
      scale: factor, from: width / 2, to: width / 2, width: width, range: range)
  }
  private func zoomButton(
    _ label: String, _ symbol: String, _ id: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) { MusicUtilityLabel(title: label, symbol: symbol) }
      .buttonStyle(MusicButtonStyle(radius: 22)).accessibilityIdentifier("music-timeline-" + id)
  }
  private func ruler(
    _ axis: MusicYearAxis?, range: ClosedRange<Int>?, rail: CGFloat, width: CGFloat
  ) -> some View {
    HStack(spacing: 0) {
      Text("Artist").font(.caption.weight(.semibold)).frame(width: rail, alignment: .leading)
      Canvas { context, size in
        guard let axis, let range else { return }
        let visible = axis.visible(width: width)
        let step = axis.labelStride
        let start = max(visible.lowerBound, range.lowerBound)
        let end = min(visible.upperBound, range.upperBound)
        for year in stride(
          from: Int(ceil(Double(start) / Double(step))) * step, through: end, by: step)
        {
          context.draw(
            Text(String(year)).font(.caption.monospacedDigit()),
            at: CGPoint(x: axis.x(Double(year), width: width), y: size.height / 2))
        }
      }.frame(width: width).clipped().accessibilityHidden(true)
    }.frame(height: 34).foregroundStyle(.secondary)
      .accessibilityElement(children: .ignore).accessibilityLabel("Release years")
      .accessibilityValue(yearRangeLabel(axis, range: range, width: width))
      .accessibilityIdentifier("music-timeline-ruler")
  }

  private func yearRangeLabel(_ axis: MusicYearAxis?, range: ClosedRange<Int>?, width: CGFloat)
    -> Text
  {
    guard let axis, let range else { return Text("Undated") }
    let years = axis.displayedYears(width: width, within: range)
    return Text("\(String(years.lowerBound)) to \(String(years.upperBound))")
  }

  private func lane(
    _ row: MusicReleaseTimeline.Row, axis: MusicYearAxis?, rail: CGFloat, width: CGFloat
  ) -> some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        if let artist = row.artist {
          Button {
            open(artist)
          } label: {
            Text(row.name).frame(minHeight: 44, alignment: .leading)
          }
          .accessibilityLabel("Open artist " + row.name).accessibilityIdentifier(
            "music-timeline-artist-" + artist.id)
        } else {
          Text(row.name)
        }
        if !row.undated.isEmpty {
          Button("Undated · \(row.undated.count)") { choose(row.undated, title: "Undated albums") }
            .font(.caption).foregroundStyle(.secondary)
            .frame(minHeight: 44)
        }
      }.buttonStyle(.plain).font(.subheadline.weight(.medium)).lineLimit(2)
        .frame(width: rail, alignment: .leading)
      if let axis {
        TimelineMarks(row: row, axis: axis, width: width) { years in
          let releases = years.flatMap(\.albums)
          let title = years.count == 1 ? String(years[0].year) : row.name
          choose(releases, title: title)
        }
      }
    }.frame(minHeight: laneHeight)
      .overlay(alignment: .bottom) { Divider().accessibilityHidden(true) }
  }

  private func choose(_ releases: [MusicItem], title: String) {
    if releases.count == 1, let item = releases.first {
      open(item)
    } else if !releases.isEmpty {
      albums = AlbumChoices(title: title, albums: releases)
    }
  }
}

private struct TimelineMarks: View {
  let row: MusicReleaseTimeline.Row
  let axis: MusicYearAxis
  let width: CGFloat
  let select: ([MusicReleaseTimeline.ReleaseYear]) -> Void

  var body: some View {
    let visible = row.visibleYears(axis.visible(width: width))
    ZStack(alignment: .leading) {
      Canvas { context, size in
        guard let span = row.span else { return }
        let middle = size.height / 2
        let x = axis.x(Double(span.lowerBound), width: width)
        let end = axis.x(Double(span.upperBound), width: width)
        let bar = CGRect(x: x - 1, y: middle - 2.5, width: max(2, end - x + 2), height: 5)
        context.fill(
          Path(roundedRect: bar, cornerRadius: 2.5), with: .color(MusicUI.tint.opacity(0.42)))
        for group in visible {
          let tick = CGRect(
            x: axis.x(Double(group.year), width: width) - 1.5, y: middle - 9, width: 3, height: 18)
          context.fill(Path(roundedRect: tick, cornerRadius: 1.5), with: .color(MusicUI.tint))
          if group.albums.count > 1 {
            context.fill(
              Path(ellipseIn: CGRect(x: tick.midX - 3, y: tick.minY - 4, width: 6, height: 6)),
              with: .color(MusicUI.tint))
          }
        }
      }.accessibilityHidden(true)
      let bins = hitGroups(visible)
      ForEach(bins, id: \.first!.year) { years in
        let first = years[0]
        let last = years[years.count - 1]
        let center = min(
          max(22, axis.x(Double(first.year + last.year) / 2, width: width)), width - 22)
        Button {
          select(years)
        } label: {
          Color.clear.frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(years.count == 1 ? String(first.year) : "\(first.year) to \(last.year)")
        .accessibilityValue(releaseCount(years))
        .accessibilityHint("Open releases").accessibilityIdentifier(
          "music-timeline-tick-" + first.albums[0].id
        )
        .offset(x: center - 22)
      }
    }.frame(width: width, height: 48).clipped()
  }

  private func releaseCount(_ years: [MusicReleaseTimeline.ReleaseYear]) -> String {
    let count = years.reduce(0) { $0 + $1.albums.count }
    return count == 1 ? "1 album" : "\(count) albums"
  }

  private func hitGroups(_ years: ArraySlice<MusicReleaseTimeline.ReleaseYear>)
    -> [[MusicReleaseTimeline.ReleaseYear]]
  {
    var groups: [[MusicReleaseTimeline.ReleaseYear]] = []
    for year in years {
      if let first = groups.last?.first, Double(year.year - first.year) * axis.pointsPerYear < 44 {
        groups[groups.count - 1].append(year)
      } else {
        groups.append([year])
      }
    }
    return groups
  }
}

private struct HorizontalYearPan: UIGestureRecognizerRepresentable {
  let move: (CGFloat) -> Void
  func makeCoordinator(converter: CoordinateSpaceConverter) -> Delegate { Delegate() }
  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }
  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    if pan.state == .changed {
      let delta = pan.translation(in: pan.view).x
      pan.setTranslation(.zero, in: pan.view)
      move(delta)
    }
  }
  final class Delegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
      let v = pan.velocity(in: pan.view)
      return abs(v.x) > abs(v.y)
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { true }
  }
}
