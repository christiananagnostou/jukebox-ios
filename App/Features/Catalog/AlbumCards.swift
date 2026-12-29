import SwiftUI

extension View {
  @MainActor func albumMenu<Extra: View>(
    _ album: MusicItem?, store: PlayerStore, browser: MusicBrowser?, origin: PlaybackOrigin?,
    action: CatalogAction, @ViewBuilder extra: () -> Extra = { EmptyView() }
  ) -> some View {
    modifier(AlbumMenu(
      album: album, store: store, browser: browser, origin: origin, action: action, extra: extra()))
  }
}

enum AlbumCommand: Equatable {
  case play
  case pause(UUID)
  case resume(UUID)

  var title: String {
    switch self {
    case .play: "Play"
    case .pause: "Pause"
    case .resume: "Resume"
    }
  }

  var playing: Bool {
    if case .pause = self { return true }
    return false
  }

  @MainActor init(_ album: MusicItem, store: PlayerStore, origin: PlaybackOrigin?) {
    self = .play
    guard let origin, let occurrence = store.outputEntry?.id else { return }
    if store.macSelected {
      guard store.macAlbumIsCurrent(album, origin: origin) else { return }
    } else {
      guard let entry = store.current, entry.libraryID == origin.library, entry.track.albumID == album.id else { return }
      if !store.hasRemainingQueue && !store.isPlayingRecord(origin: origin) {
        let contents = store.queueContents
        guard contents.playlistID == nil,
          album.isCurrentRecord(in: contents, at: store.queueIndex, library: origin.library) else { return }
      }
    }
    self = store.outputRequested ? .pause(occurrence) : .resume(occurrence)
  }

  @MainActor func perform(
    _ album: MusicItem, store: PlayerStore, origin: PlaybackOrigin?, selection: PlaybackSelection? = nil
  ) {
    guard let origin, store.playbackOrigin(library: origin.library) == origin,
      !store.outputBusy, !store.isPreparingAlbum(album.id, origin: origin),
      self == Self(album, store: store, origin: origin) else { return }
    if self != .play {
      store.toggleOutput()
    } else if let selection {
      guard selection.origin == origin else { return }
      store.toggleSelection(selection, album: album)
    } else {
      store.playAlbum(album, origin: origin)
    }
  }
}

private struct AlbumMenu<Extra: View>: ViewModifier {
  let album: MusicItem?
  let store: PlayerStore
  let browser: MusicBrowser?
  let origin: PlaybackOrigin?
  let action: CatalogAction
  let extra: Extra
  @Environment(\.playlistPicker) private var playlistPicker
  @State private var pending: Task<Void, Never>?

  func body(content: Content) -> some View {
    content
      .contextMenu { actions }
      .accessibilityActions { actions }
      .onDisappear {
        pending?.cancel()
        pending = nil
      }
  }

  @ViewBuilder private var actions: some View {
    if let album, let origin {
      let command = AlbumCommand(album, store: store, origin: origin)
      Button(command.title + " album", systemImage: command.playing ? "pause.fill" : "play.fill") {
        action.perform { command.perform(album, store: store, origin: origin) }
      }
      .disabled(store.isPreparingAlbum(album.id, origin: origin) || store.outputBusy)
      Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") {
        enqueue(album, origin: origin, next: true)
      }
      Button("Add to queue", systemImage: "text.badge.plus") {
        enqueue(album, origin: origin, next: false)
      }
      if let playlistPicker {
        Button("Add to playlist", systemImage: "music.note.list") {
          withTracks(album, origin: origin) { playlistPicker.present($0.items, from: origin, store: store) }
        }
      }
    }
    extra
  }

  private func enqueue(_ album: MusicItem, origin: PlaybackOrigin, next: Bool) {
    let command = store.playbackCommandIsCurrent()
    let output = store.macSelected
    withTracks(album, origin: origin) { selection in
      guard command(), store.macSelected == output else { return }
      store.enqueueSelection(selection, next: next)
    }
  }

  private func withTracks(
    _ album: MusicItem, origin: PlaybackOrigin, perform: @escaping (PlaybackSelection) -> Void
  ) {
    guard action.isCurrent(), let browser, browser.authorizedLibrary == origin.library,
      store.playbackOrigin(library: origin.library) == origin,
      let detail = browser.detail(album) else { return }
    pending?.cancel()
    pending = Task {
      defer { if !Task.isCancelled { pending = nil } }
      await detail.load()
      guard !Task.isCancelled, action.isCurrent(),
        detail.authorizedLibrary == origin.library,
        store.playbackOrigin(library: origin.library) == origin else { return }
      guard detail.error == nil, let selection = store.playbackSelection(detail.tracks, library: origin.library) else {
        store.showError(detail.error ?? "No tracks are available for this album.")
        return
      }
      action.perform { perform(selection) }
    }
  }
}

private extension EnvironmentValues {
  @Entry var albumScroll: AlbumScroll?
}

private struct AlbumScroll {
  let proxy: ScrollViewProxy
  @Binding var requested: Namespace.ID?
}

struct AlbumScrollReader<Content: View>: View {
  @ViewBuilder let content: (ScrollViewProxy) -> Content
  @State private var requested: Namespace.ID?

  var body: some View {
    ScrollViewReader { proxy in
      content(proxy)
        .environment(\.albumScroll, AlbumScroll(proxy: proxy, requested: $requested))
        .onScrollPhaseChange { _, phase in
          if phase == .interacting { requested = nil }
        }
        .onDisappear { requested = nil }
    }
  }
}

