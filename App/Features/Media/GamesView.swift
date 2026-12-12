import SwiftUI
import UniformTypeIdentifiers

final class GameFolder: Sendable {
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

@MainActor @Observable final class GameCollection {
  enum Phase {
    case opening, empty
    case ready(GameFolder, GameDirectory)
    case disconnected
  }
  private(set) var phase = Phase.opening
  private(set) var operation: Task<Void, Never>?
  var warning: String?
  var term = ""
  var searchAll = false
  var layout = MediaLayout.grid
  var format: String?

  func open(_ selected: GameFolder? = nil, access: CatalogSnapshotAccess?) {
    operation?.cancel()
    operation = Task {
      do {
        let folder: GameFolder
        if let selected {
          folder = selected
        } else if let access, let data = try await access.storage.gamesFolder(access) {
          folder = try await GameFolder.restore(data)
        } else {
          if !Task.isCancelled {
            reset()
            phase = .empty
          }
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
        if case .ready(_, let previous) = phase, previous.url != listing.url { reset() }
        phase = .ready(folder, listing)
      } catch {
        if !Task.isCancelled { phase = .disconnected }
      }
    }
  }

  private func reset() {
    term = ""
    format = nil
    searchAll = false
  }

  func forget(_ access: CatalogSnapshotAccess?) {
    operation?.cancel()
    operation = Task {
      do {
        if let access { try await access.storage.saveGamesFolder(nil, access: access) }
        if !Task.isCancelled {
          reset()
          phase = .empty
        }
      } catch {
        if !Task.isCancelled { warning = "Couldn’t forget this folder. Try again." }
      }
    }
  }
}

struct GamesView: View {
  @Bindable var model: GameCollection
  let page: MediaTab
  let access: CatalogSnapshotAccess?
  var sample = false
  let focused: FocusState<Bool>.Binding
  @State private var picking = false

  var body: some View {
    Group {
      switch model.phase {
      case .opening:
        GameShelfPlaceholder()
      case .empty, .disconnected:
        let disconnected = if case .disconnected = model.phase { true } else { false }
        ContentUnavailableView {
          Label(disconnected ? "Folder unavailable" : "Your games", systemImage: "gamecontroller")
        } description: {
          Text(
            disconnected
              ? "Reconnect the drive in Files and try again, or choose another folder."
              : "Choose a folder of games or disc images. For a network drive, open Files, tap Browse, then ••• and Connect to Server."
          )
        } actions: {
          if disconnected { Button("Retry") { model.open(access: access) } }
          Button("Choose folder", systemImage: "folder.badge.plus") { picking = true }
            .buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
            .accessibilityIdentifier("games-choose")
          if sample,
            let folder = Bundle.main.resourceURL?.appending(path: "Fixtures/Sample collection")
          {
            Button("Browse sample folder") { model.open(GameFolder(folder), access: nil) }
              .accessibilityIdentifier("games-sample")
          }
          if disconnected { Button("Forget folder", role: .destructive) { model.forget(access) } }
        }
      case .ready(let folder, let directory):
        GameShelf(directory: directory, model: model, page: page, focused: focused)
          .id(directory.url)
          .refreshable {
            model.open(folder, access: access)
            await model.operation?.value
          }
          .toolbar {
            Menu("Folder options", systemImage: "ellipsis") {
              Button("Choose folder", systemImage: "folder") { picking = true }
              Button("Forget folder", systemImage: "folder.badge.minus", role: .destructive) {
                model.forget(access)
              }
            }
          }
      }
    }
    .background(MusicUI.canvas)
    .navigationBarTitleDisplayMode(.inline)
    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url): model.open(GameFolder(url), access: access)
      case .failure(let error):
        if (error as NSError).code != NSUserCancelledError {
          model.warning = "Couldn’t open this folder."
        }
      }
    }
    .alert(
      "Games",
      isPresented: Binding(get: { model.warning != nil }, set: { if !$0 { model.warning = nil } })
    ) {
      Button("OK") {}
    } message: {
      Text(model.warning ?? "")
    }
    .onAppear { if case .opening = model.phase { model.open(access: access) } }
  }

}
