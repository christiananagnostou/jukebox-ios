import SwiftUI

enum ToastMessage: Equatable, Identifiable {
  enum Confirmation: Equatable {
    case playlist(UUID)
    case queue(PlayerStore.QueueAddition)
  }

  struct Pending: Equatable {
    let confirmation: Confirmation
    let deadline: ContinuousClock.Instant

    init(_ confirmation: Confirmation, voiceOver: Bool, now: ContinuousClock.Instant = .now) {
      self.confirmation = confirmation
      deadline = now.advanced(by: .seconds(voiceOver ? 10 : 4))
    }
  }

  case confirmation(Confirmation)
  case playback(id: UUID)
  case error(String, id: UUID)
  case download(String, id: UUID)

  var id: UUID {
    switch self {
    case .confirmation(.queue(let addition)): addition.revision
    case .confirmation(.playlist(let id)), .playback(let id), .error(_, let id), .download(_, let id): id
    }
  }

  @MainActor static func current(
    in store: PlayerStore, pending: Pending? = nil, now: ContinuousClock.Instant = .now
  ) -> Self? {
    guard store.pendingSignOut == nil else { return nil }
    if let error = store.visibleError {
      return store.canRetryPlaybackError ? .playback(id: error.id) : .error(error.message, id: error.id)
    }
    if let downloads = store.downloads, let message = downloads.failure {
      return .download(message, id: downloads.failureID)
    }
    guard let pending, now < pending.deadline, store.active != nil else { return nil }
    if case .queue(let addition) = pending.confirmation, store.macSelected || store.lastAddition != addition { return nil }
    return .confirmation(pending.confirmation)
  }

  var title: String {
    switch self {
    case .confirmation(.playlist): "Added to playlist"
    case .confirmation(.queue(let addition)): addition.next ? "Queued next" : "Added to queue"
    case .playback: "Couldn’t play this track"
    case .error(let message, _), .download(let message, _): message
    }
  }

  var interactive: Bool {
    if case .confirmation(.queue(let addition)) = self { return addition.canUndo }
    return isError
  }

  var style: ToastStyle {
    switch self {
    case .confirmation: .confirmation
    case .playback: .recovery
    case .error, .download: .error
    }
  }

  var isError: Bool { style != .confirmation }

  @MainActor func dismissError(in store: PlayerStore) {
    guard Self.current(in: store) == self else { return }
    switch self {
    case .playback, .error: store.dismissError()
    case .download: store.downloads?.clearFailure()
    case .confirmation: break
    }
  }

  @MainActor func retry(in store: PlayerStore) {
    guard case .playback = self, Self.current(in: store) == self, !store.outputBusy else { return }
    store.play()
  }
}

struct ConfirmationLifetime: ViewModifier {
  let store: PlayerStore
  @Binding var pending: ToastMessage.Pending?
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.scenePhase) private var scene

  func body(content: Content) -> some View {
    content
      .onChange(of: store.lastAddition) { _, addition in
        if let addition, scene == .active {
          pending = .init(.queue(addition), voiceOver: voiceOver)
        } else if case .queue = pending?.confirmation {
          pending = nil
        }
      }
      .onChange(of: store.browser?.scope) { pending = nil }
      .onChange(of: scene) { if scene != .active { pending = nil } }
      .task(id: pending) {
        guard let pending else { return }
        do { try await Task.sleep(until: pending.deadline, clock: .continuous) } catch { return }
        if !Task.isCancelled, self.pending == pending { self.pending = nil }
      }
  }
}

