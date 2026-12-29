import SwiftUI

#if DEBUG
  #Preview("Next album — play or queue both in a compact action row") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        current: CatalogFixtures.album(0), same: nil, related: [],
        proposal: CatalogFixtures.album(1)),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
      }, open: { _ in }, viewQueue: nil,
      pair: PairActions(playback: .ready, play: {}, enqueue: {}), apply: { _ in }
    )
    .frame(width: 375)
  }

  #Preview("Next album — current and queued on a compact phone") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        current: CatalogFixtures.album(0), same: nil, related: [],
        queued: CatalogFixtures.album(1), fixed: true),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
      }, open: { _ in }, viewQueue: {}, apply: { _ in }
    )
    .frame(width: 375)
  }

  #Preview("Next album — Cover Flow, related album queued") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        current: CatalogFixtures.album(0),
        same: CatalogFixtures.album(6), related: [CatalogFixtures.album(1), CatalogFixtures.album(2)],
        queued: CatalogFixtures.album(1)),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, viewQueue: {}, apply: { _ in }
    )
    .preferredColorScheme(.dark)
  }

  #Preview("Next album — Cover Flow, stopped on a narrow phone") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        current: CatalogFixtures.album(0),
        same: CatalogFixtures.album(6), related: (1...5).map { CatalogFixtures.album($0) },
        stopped: true),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, viewQueue: {}, apply: { _ in }
    )
    .frame(width: 320)
  }

  #Preview("Next album — pair with sleep timer, large text and RTL") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        current: CatalogFixtures.album(0), same: nil, related: [],
        queued: CatalogFixtures.album(2), fixed: true,
        timer: "The sleep timer stops playback after the current album."),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, viewQueue: {}, apply: { _ in }
    )
    .environment(\.dynamicTypeSize, .accessibility1)
    .environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct AlbumBar<Artwork: View, Identity: View>: View {
  @ViewBuilder let artwork: () -> Artwork
  @ViewBuilder let identity: () -> Identity

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      artwork()
      identity()
      Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
        .foregroundStyle(AppColor.supporting)
        .accessibilityHidden(true)
    }
    .padding(AppSpacing.group)
    .themePanel().contentShape(.rect)
  }
}

struct AlbumBarCovers<First: View, Next: View>: View {
  @ViewBuilder let first: () -> First
  @ViewBuilder let next: () -> Next

  var body: some View {
    HStack(spacing: -AppSpacing.block) {
      first().frame(width: AppSize.trackCover, height: AppSize.trackCover)
      next().frame(width: AppSize.largeControl, height: AppSize.largeControl).appShadow(.subtle)
    }
    .accessibilityHidden(true)
  }
}

struct NextAlbumCard: View {
  let store: PlayerStore
  let boundary: AlbumBoundary
  private let choices: NextAlbumChoices
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void

  private var expanded: Binding<Bool>?
  @State private var presented = false

  init?(
    store: PlayerStore, boundary: AlbumBoundary, recommendations: AlbumRecommendations,
    isCurrent: @escaping () -> Bool, open: @escaping (MusicItem, Namespace.ID?) -> Void
  ) {
    self.store = store
    self.boundary = boundary
    self.isCurrent = isCurrent
    self.open = open
    guard let choices = NextAlbumChoices(boundary, recommendations: recommendations, store: store) else { return nil }
    self.choices = choices
  }

  var body: some View {
    let album = choices.stopped ? nil : choices.initial
    Group {
      if let expanded, let album = boundary.queued {
        queueCard(album, expanded: expanded)
      } else {
        action(album) { shelf(album) }.pagePadding()
      }
    }
    .modifier(NextAlbumDrawer(
      presented: $presented, store: store, origin: boundary.origin, boundary: boundary,
      choices: choices, isCurrent: isCurrent, open: open, showsQueue: expanded == nil))
  }

  func inQueue(_ binding: Binding<Bool>) -> Self {
    var card = self
    card.expanded = binding
    return card
  }

  private func action<Label: View>(_ album: MusicItem?, @ViewBuilder label: () -> Label) -> some View {
    Button {
      if isCurrent() { presented = true }
    } label: {
      label()
    }
    .albumMenu(album, store: store, browser: store.browser, origin: boundary.origin, action: .init(isCurrent: isCurrent))
    .accessibilityLabel("Next album, " + (album?.title ?? "Stop after this album"))
    .accessibilityValue(choices.action)
    .accessibilityIdentifier("next-album")
  }

