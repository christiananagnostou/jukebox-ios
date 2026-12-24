import AVKit
import SwiftUI

struct MediaDetail: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let store: PlayerStore
  var space: MediaSpace?
  @State private var selection: MediaResumePoint?
  @State private var resume: Double?
  @State private var tone: ArtworkTone?
  @State private var film: ViewingSession?
  @State private var confirmClear = false
  @State private var clearing = false
  @State private var clearFailed = false
  @Environment(\.dynamicTypeSize) private var size
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.scenePhase) private var scene

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        let hero =
          size.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.group))
          : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.block))
        hero {
          MediaCover(
            item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3.0,
            radius: 12
          ) { tone = $0 }
          .frame(width: size.isAccessibilitySize ? 108 : 128)
          .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
          VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Text(item.title).font(AppType.identity).accessibilityAddTraits(.isHeader)
            if !item.subtitle.isEmpty {
              Text(item.subtitle).font(AppType.primary).foregroundStyle(.secondary)
            }
            if let rating = item.rating, rating > 0 {
              MediaRating(rating: rating)
            }
            if !item.genres.isEmpty {
              Text(item.genres.prefix(3).joined(separator: " · "))
                .font(AppType.primary).foregroundStyle(.secondary)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
        if let fraction = point.fraction, fraction > 0 {
          Gauge(value: fraction) { Text("Progress") }.gaugeStyle(.linearCapacity).labelsHidden()
            .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
        }
        controls
        if film?.state == .failed {
          Text("The video couldn’t start. Check the connection to your server and try again.")
            .font(AppType.primary).foregroundStyle(.secondary)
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
        if let overview = item.overview, !overview.isEmpty {
          Text(overview).font(AppType.body).lineSpacing(3).textSelection(.enabled)
        }
      }.padding(20).frame(maxWidth: 640).frame(maxWidth: .infinity)
    }
    .background { ArtworkToneGradient(tone: tone).background(AppColor.canvas).ignoresSafeArea() }
    .navigationBarTitleDisplayMode(.inline)
    .fullScreenCover(item: $selection) { start in
      ListeningView(item: item, artwork: artwork, store: store, start: start, finish: update)
    }
    .background {
      if let film, film.state == .ready {
        FullScreenFilm(session: film) {
          if self.film === film { closeFilm() }
        }
      }
    }
    .onChange(of: scene) { _, phase in
      if phase == .background { film?.recordPosition(item, access: access) }
    }
    .onChange(of: store.playbackRequested) { _, requested in
      if requested { closeFilm() }
    }
    .onDisappear { if film?.state != .ready { closeFilm() } }

    .confirmationDialog(
      "Clear progress on this device?", isPresented: $confirmClear, titleVisibility: .visible
    ) {
      Button("Clear progress", role: .destructive) {
        clearing = true
        Task {
          defer { clearing = false }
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
      let saved = try? await access.storage.resumePosition(item, access: access)
      if !Task.isCancelled, resume == nil { resume = saved ?? item.resume }
    }
  }

  private var controls: some View {
    HStack(spacing: AppSpacing.compact) {
      if let film, film.state == .preparing {
        Label("Opening movie", systemImage: "play.fill")
          .symbolEffect(.pulse, isActive: !reduced).font(AppType.section)
        Spacer()
        Button("Cancel", systemImage: "xmark", action: closeFilm)
          .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
      } else {
        Button {
          play(point)
        } label: {
          Label(film?.state == .failed ? "Retry playback" : playTitle, systemImage: "play.fill")
            .frame(maxWidth: .infinity).font(AppType.section)
        }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(AppColor.onTint)
          .accessibilityIdentifier("media-play")
        if point.seconds > 0 {
          Button("Start over", systemImage: "arrow.counterclockwise") {
            play(MediaResumePoint(0, duration: item.duration))
          }.labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
            .accessibilityIdentifier("media-restart")
          Menu {
            Button("Clear progress", systemImage: "gobackward", role: .destructive) {
              confirmClear = true
            }
          } label: {
            MusicUtilityLabel(title: "Progress options", symbol: "ellipsis")
          }.accessibilityIdentifier("progress-options")
        }
      }
    }
    .disabled((resume == nil && access != nil) || clearing)
    .animation(reduced ? nil : .smooth(duration: 0.2), value: film?.state == .preparing)
  }

  private var point: MediaResumePoint {
    MediaResumePoint(resume ?? item.resume, duration: item.duration)
  }

  private var playTitle: String {
    if point.seconds > 0 { return "Resume at " + musicClockText(point.seconds) }
    return item.kind == .audioBook ? "Listen" : "Play"
  }

  private func play(_ start: MediaResumePoint) {
    if item.kind == .audioBook {
      selection = start
      return
    }
    closeFilm()
    let session = ViewingSession()
    film = session
    session.start(item, at: start, service: artwork.service, store: store)
  }

  private func closeFilm() {
    guard let session = film else { return }
    film = nil
    if let position = session.close(item, access: access) { update(position) }
  }

  private func update(_ position: Double) {
    resume = position
    space?.setLocalPosition(position, for: item)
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

private struct ListeningView: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let store: PlayerStore
  let start: MediaResumePoint
  let finish: (Double) -> Void
  @Environment(\.scenePhase) private var scenePhase
  @State private var session = ViewingSession()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button("Close player", systemImage: "xmark") { dismiss() }
          .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
          .accessibilityIdentifier("media-close")
        Text("Audiobook").font(AppType.section)
        Spacer()
      }.padding(.horizontal, AppSpacing.block).padding(.vertical, 6)
      Group {
        switch session.state {
        case .preparing:
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: 14).frame(maxWidth: 300)
        case .failed:
          ContentUnavailableView {
            Label("Playback interrupted", systemImage: "play.slash")
          } description: {
            Text("Check the connection and that Jellyfin can play this format.")
          } actions: {
            Button("Try again") {
              session.start(item, at: start, service: artwork.service, store: store)
            }
          }
        case .ready:
          AudiobookPlayer(item: item, artwork: artwork, player: session.player)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .background(.black).preferredColorScheme(.dark)
    .onAppear { session.start(item, at: start, service: artwork.service, store: store) }
    .onChange(of: scenePhase) { _, phase in
      if phase == .background { session.recordPosition(item, access: store.mediaStorage) }
    }
    .onDisappear {
      if let position = session.close(item, access: store.mediaStorage) { finish(position) }
    }
    .onChange(of: store.playbackRequested) { _, music in if music { dismiss() } }
  }
}
