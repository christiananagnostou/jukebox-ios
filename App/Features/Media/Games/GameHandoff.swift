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

#if DEBUG
  #Preview("Games — opening the folder list") { GameShelfPlaceholder() }
#endif

struct GameShelfPlaceholder: View {
  private static let emptyCatalog = GameDirectory(url: nil, folders: [], games: [])
  var page = MediaTab.library

  var body: some View {
    VStack(spacing: 0) {
      if page == .home {
        GameCollectionHeader(directory: Self.emptyCatalog).redacted(reason: .placeholder)
        ShelfTitle(title: "Games", showsChevron: false).redacted(reason: .placeholder)
      } else {
        Skeleton(radius: AppSize.target / 2).frame(height: AppSize.target)
          .padding(.bottom, AppSpacing.compact)
      }
      ForEach(0..<5) { _ in
        HStack(spacing: AppSpacing.group) {
          Skeleton(radius: AppRadius.panel).frame(width: 48, height: 48)
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Skeleton().frame(height: 16)
            Skeleton().frame(width: 100, height: 12)
          }
        }.padding(.bottom, AppSpacing.group)
      }
      Spacer()
    }.pagePadding().padding(.top, AppSpacing.detail)
      .accessibilityElement(children: .ignore).accessibilityLabel("Opening folder")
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
        VStack(spacing: AppSpacing.block) {
          Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(AppColor.tint)
          VStack(spacing: AppSpacing.detail) {
            Text(file.title).font(AppType.identity)
            Text(file.summary).font(AppType.primary).foregroundStyle(.secondary)
          }
          if let url = file.url {
            Text(
              "Choose a compatible emulator in the share sheet. Opening a game from a network drive may copy the entire file to this device."
            )
            .font(AppType.primary).foregroundStyle(.secondary)
            ShareLink(
              item: url,
              preview: SharePreview(file.title, image: Image(systemName: "opticaldisc"))
            ) {
              Label("Open in…", systemImage: "square.and.arrow.up")
            }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(AppColor.onTint)
          } else {
            Text(
              "This catalog contains titles only. Run your game on a computer with Sunshine, then pair Moonlight on this device. Connect a controller in Bluetooth settings."
            )
            .font(AppType.primary).foregroundStyle(.secondary)
            Link(
              "Moonlight on the App Store",
              destination: URL(string: "https://apps.apple.com/app/id1000551566")!)
          }
        }.multilineTextAlignment(.center).padding(.horizontal, AppSpacing.section).padding(.bottom, AppSpacing.section)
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
