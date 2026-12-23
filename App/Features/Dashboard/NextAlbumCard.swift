import SwiftUI

#if DEBUG
  #Preview("Next album — related, silent") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        title: CatalogFixtures.album(0).title,
        same: CatalogFixtures.album(6), related: [CatalogFixtures.album(1), CatalogFixtures.album(2)]),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
      }, open: { _ in }, apply: { _, _ in }
    )
    .preferredColorScheme(.dark)
  }

  #Preview("Next album — pair, large text and RTL") {
    NextAlbumSheet(
      choices: NextAlbumChoices(
        title: CatalogFixtures.album(0).title, same: nil, related: [],
        queued: CatalogFixtures.album(2), fixed: true, introduce: true),
      cover: { album in
        CoverArt(data: nil, demo: true, fallbackTitle: album.title, cornerRadius: AppRadius.tile)
      }, open: { _ in }, apply: { _, _ in }
    )
    .environment(\.dynamicTypeSize, .accessibility1)
    .environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct NextAlbumCard: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let recommendations: AlbumRecommendations
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void

  struct InQueue {
    let boundary: AlbumBoundary
    @Binding var expanded: Bool
  }
  var queue: InQueue?
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var presented: AlbumBoundary?
  @State private var destination: MusicItem?

  var body: some View {
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    if let boundary = queue?.boundary ?? store.albumBoundary(origin: origin, recommendations: recommendations) {
      let choices = choices(for: boundary)
      if choices.hasOptions {
        Group {
          if let queue {
            queueCard(queue)
          } else {
            shelf(boundary, choices: choices)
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
    }
  }

  private func shelf(_ boundary: AlbumBoundary, choices: NextAlbumChoices) -> some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      ShelfTitle(title: "Next album", showsChevron: false)
      Button {
        if isCurrent() { presented = boundary }
      } label: {
        HStack(spacing: AppSpacing.group) {
          if let album = choices.initial {
            NextRecord(album: album) { artwork(album, origin: boundary.origin) }
          } else {
            Image(systemName: "opticaldisc").font(.title2).frame(width: AppSize.sheetTarget)
            MusicIdentityLabel(title: "Stop after this album", subtitle: boundary.album.title)
          }
          if !typeSize.isAccessibilitySize {
            Text(choices.action).font(AppType.notice).foregroundStyle(.secondary).textSwap(choices.action)
          }
          Image(systemName: "chevron.forward").font(AppType.secondary.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .padding(AppSpacing.group)
        .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Next album, " + (choices.initial?.title ?? "Stop after this album"))
      .accessibilityValue(choices.action)
      .accessibilityIdentifier("next-album")
    }
    .pagePadding()
  }

  private func queueCard(_ queue: InQueue) -> some View {
    let next = queue.boundary.queued
    return HStack(spacing: 0) {
      Button {
        if isCurrent() { presented = queue.boundary }
      } label: {
        HStack(spacing: AppSpacing.group) {
          if let album = next {
            artwork(album, origin: queue.boundary.origin).frame(width: AppSize.trackCover)
            VStack(alignment: .leading, spacing: 2) {
              Text("Next album").font(AppType.support.bold()).foregroundStyle(.secondary)
              MusicIdentityLabel(title: album.title, subtitle: discoveryCaption(album), context: .album(album.id))
            }
          } else {
            Image(systemName: "plus").frame(width: AppSize.target)
            MusicIdentityLabel(title: "Choose next album", subtitle: "Stop after this album")
            Image(systemName: "chevron.forward").foregroundStyle(.secondary)
          }
        }.frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .accessibilityIdentifier("next-album")
      if next != nil {
        Button { queue.expanded.toggle() } label: {
          Image(systemName: queue.expanded ? "chevron.up" : "chevron.down")
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }
        .accessibilityLabel(queue.expanded ? "Collapse next album" : "Show next album tracks")
        .accessibilityIdentifier("queue-expand-album")
      }
    }
    .buttonStyle(.plain)
    .padding(.vertical, AppSpacing.compact)
    .padding(.leading, AppSpacing.group)
    .padding(.trailing, next == nil ? AppSpacing.group : 0)
    .background(.primary.opacity(0.08), in: .rect(cornerRadius: AppRadius.album))
  }

  private func artwork(_ album: MusicItem, origin: PlaybackOrigin) -> some View {
    CatalogCover(store: store, item: album, origin: origin, cornerRadius: AppRadius.tile)
  }

  private func choices(for boundary: AlbumBoundary) -> NextAlbumChoices {
    let options = recommendations.next(after: boundary.album)
    var same = options.sameArtist.first
    var related = options.related
    if let queued = boundary.queued, !boundary.fixed {
      if options.sameArtist.contains(where: { $0.id == queued.id }) {
        same = queued
      } else if !related.contains(where: { $0.id == queued.id }) {
        related.insert(queued, at: 0)
      }
    }
    return NextAlbumChoices(
      title: boundary.album.title, same: same, related: related, queued: boundary.queued,
      fixed: boundary.fixed, stopped: boundary.decision != nil && boundary.queued == nil,
      introduce: boundary.decision?.introduce == true)
  }
}

private struct NextRecord<Cover: View>: View {
  let album: MusicItem
  @ViewBuilder let cover: () -> Cover
  var body: some View {
    HStack(spacing: AppSpacing.group) {
      cover().frame(width: AppSize.trackCover + AppSpacing.block)
      MusicIdentityLabel(title: album.title, subtitle: discoveryCaption(album), context: .album(album.id))
    }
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
  var initial: MusicItem? { stopped ? nil : queued ?? related.first ?? same }
  var hasOptions: Bool { queued != nil || same != nil || !related.isEmpty }
  var action: String { stopped ? "Change" : queued == nil ? "Choose" : "Queued" }
}

private struct NextAlbumSheet<Record: View>: View {
  let choices: NextAlbumChoices
  let cover: (MusicItem) -> Record
  let open: (MusicItem) -> Void
  let apply: (MusicItem?, Bool) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var selection: MusicItem?
  @State private var introduce: Bool
  @State private var saving = false
  @State private var errorText: String?
  @State private var height: CGFloat = 480

  init(
    choices: NextAlbumChoices, @ViewBuilder cover: @escaping (MusicItem) -> Record,
    open: @escaping (MusicItem) -> Void, apply: @escaping (MusicItem?, Bool) async throws -> Void
  ) {
    self.choices = choices
    self.cover = cover
    self.open = open
    self.apply = apply
    _selection = State(initialValue: choices.initial)
    _introduce = State(initialValue: choices.introduce)
  }

  private var action: String {
    guard let selection else { return "Stop after this album" }
    return selection.id == choices.queued?.id ? "Keep queued" : "Queue album"
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        HStack(spacing: AppSpacing.compact) {
          Text("Next album").font(AppType.identity).accessibilityAddTraits(.isHeader)
          Spacer()
          MusicSheetClose(title: "Close", symbol: "xmark", identifier: "next-album-close")
            .glassEffect(.regular.interactive(), in: .circle)
        }
        if choices.fixed, let queued = choices.queued {
          Text("\(queued.title) follows \(choices.title) in your queue.")
            .font(AppType.primary).foregroundStyle(.secondary)
        } else {
          Text("Choose one record to follow \(choices.title).")
            .font(AppType.primary).foregroundStyle(.secondary)
          options.disabled(saving)
        }
        if let selection { preview(selection).disabled(saving) }
        if let errorText {
          Text(errorText).font(AppType.notice).foregroundStyle(.secondary)
        }
        Button { saving = true } label: {
          Label(action, systemImage: "checkmark").font(AppType.section)
            .frame(maxWidth: .infinity, minHeight: AppSize.target)
            .opacity(saving ? 0 : 1)
            .overlay { if saving { ProgressView().tint(AppColor.onTint) } }
        }
        .buttonStyle(.borderedProminent).foregroundStyle(AppColor.onTint).disabled(saving)
        .accessibilityIdentifier("next-album-apply")
      }
      .pagePadding().padding(.vertical, AppSpacing.block)
      .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .selectionHaptic(trigger: selection?.id)
    .tint(AppColor.tint)
    .presentationBackground(AppColor.canvas)
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
    .presentationDragIndicator(.visible)
    .task(id: saving) {
      guard saving else { return }
      do {
        try await apply(selection, introduce)
        if !Task.isCancelled { dismiss() }
      } catch {
        guard !Task.isCancelled else { return }
        errorText = error.localizedDescription
        saving = false
      }
    }
  }

  private var options: some View {
    VStack(spacing: 0) {
      choice("Stop after this album", symbol: "opticaldisc", id: "stop", album: nil)
      if let same = choices.same {
        Divider()
        choice("Same artist", symbol: "person", id: "same", album: same, caption: same.title)
      }
      if let related = choices.related.first(where: { $0.id == selection?.id }) ?? choices.related.first {
        Divider()
        choice("Related artist", symbol: "link", id: "related", album: related, caption: related.artist)
      }
    }
    .padding(.horizontal, AppSpacing.group)
    .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
  }

  private func choice(
    _ title: String, symbol: String, id: String, album: MusicItem?, caption: String? = nil
  ) -> some View {
    let selected = selection?.id == album?.id
    return Button {
      selection = album
      errorText = nil
    } label: {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: symbol).frame(width: AppSpacing.section)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(title).font(AppType.control)
          if let caption { Text(caption).font(AppType.secondary).foregroundStyle(.secondary) }
        }
        Spacer()
        if selected { Image(systemName: "checkmark").font(AppType.control) }
      }
      .multilineTextAlignment(.leading)
      .padding(.vertical, AppSpacing.compact).frame(minHeight: AppSize.sheetTarget)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("next-album-" + id)
  }

  @ViewBuilder private func preview(_ album: MusicItem) -> some View {
    HStack(spacing: AppSpacing.group) {
      Button { open(album) } label: {
        NextRecord(album: album) { cover(album) }
      }
      .buttonStyle(.plain).accessibilityLabel("Open " + album.title)
      if !choices.fixed, choices.related.count > 1,
        let index = choices.related.firstIndex(where: { $0.id == album.id })
      {
        Button {
          selection = choices.related[(index + 1) % choices.related.count]
          errorText = nil
        } label: {
          Image(systemName: "arrow.triangle.2.circlepath")
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.circle)
        }
        .accessibilityLabel("Another related album").accessibilityIdentifier("next-album-other")
      }
    }
    .padding(AppSpacing.group)
    .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
    Toggle(isOn: $introduce) {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Introduce the next album").font(AppType.control)
        Text("Say the title and artist once, between albums.").font(AppType.secondary).foregroundStyle(.secondary)
      }
    }
    .tint(AppColor.switchOn)
    .accessibilityIdentifier("next-album-introduction")
    if introduce {
      Text("“\(AlbumContinuation.announcement(album))”").font(AppType.notice).foregroundStyle(.secondary)
    }
  }
}