  private func shelf(_ album: MusicItem?) -> some View {
    AlbumBar {
      if let album {
        if choices.queued != nil {
          AlbumBarCovers {
            artwork(boundary.album, origin: boundary.origin)
          } next: {
            artwork(album, origin: boundary.origin)
          }
        } else {
          artwork(album, origin: boundary.origin).frame(width: AppSize.mediaRow)
        }
      } else {
        Image(systemName: "stop").font(AppType.identity).frame(width: AppSize.sheetTarget)
      }
    } identity: {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text(choices.queued == nil ? "Next album" : "Queued next")
          .font(AppType.secondary.weight(.semibold)).foregroundStyle(AppColor.supporting)
        if let album {
          MusicIdentityLabel(title: album.title, subtitle: discoveryCaption(album), context: .album(album.id))
        } else {
          MusicIdentityLabel(title: "Stop after this album", subtitle: boundary.album.title)
        }
      }
    }
  }

  private func queueCard(_ album: MusicItem, expanded: Binding<Bool>) -> some View {
    HStack(spacing: 0) {
      Button {
        if isCurrent() { presented = true }
      } label: {
        HStack(spacing: AppSpacing.group) {
          artwork(album, origin: boundary.origin).frame(width: AppSize.trackCover)
          VStack(alignment: .leading, spacing: AppSpacing.hair) {
            Text("Next album").font(AppType.secondary.bold()).foregroundStyle(AppColor.supporting)
            MusicIdentityLabel(title: album.title, subtitle: discoveryCaption(album), context: .album(album.id))
          }
        }.frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .accessibilityIdentifier("next-album")
      Button { expanded.wrappedValue.toggle() } label: {
        Image(systemName: expanded.wrappedValue ? "chevron.up" : "chevron.down")
          .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
      }
      .accessibilityLabel(expanded.wrappedValue ? "Collapse next album" : "Show next album tracks")
      .accessibilityIdentifier("queue-expand-album")
    }
    .buttonStyle(.plain)
    .padding(.vertical, AppSpacing.compact)
    .padding(.leading, AppSpacing.group)
    .background(AppColor.subdued, in: .rect(cornerRadius: AppRadius.album))
  }

  private func artwork(_ album: MusicItem, origin: PlaybackOrigin) -> some View {
    CatalogCover(store: store, item: album, origin: origin, cornerRadius: AppRadius.tile)
  }
}

extension AlbumBoundary {
  func matches(_ albums: [MusicItem]) -> Bool {
    albums.count == 2 && album.id == albums.first?.id && queued?.id == albums.last?.id
  }
}

private struct PairActions {
  let playback: AlbumPairState
  let play: () -> Void
  let enqueue: () -> Void
}

extension View {
  @MainActor func nextAlbumDrawer(isPresented: Binding<Bool>, pair: FeaturedPair) -> some View {
    let discovery = pair.discovery
    let albums = pair.feature.albums
    let store = discovery.store
    let state = pair.playback
    let boundary = store.albumBoundary(origin: discovery.origin, recommendations: discovery.recommendations)
    let live = boundary.flatMap { $0.matches(albums) ? $0 : nil }
    let choices = live.flatMap {
      NextAlbumChoices($0, recommendations: discovery.recommendations, store: store)
    } ?? NextAlbumChoices(proposing: albums)
    return modifier(NextAlbumDrawer(
      presented: isPresented, store: store, origin: discovery.origin, boundary: live,
      choices: choices, isCurrent: discovery.isCurrent, open: discovery.open,
      pair: PairActions(
        playback: store.outputBusy ? .loading : state,
        play: { pair.toggle(state) }, enqueue: { pair.enqueue(next: false) })))
  }
}

private struct NextAlbumDrawer: ViewModifier {
  @Environment(\.dynamicTypeSize) private var typeSize
  @Binding var presented: Bool
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let boundary: AlbumBoundary?
  let choices: NextAlbumChoices?
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  var showsQueue = true
  var pair: PairActions?

  private enum Destination {
    case album(MusicItem)
    case queue
  }
  @State private var destination: Destination?

  private var current: Bool {
    guard let origin, isCurrent() else { return false }
    return store.playbackOrigin(library: origin.library) == origin
  }

  private var visible: Binding<Bool> {
    Binding(get: { presented && choices != nil && origin != nil }, set: { presented = $0 })
  }