struct AlbumPlaybackControl: View {
  let store: PlayerStore
  let album: MusicItem
  let origin: PlaybackOrigin?
  let action: CatalogAction
  var onArtwork = false
  var caption: Namespace.ID?
  @Environment(\.albumScroll) private var scroll
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Namespace private var control

  var body: some View {
    let preparing = store.isPreparingAlbum(album.id, origin: origin)
    let command = AlbumCommand(album, store: store, origin: origin)
    Button {
      action.perform {
        scroll?.requested = command == .play ? control : nil
        command.perform(album, store: store, origin: origin)
      }
    } label: {
      ArtworkPlayGlyph(preparing: preparing, playing: command.playing, onArtwork: onArtwork)
    }.buttonStyle(.plain)
      .id(control)
      .onChange(of: preparing ? nil : command) {
        guard !preparing, let scroll, scroll.requested == control else { return }
        scroll.requested = nil
        guard command != .play, action.isCurrent() else { return }
        withAnimation(reduced ? nil : AppMotion.feedback) { scroll.proxy.scrollTo(caption ?? control) }
      }
      .disabled(preparing || origin == nil || store.outputBusy)
      .accessibilityLabel(command.title + " " + album.title)
      .accessibilityValue(preparing ? "Preparing" : "")
  }
}

struct AlbumCard: View {
  let store: PlayerStore
  let album: MusicItem
  let browser: MusicBrowser
  let artwork: Namespace.ID
  let open: (MusicItem, Namespace.ID?) -> Void
  let isCurrent: () -> Bool
  var subtitle: String? = nil
  enum Source { case shelf, recommendation }
  var source = Source.shelf
  @Namespace private var caption

  private func showAlbum() {
    if isCurrent() { open(album, artwork) }
  }
  var body: some View {
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      ZStack(alignment: .bottomTrailing) {
        Button(action: showAlbum) {
          CatalogCover(store: store, item: album, origin: origin, cornerRadius: AppRadius.album)
            .overlay {
              RoundedRectangle(cornerRadius: AppRadius.album, style: .continuous)
                .strokeBorder(AppColor.artworkStroke, lineWidth: 0.7)
            }
            .matchedTransitionSource(id: album.id, in: artwork) {
              $0.clipShape(.rect(cornerRadius: AppRadius.album))
            }
            .appShadow(.subtle)
        }
        .buttonStyle(MusicButtonStyle())
        .accessibilityLabel((source == .recommendation ? "Explore album " : "Open ") + album.title)
        .accessibilityIdentifier((source == .recommendation ? "recommended-album-" : "album-artwork-") + album.id)
        AlbumPlaybackControl(
          store: store, album: album, origin: origin, action: .init(isCurrent: isCurrent), onArtwork: true, caption: caption)
          .accessibilityIdentifier((source == .recommendation ? "recommended-transport-" : "album-transport-") + album.id)
      }
      .albumMenu(album, store: store, browser: browser, origin: origin, action: .init(isCurrent: isCurrent))
      Button(action: showAlbum) {
        AlbumCardLabels(
          title: album.title, artist: subtitle ?? album.artist, context: .album(album.id))
      }.buttonStyle(MusicButtonStyle()).accessibilityIdentifier((source == .recommendation ? "recommended-caption-" : "album-caption-") + album.id)
        .id(caption)
    }
  }
}

#if DEBUG
  #Preview("Library — resume an album from its cover or menu") {
    QueuePreview(.library).preferredColorScheme(.light)
  }
  #Preview("Album shelves and genre cards — loading") {
    VStack(spacing: AppSpacing.group) {
      AlbumShelfSkeleton()
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 145))]) {
        ForEach(0..<2) { _ in AlbumCardSkeleton() }
      }.pagePadding()
    }
  }
#endif

struct AlbumCardSkeleton: View {
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Skeleton(radius: AppRadius.album).aspectRatio(1, contentMode: .fit)
      CatalogLoadingLabels(category: .albums, layout: .grid)
    }
  }
}

struct AlbumShelfSkeleton: View {
  var body: some View {
    CardShelf {
      ForEach(0..<3) { _ in
        AlbumCardSkeleton().frame(width: AppSize.musicShelfItem)
      }
    }.allowsHitTesting(false)
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading releases")
  }
}

struct CatalogAlbumRow: View {
  let store: PlayerStore
  let album: MusicItem
  let browser: MusicBrowser
  let artwork: Namespace.ID
  let action: CatalogAction
  let open: (MusicItem, Namespace.ID?) -> Void
  var subtitle: String? = nil

  var body: some View {
    let origin = store.playbackOrigin(library: browser.authorizedLibrary)
    HStack(spacing: AppSpacing.compact) {
      Button {
        action.perform { open(album, artwork) }
      } label: {
        HStack(spacing: AppSpacing.group) {
          CatalogCover(store: store, item: album, origin: origin)
            .catalogRowArtwork(.albums)
            .matchedTransitionSource(id: album.id, in: artwork) {
              $0.clipShape(.rect(cornerRadius: AppRadius.artwork))
            }
          MusicIdentityLabel(
            title: album.title, subtitle: subtitle ?? album.artist, context: .album(album.id))
          Spacer(minLength: 4)
        }.frame(minHeight: MusicCategory.albums.listRowHeight).contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityLabel("Open \(album.title)")
        .albumMenu(album, store: store, browser: browser, origin: origin, action: action)
      AlbumPlaybackControl(store: store, album: album, origin: origin, action: action)
    }
  }
}
