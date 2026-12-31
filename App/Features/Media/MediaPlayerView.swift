import AVKit
import SwiftUI

struct MediaDetail: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let store: PlayerStore
  var space: MediaSpace?
  @State private var resume: Double?
  @State private var film: ViewingSession?
  @State private var confirmClear = false
  @State private var clearing = false
  @State private var clearFailed = false
  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    ScrollView {
      MediaDetailColumn {
        MediaDetailHero(item: item, artwork: artwork, progress: point.fraction) {
          if store.isSample {
            SampleMediaNote()
          } else {
            controls
          }
          if film?.state == .failed {
            Text("The video couldn’t start. Check the connection to your server and try again.")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
          }
          if let space {
            let layout =
              size.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: AppSpacing.block))
            layout {
              MediaFavoriteButton(item: item, space: space, compact: true)
              if MediaMark.played.allows(item.kind) {
                MediaWatchedButton(item: item, space: space, compact: true)
              }
            }.font(AppType.control).buttonStyle(.borderless)
          }
        }
      }.padding(.vertical, AppSpacing.section)
    }
    .pageScrollEdges()
    .themeCanvas()
    .pageHeader()
    .toolbar {
      if point.seconds > 0 {
        ToolbarItem(placement: .topBarTrailing) {
          Menu {
            ClearProgressButton { confirmClear = true }
          } label: {
            PageActionLabel(title: "Progress options", symbol: AppSymbol.more)
          }
          .disabled(controlsDisabled || film?.state == .preparing)
          .accessibilityIdentifier("progress-options")
        }
      }
    }
    .modifier(FilmPresentation(item: item, film: film, store: store) { ending in
      if film === ending { closeFilm() }
    })
    .confirmationDialog(
      "Clear progress on this device?", isPresented: $confirmClear, titleVisibility: .visible
    ) {
      Button("Clear progress", role: .destructive) {
        clearing = true
        Task {
          defer { clearing = false }
          await space?.pendingPositionSave?.value
          do {
            if let access {
              try await access.storage.saveMediaPosition(
                0, item: item.id, library: item.libraryID, access: access)
            }
            update(0)
          } catch { clearFailed = true }
        }
      }
    } message: {
      Text(
        "Removes this title from Continue on this device. Your watched status in Jellyfin stays the same."
      )
    }
    .alert("Couldn’t clear progress", isPresented: $clearFailed) { Button("OK") {} }
    .task(id: item.id) {
      guard resume == nil, let access else { return }
      await space?.pendingPositionSave?.value
      let saved = try? await access.storage.resumePosition(item, access: access)
      if !Task.isCancelled, resume == nil { resume = saved ?? item.resume }
    }
  }

  private var controlsDisabled: Bool { (resume == nil && access != nil) || clearing }

  private var controls: some View {
    MediaDetailActions {
      if let film, film.state == .preparing {
        Label("Opening movie", systemImage: "play.fill")
          .symbolEffect(.pulse, isActive: !reduced).font(AppType.section)
          .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
        Button("Cancel", systemImage: AppSymbol.close, action: closeFilm).labelStyle(.iconOnly)
      } else {
        MediaStartButton(title: film?.state == .failed ? "Retry playback" : playTitle) { play() }
        if point.seconds > 0 {
          MediaRestartButton { play(restart: true) }
        }
      }
    }
    .disabled(controlsDisabled)
    .animation(reduced ? nil : AppMotion.presentation, value: film?.state == .preparing)
  }

  private var point: MediaResumePoint {
    MediaResumePoint(resume ?? item.resume, duration: item.duration)
  }

  private var playTitle: String {
    if point.seconds > 0 { return "Resume at " + musicClockText(point.seconds) }
    return "Play"
  }

  private func play(restart: Bool = false) {
    closeFilm()
    let start = restart ? MediaResumePoint(0, duration: item.duration) : point
    let session = ViewingSession()
    film = session
    session.start(item, at: start, service: artwork.service, store: store, space: space)
  }

  private func closeFilm() {
    guard let session = film else { return }
    film = nil
    session.close(item, store: store, space: space, update: update)
  }

  private func update(_ position: Double) {
    resume = position
    space?.setLocalPosition(position, for: item)
  }
}

