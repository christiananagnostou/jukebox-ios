import SwiftUI

struct MusicTimelineView: View {
  let catalog: MusicTimelineCatalog
  let store: PlayerStore
  var favoritesOnly = false
  var years = CatalogYearRange.all
  private struct Projection: Equatable {
    let batch: MusicTimelineCatalog.ProjectionBatch
    let years: CatalogYearRange
  }
  let origin: PlaybackOrigin?
  let insets: EdgeInsets
  let open: (MusicItem) -> Void
  @Environment(\.accessibilityReduceMotion) private var reducedMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @ScaledMetric(relativeTo: .body) private var captionHeight: CGFloat = 54
  @State private var railSize = CGSize.zero
  @State private var focus: MusicReleaseTimeline.Period?
  @State private var command: MusicTimelineCommand?

  var body: some View {
    GeometryReader { geometry in
      let compact = geometry.size.height - insets.top - insets.bottom < 280
      if let timeline = catalog.timeline, let initial = timeline.initial {
        let collage = catalog.timelineCollage
        let period =
          [collage?.period, focus, catalog.timelinePosition.period].compactMap { $0 }
          .first { timeline.index(of: $0) != nil } ?? initial
        let albums = timeline.albums(in: period)
        let index = collage.flatMap { timeline.albumIndex($0.albumID, in: period) }
        let album = index.map { albums[$0] } ?? (albums.count == 1 ? albums.first : nil)
        let credits = (album?.albumArtistIDs ?? []).compactMap { catalog.items[$0] }
        let layout = MusicTimelinePageLayout(
          size: railSize, count: albums.count, largeText: typeSize.isAccessibilitySize)
        VStack(alignment: .leading, spacing: 0) {
          HStack(spacing: AppSpacing.group) {
            Text(period.title).font(compact ? .title2.bold() : .largeTitle.bold()).monospacedDigit()
              .accessibilityIdentifier("timeline-focus")
            Text(albums.count == 1 ? "1 album" : "\(albums.count) albums")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
            Spacer()
            if collage == nil {
              Menu {
                ForEach([false, true], id: \.self) { forward in
                  Button(
                    forward ? "Next release year" : "Previous release year",
                    systemImage: forward ? "chevron.right" : "chevron.left"
                  ) { jump(timeline, from: period, forward: forward) }
                  .disabled(timeline.adjacentRelease(to: period, forward: forward) == nil)
                  .accessibilityIdentifier(
                    forward ? "music-timeline-next" : "music-timeline-previous")
                }
                Section {
                  Button("Zoom in", systemImage: "plus.magnifyingglass") {
                    command = .init(.zoom(1.6))
                  }
                  .accessibilityIdentifier("music-timeline-in")
                  Button("Zoom out", systemImage: "minus.magnifyingglass") {
                    command = .init(.zoom(1 / 1.6))
                  }
                  .accessibilityIdentifier("music-timeline-out")
                }
              } label: {
                PageActionLabel(title: "Timeline controls", symbol: AppSymbol.more)
              }
              .accessibilityIdentifier("timeline-controls")
            } else {
              Button {
                catalog.timelineCollage = nil
              } label: {
                PageActionLabel(title: "Close year", symbol: AppSymbol.close)
              }.buttonStyle(MusicButtonStyle(radius: AppRadius.pill)).accessibilityIdentifier(
                "timeline-collapse")
            }
          }
          .frame(minHeight: AppSize.target).padding(.horizontal, AppSpacing.roomy).padding(.top, compact ? 0 : 8)
          if !compact, timeline.count > 1 {
            TimelineOverview(timeline: timeline, period: period) { target in
              catalog.timelineCollage = nil
              command = .init(.go(target))
            }
            .padding(.horizontal, AppSpacing.roomy).padding(.top, AppSpacing.inset)
          }
          MusicTimelineRail(
            timeline: timeline, catalog: catalog, store: store, origin: origin,
            span: credits.first.flatMap { timeline.artistSpans[$0.id] },
            collage: collage, reducedMotion: reducedMotion, largeText: typeSize.isAccessibilitySize,
            command: command, focus: { focus = $0 }, open: open
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .onGeometryChange(for: CGSize.self) {
            $0.size
          } action: {
            railSize = $0
          }
          if !compact {
            HStack(spacing: AppSpacing.inset) {
              caption(
                album: album, credits: credits, period: period, albums: albums, timeline: timeline)
              if let index, layout.pages > 1 {
                pageControls(layout.page(containing: index), total: layout.pages)
              }
            }.frame(height: captionHeight).padding(.horizontal, AppSpacing.block)
          }
          if compact, let index, layout.pages > 1 {
            pageControls(layout.page(containing: index), total: layout.pages)
          }
        }
        .padding(.top, insets.top).padding(.bottom, insets.bottom + AppSpacing.inset)
      } else if catalog.phase == .ready, catalog.timeline != nil {
        MusicEmptyState(
          title: favoritesOnly ? "No favorite album releases" : "No album releases",
          systemImage: "calendar",
          message: favoritesOnly || !years.isAll
            ? "Change the filters to see other releases."
            : "Albums in this library will appear along their release years."
        ).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if case .failed = catalog.phase {
        Color.clear
      } else {
        HStack(alignment: .bottom, spacing: AppSpacing.block) {
          ForEach([CGFloat(38), 62, 46], id: \.self) { side in
            RoundedRectangle(cornerRadius: AppRadius.artwork).fill(AppColor.quiet)
              .frame(width: side, height: side)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityElement(children: .ignore).accessibilityLabel("Loading release years")
      }
    }
    .task(id: Projection(batch: catalog.projectionBatch, years: years)) {
      await catalog.prepareTimeline(years: years)
    }
  }

  @ViewBuilder private func caption(
    album: MusicItem?, credits: [MusicItem], period: MusicReleaseTimeline.Period,
    albums: [MusicItem], timeline: MusicReleaseTimeline
  ) -> some View {
    HStack(spacing: AppSpacing.detail) {
      if let album {
        Button {
          open(album)
        } label: {
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text(album.title).font(AppType.section).lineLimit(1)
            if !album.artist.isEmpty {
              Text(album.artist).font(AppType.primary).foregroundStyle(AppColor.supporting).lineLimit(1)
            }
          }.frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
        }.accessibilityIdentifier("timeline-open-album")
        if let artist = credits.first {
          if credits.count == 1 {
            Button {
              open(artist)
            } label: {
              PageActionLabel(title: artist.title, symbol: "person.crop.circle")
            }.accessibilityValue(
              timeline.artistSpans[artist.id].map { "\($0.lowerBound)–\($0.upperBound)" } ?? ""
            )
            .accessibilityIdentifier("timeline-artist")
          } else {
            Menu {
              ForEach(credits) { credit in Button(credit.title) { open(credit) } }
            } label: {
              PageActionLabel(title: "Credited artists", symbol: "person.2")
            }.accessibilityIdentifier("timeline-artist")
          }
        }
      } else if let first = albums.first {
        Button {
          catalog.timelineCollage = MusicTimelineCollage(period: period, albumID: first.id)
        } label: {
          Text(albums.prefix(3).map(\.title).joined(separator: " · "))
            .font(AppType.primary).foregroundStyle(AppColor.supporting).lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading).contentShape(.rect)
        }.accessibilityIdentifier("timeline-expand")
          .accessibilityHint("Show albums from this year")
      }
    }.buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
  }

  private func pageControls(_ page: Int, total: Int) -> some View {
    HStack(spacing: 0) {
      control("Previous album page", "chevron.backward", "page-previous") {
        command = .init(.page(page - 1))
      }.disabled(page == 0)
      Text("\(page + 1)/\(total)").font(AppType.secondary.monospacedDigit()).fixedSize()
        .accessibilityLabel("Album page \(page + 1) of \(total)").accessibilityIdentifier(
          "timeline-page")
      control("Next album page", "chevron.forward", "page-next") {
        command = .init(.page(page + 1))
      }.disabled(page >= total - 1)
    }
  }

  private func jump(
    _ timeline: MusicReleaseTimeline, from period: MusicReleaseTimeline.Period, forward: Bool
  ) {
    if let next = timeline.adjacentRelease(to: period, forward: forward) {
      catalog.timelineCollage = nil
      command = .init(.go(next))
    }
  }

  private func control(
    _ label: String, _ symbol: String, _ id: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) { PageActionLabel(title: label, symbol: symbol) }
      .buttonStyle(MusicButtonStyle(radius: AppRadius.pill)).accessibilityIdentifier("music-timeline-" + id)
  }
}

struct MusicTimelineMark: View {
  let albums: [MusicItem]
  let period: MusicReleaseTimeline.Period
  let focused: Bool
  let showArtwork: Bool
  let store: PlayerStore
  let origin: PlaybackOrigin?