  func body(content: Content) -> some View {
    content
      .sheet(isPresented: visible, onDismiss: navigate) {
        if let choices, let origin {
          NextAlbumSheet(
            choices: choices,
            cover: { CatalogCover(store: store, item: $0, origin: origin, cornerRadius: AppRadius.tile) },
            open: { selection in
              destination = .album(selection)
              presented = false
            },
            viewQueue: showsQueue && boundary != nil ? {
              destination = .queue
              presented = false
            } : nil,
            pair: pair,
            apply: { album in
              guard let boundary, !Task.isCancelled, current else { throw AlbumContinuationError.queueChanged }
              try await store.setNextAlbum(album, at: boundary)
            })
          .dynamicTypeSize(typeSize)
        }
      }
      .onChange(of: origin, invalidate)
      .onChange(of: boundary?.id, invalidate)
      .onChange(of: boundary?.membership, invalidate)
      .onChange(of: choices?.current.id, invalidate)
      .onChange(of: choices?.proposal?.id, invalidate)
  }

  private func invalidate() {
    destination = nil
    presented = false
  }

  private func navigate() {
    defer { destination = nil }
    guard current else { return }
    switch destination {
    case .album(let item): open(item, nil)
    case .queue: store.openQueue()
    case nil: break
    }
  }
}

private extension NextAlbumChoices {
  init?(proposing albums: [MusicItem]) {
    guard albums.count == 2 else { return nil }
    self.init(current: albums[0], same: nil, related: [], proposal: albums[1])
  }

  @MainActor init?(_ boundary: AlbumBoundary, recommendations: AlbumRecommendations, store: PlayerStore) {
    self.init(boundary, recommendations: recommendations)
    guard initial != nil else { return nil }
    switch store.sleepTimerEnd {
    case .song: timer = "The sleep timer stops playback after this song."
    case .album: timer = "The sleep timer stops playback after the current album."
    case nil:
      if store.sleepTimerDeadline != nil { timer = "The sleep timer may stop playback earlier." }
    }
  }

  init(_ boundary: AlbumBoundary, recommendations: AlbumRecommendations) {
    if boundary.fixed {
      self.init(current: boundary.album, same: nil, related: [], queued: boundary.queued, fixed: true)
      return
    }
    let options = recommendations.next(after: boundary.album)
    var same = options.sameArtist.first
    var related = options.related
    if let queued = boundary.queued {
      if options.sameArtist.contains(where: { $0.id == queued.id }) {
        same = queued
      } else if !related.contains(where: { $0.id == queued.id }) {
        related.insert(queued, at: 0)
      }
    }
    self.init(
      current: boundary.album, same: same, related: related, queued: boundary.queued,
      stopped: boundary.decision != nil && boundary.queued == nil)
  }
}

private struct NextAlbumChoices {
  let current: MusicItem
  let same: MusicItem?
  let related: [MusicItem]
  var queued: MusicItem?
  var proposal: MusicItem?
  var fixed = false
  var stopped = false
  var timer: String?

  var initial: MusicItem? { proposal ?? queued ?? related.first ?? same }
  var action: String { stopped ? "Change" : queued == nil ? "Choose" : "Queued" }
}

private struct NextAlbumSheet<Record: View>: View {
  let choices: NextAlbumChoices
  let records: [MusicItem]
  let cover: (MusicItem) -> Record
  let open: (MusicItem) -> Void
  let viewQueue: (() -> Void)?
  let pair: PairActions?
  let apply: (MusicItem?) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var focused: MusicItem?
  @State private var stopped: Bool
  @State private var saving = false
  @State private var errorText: String?

  init(
    choices: NextAlbumChoices, @ViewBuilder cover: @escaping (MusicItem) -> Record,
    open: @escaping (MusicItem) -> Void, viewQueue: (() -> Void)?,
    pair: PairActions? = nil, apply: @escaping (MusicItem?) async throws -> Void
  ) {
    self.choices = choices
    if choices.fixed, let queued = choices.queued {
      records = [queued]
    } else {
      records = choices.same.map { [$0] + choices.related } ?? choices.related
    }
    self.cover = cover
    self.open = open
    self.viewQueue = viewQueue
    self.pair = pair
    self.apply = apply
    _focused = State(initialValue: choices.initial)
    _stopped = State(initialValue: choices.stopped)
  }

  private var selection: MusicItem? { stopped ? nil : focused }
  private var unchanged: Bool {
    if let selection { return selection.id == choices.queued?.id }
    return choices.stopped
  }

  private var action: String {
    if unchanged { return viewQueue == nil ? "Open album" : "View queue" }
    if stopped { return "Stop after this album" }
    return choices.queued == nil ? "Queue album" : "Replace queued album"
  }

