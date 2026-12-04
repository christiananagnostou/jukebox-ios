import SwiftUI

struct MusicTimelineView: View {
  let catalog: MusicWebCatalog
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let insets: EdgeInsets
  let open: (MusicItem) -> Void
  @State private var focus: MusicTimelineRail.Selection?
  @State private var command: MusicTimelineCommand?

  var body: some View {
    GeometryReader { geometry in
      let compact = geometry.size.height - insets.top - insets.bottom < 280
      if let timeline = catalog.timeline, let initial = timeline.initial {
        let stop =
          [focus?.stop, catalog.timelinePosition.stop].compactMap { $0 }.first {
            timeline.index(of: $0, expanding: catalog.timelinePosition.expanded) != nil
          } ?? initial
        let period = timeline.period(of: stop) ?? .undated
        let albums = timeline.albums(in: period)
        let album = timeline.album(at: stop)
        let credits = (album?.albumArtistIDs ?? []).compactMap { catalog.graph.items[$0] }
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .center, spacing: 10) {
            Text(period.title).font(compact ? .title2.bold() : .largeTitle.bold()).monospacedDigit()
              .accessibilityIdentifier("timeline-focus")
            Text(albums.count == 1 ? "1 album" : "\(albums.count) albums")
              .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            if catalog.timelinePosition.expanded != nil {
              Button("All years") {
                command = .init(.collapse)
              }.font(.subheadline).frame(minHeight: 44).accessibilityIdentifier("timeline-collapse")
            }
          }
          .frame(minHeight: 44).padding(.horizontal, 20).padding(.top, compact ? 0 : 8)
          MusicTimelineRail(
            timeline: timeline, catalog: catalog, store: store, origin: origin,
            span: credits.first.flatMap { timeline.artistSpans[$0.id] },
            command: command, focus: { focus = $0 }, open: open
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          if !compact {
            caption(
              album: album, credits: credits, period: period, albums: albums, timeline: timeline
            )
            .padding(.horizontal, 20)
          }
          HStack(spacing: 6) {
            HStack(spacing: 0) {
              control("Previous release year", "chevron.left", "previous") {
                jump(timeline, from: period, forward: false)
              }.disabled(timeline.adjacentRelease(to: period, forward: false) == nil)
              control("Next release year", "chevron.right", "next") {
                jump(timeline, from: period, forward: true)
              }.disabled(timeline.adjacentRelease(to: period, forward: true) == nil)
            }.modifier(BrowseControlGlass())
            Spacer(minLength: 0)
            HStack(spacing: 0) {
              control("Zoom out", "minus", "out") { command = .init(.zoom(1 / 1.6)) }
              control("Zoom in", "plus", "in") { command = .init(.zoom(1.6)) }
            }.modifier(BrowseControlGlass())
          }.padding(.horizontal, 12).padding(.top, compact ? 0 : 8)
        }
        .padding(.top, insets.top).padding(.bottom, insets.bottom + 6)
      } else if catalog.phase == .ready, catalog.timeline != nil {
        MusicEmptyState(
          title: "No album releases", systemImage: "calendar",
          message: "Albums in this library will appear along their release years."
        ).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        HStack(alignment: .bottom, spacing: 16) {
          ForEach([CGFloat(38), 62, 46], id: \.self) { side in
            RoundedRectangle(cornerRadius: MusicUI.artworkRadius).fill(MusicUI.quiet)
              .frame(width: side, height: side)
          }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityElement(children: .ignore).accessibilityLabel("Loading release years")
      }
    }
    .task(id: catalog.projectionBatch) { await catalog.prepareTimeline() }
  }

