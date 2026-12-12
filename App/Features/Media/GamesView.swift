import SwiftUI
import UniformTypeIdentifiers

private final class GameFolder: Sendable {
  let url: URL
  private let scoped: Bool

  init(_ url: URL) {
    self.url = url
    scoped = url.startAccessingSecurityScopedResource()
  }

  deinit {
    if scoped { url.stopAccessingSecurityScopedResource() }
  }

  @concurrent static func restore(_ bookmark: Data) async throws -> GameFolder {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark, options: [.withoutUI],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    return GameFolder(url)
  }

  @concurrent func bookmark() async throws -> Data {
    try url.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
  }
}

struct GamesView: View {
  let access: CatalogSnapshotAccess?
  var sample = false
  private enum Phase {
    case opening, empty
    case ready(GameFolder, GameDirectory)
    case disconnected
  }
  @State private var phase = Phase.opening
  @State private var picking = false
  @State private var operation: Task<Void, Never>?
  @State private var warning: String?

  var body: some View {
    Group {
      switch phase {
      case .opening:
        GameShelfPlaceholder()
      case .empty, .disconnected:
        let disconnected = if case .disconnected = phase { true } else { false }
        ContentUnavailableView {
          Label(disconnected ? "Folder unavailable" : "Your games", systemImage: "gamecontroller")
        } description: {
          Text(
            disconnected
              ? "Reconnect the drive in Files and try again, or choose another folder."
              : "Choose a folder of games or disc images. For a network drive, open Files, tap Browse, then ••• and Connect to Server."
          )
        } actions: {
          if disconnected { Button("Retry") { open() } }
          Button("Choose folder", systemImage: "folder.badge.plus") { picking = true }
            .buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
            .accessibilityIdentifier("games-choose")
          if sample,
            let folder = Bundle.main.resourceURL?.appending(path: "Fixtures/Sample collection")
          {
            Button("Browse sample folder") { open(GameFolder(folder)) }
              .accessibilityIdentifier("games-sample")
          }
          if disconnected { Button("Forget folder", role: .destructive) { forget() } }
        }
      case .ready(let folder, let directory):
        GameShelf(directory: directory, showFolderName: true)
          .id(directory.url)
          .refreshable {
            open(folder)
            await operation?.value
          }
          .toolbar {
            Menu("Folder options", systemImage: "ellipsis") {
              Button("Choose folder", systemImage: "folder") { picking = true }
              Button("Forget folder", systemImage: "folder.badge.minus", role: .destructive) {
                forget()
              }
            }
          }
      }
    }
    .background(MusicUI.canvas)
    .navigationTitle("Games").navigationBarTitleDisplayMode(.inline)
    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url): open(GameFolder(url))
      case .failure(let error):
        if (error as NSError).code != NSUserCancelledError {
          warning = "Couldn’t open this folder."
        }
      }
    }
    .alert(
      "Games", isPresented: Binding(get: { warning != nil }, set: { if !$0 { warning = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(warning ?? "")
    }
    .onAppear { if case .opening = phase { open() } }
    .onDisappear { operation?.cancel() }
  }

  private func open(_ selected: GameFolder? = nil) {
    operation?.cancel()
    operation = Task {
      do {
        let folder: GameFolder
        if let selected {
          folder = selected
        } else if let access, let data = try await access.storage.gamesFolder(access) {
          folder = try await GameFolder.restore(data)
        } else {
          if !Task.isCancelled { phase = .empty }
          return
        }
        let listing = try await GameDirectory.read(folder.url)
        try Task.checkCancellation()
        if let access {
          do {
            let bookmark = try await folder.bookmark()
            try Task.checkCancellation()
            try await access.storage.saveGamesFolder(bookmark, access: access)
          } catch {
            if !Task.isCancelled {
              warning = "Choose this folder again next time. Files couldn’t save access."
            }
          }
        }
        try Task.checkCancellation()
        phase = .ready(folder, listing)
      } catch {
        if !Task.isCancelled { phase = .disconnected }
      }
    }
  }

  private func forget() {
    operation?.cancel()
    operation = Task {
      do {
        if let access { try await access.storage.saveGamesFolder(nil, access: access) }
        if !Task.isCancelled { phase = .empty }
      } catch {
        if !Task.isCancelled { warning = "Couldn’t forget this folder. Try again." }
      }
    }
  }
}