  static func artworkFrame(at x: CGFloat, rulerY: CGFloat, spacing: CGFloat) -> CGRect {
    let side = min(140, spacing - 10, rulerY - 15)
    if side < 22 { return CGRect(x: x - 3, y: rulerY - 13, width: 6, height: 6) }
    return CGRect(x: x - side / 2, y: rulerY - 12 - side, width: side, height: side)
  }

  var body: some View {
    GeometryReader { geo in
      let spacing = geo.size.width
      let y = MusicTimelinePageLayout.rulerY(height: geo.size.height)
      let decade = period.year?.isMultiple(of: 10) == true
      let artwork = Self.artworkFrame(at: spacing / 2, rulerY: y, spacing: spacing)
      let side = artwork.width
      let tall = !albums.isEmpty || decade
      ZStack(alignment: .topLeading) {
        Path { path in
          let x = geo.size.width / 2
          path.move(to: CGPoint(x: 0, y: y))
          path.addLine(to: CGPoint(x: geo.size.width, y: y))
          path.move(to: CGPoint(x: x, y: y - (tall ? 9 : 3)))
          path.addLine(to: CGPoint(x: x, y: y + (tall ? 6 : 3)))
          if albums.count > 1 {
            let ticks = min(albums.count, max(1, Int(spacing / 4) - 2))
            let step = min(4, (spacing - 6) / CGFloat(ticks))
            for tick in 0..<ticks {
              let mark = x + (CGFloat(tick) - CGFloat(ticks - 1) / 2) * step
              path.move(to: CGPoint(x: mark, y: y - 4))
              path.addLine(to: CGPoint(x: mark, y: y + 2))
            }
          }
        }.stroke(.secondary.opacity(tall ? 0.85 : 0.45), lineWidth: 1)
        if showArtwork, !albums.isEmpty, side > 6 {
          let cards = Array(albums.prefix(3))
          let offset = cards.count > 1 ? min(5, side * 0.065) : 0
          let cover = side - CGFloat(cards.count - 1) * offset
          ZStack(alignment: .topLeading) {
            ForEach(Array(cards.enumerated().reversed()), id: \.element.id) { i, album in
              CatalogCover(store: store, item: album, origin: origin)
                .frame(width: cover, height: cover)
                .offset(x: CGFloat(i) * offset, y: CGFloat(cards.count - 1 - i) * offset)
            }
          }.frame(width: side, height: side, alignment: .topLeading)
            .position(x: artwork.midX, y: artwork.midY)
        } else if showArtwork && !albums.isEmpty {
          Circle().fill(AppColor.tint).frame(width: side, height: side)
            .position(x: artwork.midX, y: artwork.midY)
        }
        if focused || spacing >= 50 || decade || period == .undated {
          let labelWidth = max(10, spacing >= 50 ? spacing - 3 : spacing * 4)
          Text(period.title).font(AppType.secondary.weight(focused || decade ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(focused ? AppColor.tint : decade ? AppColor.foreground : AppColor.supporting)
            .lineLimit(1).minimumScaleFactor(0.65).frame(width: labelWidth)
            .position(x: geo.size.width / 2, y: y + 18)
        }
      }.accessibilityHidden(true)
    }
  }
}

private struct TimelineOverview: View {
  let timeline: MusicReleaseTimeline
  let period: MusicReleaseTimeline.Period
  let jump: (MusicReleaseTimeline.Period) -> Void
  @State private var target: MusicReleaseTimeline.Period?
  @Environment(\.selectionHapticsEnabled) private var haptics
  @State private var gate = CatalogSelectionFeedback()
  @State private var feedback = false

  var body: some View {
    let selected =
      min(timeline.overviewCount - 1, timeline.index(of: period) ?? 0) * timeline.histogram.count
      / max(1, timeline.overviewCount)
    VStack(spacing: 0) {
      GeometryReader { geometry in
        Canvas { context, size in
          let bins = timeline.histogram
          let step = size.width / CGFloat(max(1, bins.count))
          let width = min(16, max(1, step - 2))
          for (index, value) in bins.enumerated() {
            let height = 3 + (size.height - 10) * value
            let rect = CGRect(
              x: (CGFloat(index) + 0.5) * step - width / 2,
              y: size.height - 4 - height, width: width, height: height)
            let color =
              index == selected ? AppColor.tint : AppColor.supporting.opacity(value == 0 ? 0.2 : 0.5)
            context.fill(
              Path(roundedRect: rect, cornerRadius: min(3, width / 2)), with: .color(color))
          }
          let x = (CGFloat(selected) + 0.5) * step
          context.fill(
            Path(ellipseIn: CGRect(x: x - 2, y: 0, width: 4, height: 4)), with: .color(AppColor.tint)
          )
        }
        .contentShape(.rect)
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { value in
            let width = geometry.size.width
            guard width > 0 else { return }
            let halfStop = width / CGFloat(max(1, timeline.overviewCount)) / 2
            let fraction = (value.location.x - halfStop) / max(1, width - halfStop * 2)
            guard let year = timeline.nearestRelease(at: fraction), year != target else { return }
            target = year
            if year != period, gate.admit(enabled: { haptics }, at: ProcessInfo.processInfo.systemUptime) {
              feedback.toggle()
            }
            jump(year)
          }.onEnded { _ in target = nil }
        )
        .selectionHaptic(trigger: feedback)
      }.frame(height: AppSize.target)
      HStack {
        Text(timeline.populated.first?.title ?? "")
        Spacer()
        Text(timeline.initial?.title ?? "")
      }.font(AppType.secondary.monospacedDigit()).foregroundStyle(AppColor.supporting)
    }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Jump to release year")
    .accessibilityValue(period.title)
    .accessibilityIdentifier("timeline-overview")
    .accessibilityAdjustableAction { direction in
      guard let year = timeline.adjacentRelease(to: period, forward: direction == .increment) else {
        return
      }
      jump(year)
    }
  }
}