struct ToastOverlay: View {
  let store: PlayerStore
  @Binding var pending: ToastMessage.Pending?
  var edge: VerticalEdge = .bottom
  @Environment(\.playlistPicker) private var picker
  @Environment(\.pageFooterTop) private var footerTop
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.scenePhase) private var scene

  private var current: ToastMessage? {
    ToastMessage.current(in: store, pending: pending)
  }

  var body: some View {
    let message = current
    let atTop = edge == .top || message?.style == .recovery
    let offset = atTop ? -AppSpacing.compact : AppSpacing.compact
    ZStack {
      if let message {
        Group {
          if edge == .bottom, message.style == .recovery {
            toast(message)
              .padding(.top, AppBar.height + AppSpacing.compact)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          } else if edge == .bottom, let footerTop {
            GeometryReader { area in
              let inset = max(0, area.frame(in: .global).maxY - footerTop)
              toast(message).padding(.bottom, inset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
          } else {
            toast(message)
          }
        }
        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: offset)))
      }
    }
    .animation(reduced ? nil : AppMotion.reveal, value: message != nil)
    .onChange(of: picker?.saved) { _, id in
      if let id, scene == .active { pending = .init(.playlist(id), voiceOver: voiceOver) }
    }
    .onChange(of: message, initial: true) {
      if let message, voiceOver { AccessibilityNotification.Announcement(message.title).post() }
    }
  }

  private func dismiss(_ message: ToastMessage) {
    guard current == message else { return }
    if message.isError { message.dismissError(in: store) } else { pending = nil }
  }

  private func toast(_ message: ToastMessage) -> some View {
    AppToast(title: message.title, style: message.style, dismiss: { dismiss(message) }) {
      switch message {
      case .confirmation(.queue(let addition)) where addition.canUndo:
        Button {
          guard current == message else { return }
          store.undoAddition(addition)
        } label: {
          ToastActionLabel(title: "Undo")
        }
        .disabled(store.outputBusy)
        .accessibilityIdentifier("queue-undo")
      case .playback:
        Button { message.retry(in: store) } label: {
          ToastActionLabel(title: "Retry")
        }
        .disabled(store.outputBusy)
        .accessibilityIdentifier("player-playback-retry")
      default: EmptyView()
      }
    }
    .id(message.id)
    .pagePadding()
    .padding(.top, edge == .top ? AppSpacing.compact : 0)
    .padding(.bottom, AppBar.spacing)
    .allowsHitTesting(message.interactive)
  }
}

#if DEBUG
  private struct PlaybackFailurePreview: View {
    @State private var store = PlayerStore.preview()
    var player = false
    var switchToMac = false

    var body: some View {
      let catalog = FixtureCatalog.preview()
      AppRoot(store: store, fixture: catalog)
        .task {
          var failing = catalog
          failing.playbackRetry = .init()
          let desktop = switchToMac
            ? LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture()) : nil
          await desktop?.restore()
          await store.enterFixture(service: failing, desktop: desktop)
          await store.browser?.loadLibraries()
          guard !Task.isCancelled else { return }
          store.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
          store.showPlayer = player
          if let desktop, let invitation = DesktopInvitation(DesktopFixture.invitation) {
            try? await DevelopmentAcceptance.waitForFixture("failed-playback") { store.phase == .failed }
            guard !Task.isCancelled else { return }
            await desktop.pair(invitation, catalog: store.transferCatalog)
          }
        }
    }
  }

  #Preview("Playback failure — Now Playing over the artwork") {
    PlaybackFailurePreview(player: true).preferredColorScheme(.dark)
  }

  #Preview("Playback failure — Home with the player closed") {
    PlaybackFailurePreview().preferredColorScheme(.light)
  }

  #Preview("Queue — tap to try Undo above a docked player (study)") {
    QueuePreview(.confirmation, docked: true)
      .environment(\.appTheme, ThemeChoice(preset: .matcha)).preferredColorScheme(.dark)
  }

  #Preview("Playback failure — Queue controls in landscape", traits: .landscapeLeft) {
    @Previewable @State var store = PlayerStore.preview()
    PlayerScreen(store: store, panel: .queue)
      .environment(\.appTheme, ThemeChoice(preset: .mochi)).preferredColorScheme(.light)
      .task {
        var fixture = FixtureCatalog.preview()
        fixture.playbackRetry = .init()
        await store.enterFixture(service: fixture)
        await store.browser?.loadLibraries()
        store.playItems(CatalogFixtures.tracks(CatalogFixtures.album(0)), library: "fixture-music")
      }
  }

  #Preview("Now Playing — Mac takes over after a phone failure") {
    PlaybackFailurePreview(player: true, switchToMac: true)
  }

  #Preview("Playback failure — Now Playing, large text and RTL") {
    PlaybackFailurePreview(player: true).preferredColorScheme(.dark)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif
