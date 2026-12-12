import AVKit
import SwiftUI

struct MediaDetail: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let store: PlayerStore
  @State private var selection: MediaResumePoint?
  @State private var resume: Double?
  @State private var tone: ArtworkTone?

  var body: some View {
    ScrollView {
      VStack(spacing: 18) {
        MediaCover(
          item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3.0, radius: 12
        ) { tone = $0 }
        .frame(maxWidth: 234).shadow(color: .black.opacity(0.17), radius: 15, y: 9)
        VStack(spacing: 6) {
          Text(item.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
          if !item.subtitle.isEmpty {
            Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
          }
        }.multilineTextAlignment(.center)
        VStack(spacing: 10) {
          if let fraction = point.fraction, fraction > 0 {
            Gauge(value: fraction) { Text("Progress") }
              .gaugeStyle(.linearCapacity).labelsHidden()
              .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0))))
              .frame(maxWidth: 234)
          }
          Button {
            selection = point
          } label: {
            Label(playTitle, systemImage: "play.fill").font(.headline).padding(.horizontal, 10)
          }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
            .accessibilityIdentifier("media-play")
          if point.seconds > 0 {
            Button("Start over", systemImage: "arrow.counterclockwise") {
              selection = MediaResumePoint(0, duration: item.duration)
            }
            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            .accessibilityIdentifier("media-restart")
          }
        }
        .disabled(resume == nil && access != nil)
        if let overview = item.overview, !overview.isEmpty {
          Text(overview).font(.body).lineSpacing(3).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }.padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
    }
    .background {
      ArtworkToneGradient(tone: tone).background(MusicUI.canvas).ignoresSafeArea()
    }
    .navigationBarTitleDisplayMode(.inline)
    .fullScreenCover(item: $selection) { start in
      MediaPlayerView(item: item, artwork: artwork, store: store, start: start) { value in
        resume = value
      }
    }
    .task(id: item.id) {
      guard resume == nil, let access else { return }
      let saved = try? await access.storage.mediaPosition(item.id, access: access)
      if !Task.isCancelled, resume == nil { resume = saved ?? item.resume }
    }
  }

  private var point: MediaResumePoint {
    MediaResumePoint(resume ?? item.resume, duration: item.duration)
  }

  private var playTitle: String {
    if point.seconds > 0, let time = listeningTime(point.seconds) { return "Resume at \(time)" }
    return item.kind == .audioBook ? "Listen" : "Play"
  }
}

struct MediaPlayerView: View {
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
        Text(item.kind == .audioBook ? "Audiobook" : item.title).font(.headline).lineLimit(1)
        Spacer()
      }.padding(.horizontal, 16).padding(.vertical, 6)
      ZStack {
        switch session.state {
        case .preparing:
          VStack(spacing: 20) {
            MediaCover(
              item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3,
              radius: 14
            )
            .frame(maxWidth: item.kind == .audioBook ? 300 : 180)
            Text(item.title).font(.title2.bold()).lineLimit(2)
          }
          .padding(20)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Preparing \(item.title)")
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
          if item.kind == .audioBook {
            AudiobookPlayer(item: item, artwork: artwork, player: session.player)
          } else {
            VideoPlayer(player: session.player)
              .accessibilityIdentifier("media-player")
          }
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
