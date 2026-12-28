import SwiftUI

#if DEBUG
  #Preview("Next album — Cover Flow, related") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        title: CatalogFixtures.album(0).title,
        same: CatalogFixtures.album(6), related: [CatalogFixtures.album(1), CatalogFixtures.album(2)]),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, apply: { _, _ in }
    )
    .preferredColorScheme(.dark)
  }

  #Preview("Next album — Cover Flow, stopped on a narrow phone") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        title: CatalogFixtures.album(0).title,
        same: CatalogFixtures.album(6), related: (1...5).map { CatalogFixtures.album($0) },
        stopped: true),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, apply: { _, _ in }
    )
    .frame(width: 320)
  }

  #Preview("Next album — pair, large text and RTL") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        title: CatalogFixtures.album(0).title, same: nil, related: [],
        queued: CatalogFixtures.album(2), fixed: true, introduce: true),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
          .hueRotation(.degrees(Double(album.title.utf8.count * 19)))
      }, open: { _ in }, apply: { _, _ in }
    )
    .environment(\.dynamicTypeSize, .accessibility1)
    .environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct NextAlbumCard: View {
  let store: PlayerStore
  let boundary: AlbumBoundary
  private let choices: NextAlbumChoices
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void

  private var expanded: Binding<Bool>?
  @State private var presented: AlbumBoundary?
  @State private var destination: MusicItem?

  init?(
    store: PlayerStore, boundary: AlbumBoundary, recommendations: AlbumRecommendations,
    isCurrent: @escaping () -> Bool, open: @escaping (MusicItem, Namespace.ID?) -> Void
  ) {
    self.store = store
    self.boundary = boundary
    self.isCurrent = isCurrent
    self.open = open
    choices = NextAlbumChoices(boundary, recommendations: recommendations)
    guard choices.hasOptions else { return nil }
  }

  var body: some View {
    Group {
      if let expanded, let album = boundary.queued {
        queueCard(album, expanded: expanded)
      } else {
        shelf(choices)
      }
    }
    .sheet(item: $presented, onDismiss: {
      defer { destination = nil }
      if let destination, isCurrent() { open(destination, nil) }
    }) { snapshot in
      NextAlbumSheet(
        choices: choices, cover: { artwork($0, origin: snapshot.origin) },
        open: { selection in
          destination = selection
          presented = nil
        },
        apply: { album, announce in
          guard isCurrent() else { throw AlbumContinuationError.queueChanged }
          try await store.setNextAlbum(album, at: snapshot, announce: announce)
        })
    }
    .onChange(of: boundary.id) { presented = nil }
  }

  func inQueue(_ binding: Binding<Bool>) -> Self {
    var card = self
    card.expanded = binding
    return card
  }

  private func shelf(_ choices: NextAlbumChoices) -> some View {
    let album = choices.stopped ? nil : choices.initial
    return Button {
      if isCurrent() { presented = boundary }
    } label: {
      HStack(spacing: AppSpacing.group) {
        if let album {
          artwork(album, origin: boundary.origin).frame(width: AppSize.trackCover + AppSpacing.block)
        } else {
          Image(systemName: "stop").font(AppType.identity).frame(width: AppSize.sheetTarget)
        }
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text("Next album").font(AppType.secondary).foregroundStyle(AppColor.supporting)
          if let album {
            MusicIdentityLabel(title: album.title, subtitle: discoveryCaption(album), context: .album(album.id))
          } else {
            MusicIdentityLabel(title: "Stop after this album", subtitle: boundary.album.title)
          }
        }
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting)
      }
      .padding(AppSpacing.group)
      .themePanel(radius: AppRadius.panel)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Next album, " + (album?.title ?? "Stop after this album"))
    .accessibilityValue(choices.action)
    .accessibilityIdentifier("next-album")
    .pagePadding()
  }

  private func queueCard(_ album: MusicItem, expanded: Binding<Bool>) -> some View {
    HStack(spacing: 0) {
      Button {
        if isCurrent() { presented = boundary }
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

private extension NextAlbumChoices {
  init(_ boundary: AlbumBoundary, recommendations: AlbumRecommendations) {
    if boundary.fixed {
      self.init(title: boundary.album.title, same: nil, related: [], queued: boundary.queued,
        fixed: true, introduce: boundary.decision?.introduce == true)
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
      title: boundary.album.title, same: same, related: related, queued: boundary.queued,
      stopped: boundary.decision != nil && boundary.queued == nil,
      introduce: boundary.decision?.introduce == true)
  }
}

private struct NextAlbumChoices {
  let title: String
  let same: MusicItem?
  let related: [MusicItem]
  var queued: MusicItem?
  var fixed = false
  var stopped = false
  var introduce = false
  var initial: MusicItem? { queued ?? related.first ?? same }
  var hasOptions: Bool { queued != nil || same != nil || !related.isEmpty }
  var action: String { stopped ? "Change" : queued == nil ? "Choose" : "Queued" }
}

private struct NextAlbumSheet<Record: View>: View {
  let choices: NextAlbumChoices
  let records: [MusicItem]
  let cover: (MusicItem) -> Record
  let open: (MusicItem) -> Void
  let apply: (MusicItem?, Bool) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var focused: MusicItem?
  @State private var stopped: Bool
  @State private var options = false
  @State private var introduce: Bool
  @State private var saving = false
  @State private var errorText: String?
  @State private var height = AppSize.albumSheet

  init(
    choices: NextAlbumChoices, @ViewBuilder cover: @escaping (MusicItem) -> Record,
    open: @escaping (MusicItem) -> Void, apply: @escaping (MusicItem?, Bool) async throws -> Void
  ) {
    self.choices = choices
    if choices.fixed, let queued = choices.queued {
      records = [queued]
    } else {
      records = choices.same.map { [$0] + choices.related } ?? choices.related
    }
    self.cover = cover
    self.open = open
    self.apply = apply
    _focused = State(initialValue: choices.initial)
    _stopped = State(initialValue: choices.stopped)
    _introduce = State(initialValue: choices.introduce)
  }

  private var selection: MusicItem? { stopped ? nil : focused }
  private var action: String {
    guard let selection else { return "Stop after this album" }
    return selection.id == choices.queued?.id ? "Keep queued" : "Queue album"
  }

  var body: some View {
    ScrollView {
      VStack(spacing: AppSpacing.group) {
        header.pagePadding()
        if let focused {
          if options && !stopped { speech(focused).pagePadding().disabled(saving) }
          covers.disabled(saving)
          VStack(spacing: 0) {
            identity(focused).pagePadding()
            if records.count > 1 { dots(focused) }
            if !choices.fixed { stop.pagePadding() }
          }.disabled(saving)
        }
        if let errorText {
          Text(errorText).font(AppType.notice).foregroundStyle(AppColor.supporting).pagePadding()
        }
        Button { saving = true } label: {
          Text(action).font(AppType.section)
            .frame(maxWidth: .infinity, minHeight: AppSize.target)
            .opacity(saving ? 0 : 1)
            .overlay { if saving { ProgressView().tint(AppColor.onTint) } }
        }
        .buttonStyle(.borderedProminent).foregroundStyle(AppColor.onTint).disabled(saving)
        .accessibilityIdentifier("next-album-apply")
        .pagePadding()
      }
      .padding(.vertical, AppSpacing.block)
      .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .selectionHaptic(trigger: selection?.id)
    .tint(AppColor.tint)
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
    .presentationDragIndicator(.visible)
    .task(id: saving) {
      guard saving else { return }
      do {
        try await apply(selection, selection != nil && introduce)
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
      if !stopped {
        Button { options.toggle() } label: {
          PageActionLabel(title: "Spoken intro options", symbol: AppSymbol.more)
        }
        .buttonStyle(.plain)
        .controlGlass(in: .circle, interactive: true)
        .disabled(saving)
        .accessibilityValue(introduce ? "On" : "Off")
        .accessibilityAddTraits(options ? .isSelected : [])
        .accessibilityIdentifier("next-album-options")
      }
      MusicSheetClose(title: "Close", symbol: AppSymbol.close, identifier: "next-album-close")
        .controlGlass(in: .circle, interactive: true)
    }
  }

  private func speech(_ album: MusicItem) -> some View {
    Toggle(isOn: $introduce) {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Spoken intro").font(AppType.control)
        Text(introduce ? "“\(AlbumContinuation.announcement(album))”" : "Say the title and artist once between albums.")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
    }
    .tint(AppColor.switchOn)
    .accessibilityIdentifier("next-album-introduction")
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
    let source = choices.fixed
      ? "After " + choices.title
      : album.id == choices.same?.id ? "Same artist" : "Related artist"
    let caption = [album.artist, source].filter { !$0.isEmpty }.joined(separator: " · ")
    return VStack(spacing: AppSpacing.detail) {
      Text(album.title).font(AppType.section)
      Text(caption).font(AppType.primary).foregroundStyle(AppColor.supporting)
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