  var body: some View {
    ScrollView {
      VStack(spacing: AppSpacing.group) {
        header.pagePadding()
        if let focused {
          if choices.fixed || choices.proposal != nil {
            recordsInOrder(focused).pagePadding().disabled(saving)
          } else {
            covers.disabled(saving)
            VStack(spacing: 0) {
              identity(focused).pagePadding()
              if records.count > 1 { dots(focused) }
              stop.pagePadding()
            }.disabled(saving)
          }
          if let errorText {
            Text(errorText).font(AppType.notice).foregroundStyle(AppColor.supporting).pagePadding()
          }
          Group {
            if let pair { pairButtons(pair) } else { primaryAction(focused) }
          }
          .padding(.top, AppSpacing.compact)
          .pagePadding()
        }
      }
      .padding(.vertical, AppSpacing.block)
    }
    .scrollBounceBehavior(.basedOnSize)
    .selectionHaptic(trigger: selection?.id)
    .tint(AppColor.tint)
    .fittedDrawer()
    .task(id: saving) {
      guard saving else { return }
      do {
        try await apply(selection)
        if !Task.isCancelled { dismiss() }
      } catch {
        guard !Task.isCancelled else { return }
        errorText = error.localizedDescription
        saving = false
      }
    }
  }

  private var header: some View {
    HStack(spacing: AppSpacing.compact) {
      Text("Next album").font(AppType.identity).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      MusicSheetClose(title: "Close", symbol: AppSymbol.close, identifier: "next-album-close")
        .controlGlass(in: .circle, interactive: true)
    }
  }

