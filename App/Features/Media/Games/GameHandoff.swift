import SwiftUI

struct Subfolder: View {
  let url: URL
  @State private var model = GameCollection()
  @FocusState private var focused: Bool
  @State private var state = Phase.loading
  @State private var attempt = 0

  private enum Phase {
    case loading
    case ready(GameDirectory)
    case failed
  }

  var body: some View {
    let loading = if case .loading = state { true } else { false }
    let ready = if case .ready = state { true } else { false }
    Group {
      switch state {
      case .loading:
        GameShelfPlaceholder()
      case .ready(let directory):
        GameShelf(
          directory: directory, model: model, page: .library, focused: $focused, nested: true
        )
        .searchable(text: $model.term, prompt: "Search this folder")
        .refreshable { await load() }
      case .failed:
        ContentUnavailableView {
          Label("Folder unavailable", systemImage: "folder.badge.questionmark")
        } description: {
          Text("Reconnect the drive in Files or go back to the previous folder.")
        } actions: {
          Button("Retry") { attempt += 1 }
        }
      }
    }
    .revealAfterLoading(waiting: loading, populated: ready)
    .navigationTitle(url.lastPathComponent)
    .navigationBarTitleDisplayMode(.inline)
    .task(id: attempt) {
      if case .ready = state { return }
      state = .loading
      await load()
    }
  }

  private func load() async {
    do {
      let listing = try await GameDirectory.read(url)
      if !Task.isCancelled { state = .ready(listing) }
    } catch {
      if !Task.isCancelled { state = .failed }
    }
  }
}

struct GameShelfPlaceholder: View {
  var body: some View {
    VStack(spacing: 20) {
      ForEach(0..<5) { _ in
        HStack(spacing: 14) {
          MusicSkeleton(radius: 10).frame(width: 46, height: 46)
          VStack(alignment: .leading) {
            MusicSkeleton().frame(height: 16)
            MusicSkeleton().frame(width: 100, height: 12)
          }
        }
      }
      Spacer()
    }.padding().accessibilityElement(children: .ignore).accessibilityLabel("Opening folder")
  }
}

extension GameFile {
  var summary: String {
    [system, format, bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }]
      .compactMap { $0 }.joined(separator: " · ")
  }
}

struct GameHandoff: View {
  let file: GameFile
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 16) {
          Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(MusicUI.tint)
          VStack(spacing: 5) {
            Text(file.title).font(.title2.bold())
            Text(file.summary).font(.subheadline).foregroundStyle(.secondary)
          }
          if let url = file.url {
            Text(
              "Choose a compatible emulator in the share sheet. Opening a game from a network drive may copy the entire file to this device."
            )
            .font(.callout).foregroundStyle(.secondary)
            ShareLink(
              item: url,
              preview: SharePreview(file.title, image: Image(systemName: "opticaldisc"))
            ) {
              Label("Open in…", systemImage: "square.and.arrow.up")
            }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
          } else {
            Text(
              "This catalog contains titles only. Run your game on a computer with Sunshine, then pair Moonlight on this device. Connect a controller in Bluetooth settings."
            )
            .font(.callout).foregroundStyle(.secondary)
            Link(
              "Moonlight on the App Store",
              destination: URL(string: "https://apps.apple.com/app/id1000551566")!)
          }
        }.multilineTextAlignment(.center).padding(.horizontal, 24).padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      .navigationTitle(file.url == nil ? "Game details" : "Game file")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
            .accessibilityIdentifier("game-close")
        }
      }
    }
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
  }
}