  @ViewBuilder private func caption(
    album: MusicItem?, credits: [MusicItem], period: MusicReleaseTimeline.Period,
    albums: [MusicItem], timeline: MusicReleaseTimeline
  ) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      if let album {
        Button {
          open(album)
        } label: {
          Text(album.title).font(.headline).lineLimit(2).frame(minHeight: 44, alignment: .leading)
        }.accessibilityIdentifier("timeline-open-album")
        if let artist = credits.first {
          if credits.count == 1 {
            Button {
              open(artist)
            } label: {
              artistLabel(artist, span: timeline.artistSpans[artist.id])
            }.accessibilityIdentifier("timeline-artist")
          } else {
            Menu {
              ForEach(credits) { credit in
                Button(credit.title) { open(credit) }
              }
            } label: {
              artistLabel(artist, span: timeline.artistSpans[artist.id])
            }.accessibilityLabel("Credited artists").accessibilityIdentifier("timeline-artist")
          }
        } else if !album.artist.isEmpty {
          Text(album.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
      } else if !albums.isEmpty {
        Button {
          command = .init(.expand(period))
        } label: {
          Label("Explore albums", systemImage: "square.stack")
            .font(.headline).frame(minHeight: 44)
        }.accessibilityIdentifier("timeline-expand")
      } else {
        Color.clear.frame(height: 1).accessibilityHidden(true)
      }
    }.buttonStyle(.plain).frame(maxWidth: .infinity, minHeight: 89, alignment: .leading)
  }

  private func artistLabel(_ artist: MusicItem, span: ClosedRange<Int>?) -> some View {
    HStack(spacing: 7) {
      Text(artist.title).lineLimit(1)
      if let span {
        Text(
          span.lowerBound == span.upperBound
            ? String(span.lowerBound)
            : "\(span.lowerBound.description)–\(span.upperBound.description)"
        )
        .monospacedDigit().fixedSize()
      }
      Image(systemName: "chevron.forward").font(.caption2)
    }.font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
  }

  private func jump(
    _ timeline: MusicReleaseTimeline, from period: MusicReleaseTimeline.Period, forward: Bool
  ) {
    if let next = timeline.adjacentRelease(to: period, forward: forward) {
      command = .init(.go(next))
    }
  }

  private func control(
    _ label: String, _ symbol: String, _ id: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) { MusicUtilityLabel(title: label, symbol: symbol) }
      .buttonStyle(MusicButtonStyle(radius: 22)).accessibilityIdentifier("music-timeline-" + id)
  }
}

struct MusicTimelineMark: View {
  let albums: [MusicItem]
  let period: MusicReleaseTimeline.Period
  let individual: Bool
  let store: PlayerStore
  let origin: PlaybackOrigin?

  var body: some View {
    GeometryReader { geo in
      let spacing = geo.size.width
      let y = geo.size.height * MusicTimelineRail.rulerHeightFraction
      let decade = period.year?.isMultiple(of: 10) == true && !individual
      let side = max(0, min(140, spacing - 10, y - 15))
      let tall = !albums.isEmpty || decade
      ZStack(alignment: .topLeading) {
        Path { path in
          let x = geo.size.width / 2
          path.move(to: CGPoint(x: 0, y: y))
          path.addLine(to: CGPoint(x: geo.size.width, y: y))
          path.move(to: CGPoint(x: x, y: y - (tall ? 9 : 3)))
          path.addLine(to: CGPoint(x: x, y: y + (tall ? 6 : 3)))
          if !individual, albums.count > 1 {
            let ticks = min(albums.count, max(1, Int(spacing / 4) - 2))
            let step = min(4, (spacing - 6) / CGFloat(ticks))
            for tick in 0..<ticks {
              let mark = x + (CGFloat(tick) - CGFloat(ticks - 1) / 2) * step
              path.move(to: CGPoint(x: mark, y: y - 4))
              path.addLine(to: CGPoint(x: mark, y: y + 2))
            }
          }
        }.stroke(.secondary.opacity(tall ? 0.85 : 0.45), lineWidth: 1)
        if !albums.isEmpty, side >= 22 {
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
            .position(x: geo.size.width / 2, y: y - 12 - side / 2)
        } else if !albums.isEmpty {
          Circle().fill(MusicUI.tint).frame(width: 6, height: 6)
            .position(x: geo.size.width / 2, y: y - 10)
        }
        if !individual && (spacing >= 45 || decade || period == .undated) {
          Text(period.title).font(.caption.weight(decade ? .bold : .regular)).monospacedDigit()
            .foregroundStyle(decade ? .primary : .secondary).fixedSize()
            .position(x: geo.size.width / 2, y: y + 19)
        }
      }.accessibilityHidden(true)
    }
  }
}