struct FilmPresentation: ViewModifier {
  let item: LibraryMedia?
  let film: ViewingSession?
  let store: PlayerStore
  let close: (ViewingSession) -> Void
  @Environment(\.scenePhase) private var scene

  func body(content: Content) -> some View {
    content
      .background {
        if let film, film.state == .ready {
          FullScreenFilm(session: film) { close(film) }
        }
      }
      .onChange(of: scene) { _, phase in
        if phase == .background, let item { film?.recordPosition(item, access: store.mediaStorage) }
      }
      .onChange(of: store.playbackRequested) { _, requested in
        if requested, let film { close(film) }
      }
      .onDisappear { if let film, film.state != .ready { close(film) } }
  }
}

private struct FullScreenFilm: UIViewControllerRepresentable {
  let session: ViewingSession
  let finish: () -> Void

  func makeUIViewController(context: Context) -> Presenter {
    Presenter(session: session, finish: finish)
  }
  func updateUIViewController(_ controller: Presenter, context: Context) {}

  static func dismantleUIViewController(_ controller: Presenter, coordinator: ()) {
    controller.end()
  }

  final class Presenter: UIViewController, @MainActor AVPlayerViewControllerDelegate {
    private let movie = AVPlayerViewController()
    private var finish: (() -> Void)?
    private var presented = false

    init(session: ViewingSession, finish: @escaping () -> Void) {
      self.finish = finish
      super.init(nibName: nil, bundle: nil)
      movie.player = session.player
      movie.delegate = self
      movie.modalPresentationStyle = .fullScreen
      movie.videoGravity = .resizeAspect
      movie.view.accessibilityIdentifier = "media-player"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      if presented {
        if movie.presentingViewController == nil { end() }
      } else {
        presented = true
        present(movie, animated: true) { [weak self] in
          guard let self, self.finish != nil, !self.movie.isBeingDismissed else { return }
          self.movie.player?.play()
        }
      }
    }

    func playerViewController(
      _ playerViewController: AVPlayerViewController,
      willEndFullScreenPresentationWithAnimationCoordinator coordinator:
        any UIViewControllerTransitionCoordinator
    ) {
      coordinator.animate(alongsideTransition: nil) { [weak self] context in
        if !context.isCancelled { self?.end() }
      }
    }

    func end() {
      guard let finish else { return }
      self.finish = nil
      movie.delegate = nil
      movie.player = nil
      if movie.presentingViewController != nil, !movie.isBeingDismissed {
        movie.dismiss(animated: true)
      }
      finish()
    }
  }
}

private struct SampleMediaNote: View {
  var body: some View {
    Text("Connect to your own library to play videos and audiobooks.")
      .font(AppType.primary).foregroundStyle(AppColor.supporting)
      .multilineTextAlignment(.center).padding(.horizontal, AppSpacing.block)
  }
}

struct ListeningView: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let store: PlayerStore
  let start: MediaResumePoint
  let space: MediaSpace
  @Environment(\.scenePhase) private var scenePhase
  @State private var session = ViewingSession()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button("Close player", systemImage: AppSymbol.close) { dismiss() }
          .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
          .accessibilityIdentifier("media-close")
        Text("Audiobook").font(AppType.section)
        Spacer()
      }.padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.inset)
      Group {
        if store.isSample {
          SampleMediaNote()
        } else {
          listening
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .themeCanvas().preferredColorScheme(.dark)
  }

  private var listening: some View {
    Group {
        switch session.state {
        case .preparing:
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: AppRadius.album).frame(maxWidth: AppSize.previewWidth)
        case .failed:
          ContentUnavailableView {
            Label("Playback interrupted", systemImage: "play.slash")
          } description: {
            Text("Check the connection and that Jellyfin can play this format.")
          } actions: {
            Button("Try again") {
              session.start(item, at: start, service: artwork.service, store: store, space: space)
            }
          }
        case .ready:
          AudiobookPlayer(item: item, artwork: artwork, session: session)
        }
    }
    .onAppear { session.start(item, at: start, service: artwork.service, store: store, space: space) }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { session.recordPosition(item, access: store.mediaStorage) }
    }
    .onDisappear {
      session.close(item, store: store, space: space) { space.setLocalPosition($0, for: item) }
    }
    .onChange(of: store.playbackRequested) { _, music in if music { dismiss() } }
  }
}