  private func recordsInOrder(_ next: MusicItem) -> some View {
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(spacing: AppSpacing.group))
      : AnyLayout(HStackLayout(alignment: .top, spacing: AppSpacing.block))
    return VStack(spacing: AppSpacing.block) {
      layout {
        record(choices.current, label: choices.proposal == nil ? "Current album" : "First")
        record(next, label: choices.proposal == nil ? "Queued next" : "Then")
      }
      if let timer = choices.timer {
        Text(timer)
          .font(AppType.primary).foregroundStyle(AppColor.supporting)
          .multilineTextAlignment(.center)
          .accessibilityIdentifier("next-album-outcome")
      }
    }
  }

  private func record(_ album: MusicItem, label: String) -> some View {
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(HStackLayout(spacing: AppSpacing.group))
      : AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.compact))
    return Button { open(album) } label: {
      layout {
        cover(album).aspectRatio(1, contentMode: .fit)
          .frame(maxWidth: typeSize.isAccessibilitySize ? AppSize.mediaRow : AppSize.featuredCover)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(label).font(AppType.secondary.weight(.semibold)).foregroundStyle(AppColor.tint)
          Text(album.title).font(AppType.section)
          if !album.artist.isEmpty {
            Text(album.artist).font(AppType.notice).foregroundStyle(AppColor.supporting)
          }
        }
        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("\(label), \(album.title), \(album.artist)")
    .accessibilityHint("Open album")
    .accessibilityIdentifier("next-album-cover-" + album.id)
  }

  private func pairButtons(_ pair: PairActions) -> some View {
    let busy = pair.playback == .loading
    let stacked = typeSize.isAccessibilitySize
    let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
    return layout {
      Button {
        pair.play()
        dismiss()
      } label: {
        actionLabel(pair.playback.actionTitle, symbol: pair.playback == .playing ? "pause.fill" : "play.fill")
          .opacity(busy ? 0 : 1)
          .overlay { if busy { ProgressView() } }
      }
      .disabled(busy)
      .accessibilityLabel(busy ? "Loading albums" : pair.playback.actionTitle)
      .accessibilityIdentifier("next-album-play")
      if stacked {
        Divider().padding(.horizontal, AppSpacing.group)
      } else {
        Divider().frame(height: AppSpacing.roomy)
      }
      Button {
        if let viewQueue {
          viewQueue()
        } else {
          pair.enqueue()
          dismiss()
        }
      } label: {
        if viewQueue != nil {
          actionLabel("View queue", symbol: "music.note.list")
        } else {
          actionLabel("Queue both", symbol: "text.badge.plus")
        }
      }
      .disabled(busy && viewQueue == nil)
      .accessibilityIdentifier(viewQueue != nil ? "next-album-view" : "next-album-queue")
    }
    .buttonStyle(.plain)
    .background(AppColor.subdued, in: .rect(cornerRadius: stacked ? AppRadius.panel : AppRadius.pill))
  }

  private func actionLabel(_ title: String, symbol: String) -> some View {
    ViewThatFits(in: .horizontal) {
      Label(title, systemImage: symbol).fixedSize()
      Text(title).multilineTextAlignment(.center)
    }
    .font(AppType.control)
    .padding(AppSpacing.compact)
    .frame(maxWidth: .infinity, minHeight: AppSize.sheetTarget)
    .contentShape(.rect)
  }

  private func primaryAction(_ album: MusicItem) -> some View {
    Button {
      if unchanged {
        if let viewQueue { viewQueue() } else { open(album) }
      } else {
        saving = true
      }
    } label: {
      HStack(spacing: AppSpacing.compact) {
        if unchanged && viewQueue != nil { Image(systemName: "music.note.list") }
        Text(action).font(AppType.control)
      }
      .frame(maxWidth: .infinity)
      .opacity(saving ? 0 : 1)
      .overlay { if saving { ProgressView().tint(AppColor.onTint) } }
    }
    .buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(AppColor.onTint).disabled(saving)
    .accessibilityLabel(action)
    .accessibilityIdentifier(unchanged ? "next-album-view" : "next-album-apply")
  }

  private func select(_ album: MusicItem) {
    focused = album
    stopped = false
    errorText = nil
  }

  private func choose(_ album: MusicItem) {
    withAnimation(reduced ? nil : AppMotion.reveal) { select(album) }
  }

  private var position: Binding<String?> {
    Binding(get: { focused?.id }) { id in
      guard !saving, let id, id != focused?.id, let album = records.first(where: { $0.id == id }) else { return }
      select(album)
    }
  }

  private var covers: some View {
    let side = AppSize.featuredCover
    let motion = !reduced
    return GeometryReader { box in
      ScrollView(.horizontal) {
        LazyHStack(spacing: AppSpacing.block) {
          ForEach(records) { album in
            let active = album.id == selection?.id
            Button {
              if active { open(album) } else { choose(album) }
            } label: {
              cover(album).frame(width: side, height: side)
            }
            .buttonStyle(.plain)
            .accessibilityLabel((active ? "Open " : "Select ") + album.title)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("next-album-cover-" + album.id)
            .scrollTransition(.interactive.threshold(.centered), axis: .horizontal) { content, phase in
              content
                .scaleEffect(phase.isIdentity || !motion ? 1 : AppMotion.peripheralScale)
                .opacity(phase.isIdentity ? 1 : AppMotion.peripheralOpacity)
            }
          }
        }
        .scrollTargetLayout()
      }
      .contentMargins(.horizontal, max(0, (box.size.width - side) / 2), for: .scrollContent)
      .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne, anchor: .center))
      .scrollPosition(id: position, anchor: .center)
      .scrollIndicators(.hidden)
      .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
      .accessibilityIdentifier("next-album-covers")
    }
    .frame(height: side)
    .opacity(stopped ? 0.5 : 1)
  }

  private func identity(_ album: MusicItem) -> some View {
    let source = album.id == choices.queued?.id ? "Queued next"
      : album.id == choices.same?.id ? "Same artist" : "Related artist"
    let caption = [album.artist, source].filter { !$0.isEmpty }.joined(separator: " · ")
    return VStack(spacing: AppSpacing.detail) {
      Text(album.title).font(AppType.section)
      Text(caption).font(AppType.primary).foregroundStyle(AppColor.supporting)
      Text("After " + choices.current.title).font(AppType.notice).foregroundStyle(AppColor.supporting)
      if album.id == choices.queued?.id, !stopped, let timer = choices.timer {
        Text(timer).font(AppType.notice).foregroundStyle(AppColor.supporting)
          .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
      }
    }
    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
    .multilineTextAlignment(.center)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("next-album-caption")
    .textSwap(album.id)
  }

  private func dots(_ album: MusicItem) -> some View {
    let index = records.firstIndex(where: { $0.id == album.id }) ?? 0
    let limit = 5
    let start = max(0, min(index - limit / 2, records.count - limit))
    return HStack(spacing: 0) {
      ForEach(records.dropFirst(start).prefix(limit)) { record in
        let active = record.id == selection?.id
        Button { choose(record) } label: {
          Circle().fill(.primary.opacity(active ? 1 : 0.3))
            .frame(width: AppSpacing.compact, height: AppSpacing.compact)
            .frame(width: AppSize.sheetTarget, height: AppSize.sheetTarget)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Select " + record.title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("next-album-dot-" + record.id)
      }
    }
  }

  private var stop: some View {
    Button {
      stopped.toggle()
      errorText = nil
    } label: {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: "stop")
        Text("Stop after this album").multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        Image(systemName: stopped ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(stopped ? AppColor.tint : AppColor.supporting)
      }
      .font(AppType.primary)
      .frame(minHeight: AppSize.target)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(stopped ? .isSelected : [])
    .accessibilityIdentifier("next-album-stop")
  }
}
