import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class GameCollection {
  enum Phase {
    case opening, empty
    case ready(PickedFolder?, GameDirectory)
    case disconnected
  }
  private(set) var phase = Phase.opening
  private(set) var operation: Task<Void, Never>?
  var warning: String?
  var term = ""
  var searchAll = false
  var layout = MediaLayout.grid
  var format: String?

  func open(_ selected: PickedFolder? = nil, access: CatalogSnapshotAccess?) {
    operation?.cancel()
    operation = Task {
      do {
        let folder: PickedFolder
        if let selected {
          folder = selected
        } else if let access, let catalog = try await access.storage.gameCatalog(access) {
          let directory = await catalog.directory()
          try Task.checkCancellation()
          phase = .ready(nil, directory)
          return
        } else if let access, let data = try await access.storage.gamesFolder(access) {
          folder = try await PickedFolder.restore(data)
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
            if selected != nil { try await access.storage.saveGameCatalog(nil, access: access) }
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

  func importCatalog(_ url: URL, access: CatalogSnapshotAccess?) {
    operation?.cancel()
    operation = Task {
      do {
        let catalog = try await GameCatalog.read(url)
        try Task.checkCancellation()
        if let access {
          try await access.storage.saveGameCatalog(catalog, access: access)
          try await access.storage.saveGamesFolder(nil, access: access)
        }
        let directory = await catalog.directory()
        try Task.checkCancellation()
        reset()
        phase = .ready(nil, directory)
      } catch {
        if !Task.isCancelled {
          warning = "Couldn’t import this catalog. Choose a Jukebox catalog JSON file."
        }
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
        if let access {
          try await access.storage.saveGamesFolder(nil, access: access)
          try await access.storage.saveGameCatalog(nil, access: access)
        }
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
  let model: GameCollection
  let page: MediaTab
  let access: CatalogSnapshotAccess?
  var sample = false
  let focused: FocusState<Bool>.Binding
  var body: some View {
    let opening = if case .opening = model.phase { true } else { false }
    let ready = if case .ready = model.phase { true } else { false }
    Group {
      switch model.phase {
      case .opening:
        GameShelfPlaceholder(page: page)
      case .empty, .disconnected:
        let disconnected = if case .disconnected = model.phase { true } else { false }
        ContentUnavailableView {
          Label(
            disconnected ? "Collection unavailable" : "Your games", systemImage: "gamecontroller")
        } description: {
          Text(
            disconnected
              ? "Reconnect the drive in Files and try again, or choose another folder."
              : "Import a game catalog from your computer to browse without copying discs. For local games, choose a folder in Files."
          )
        } actions: {
          if disconnected { Button("Retry") { model.open(access: access) } }
          GameSourceActions(model: model, access: access)
          if sample,
            let folder = Bundle.main.resourceURL?.appending(path: "Fixtures/Sample collection")
          {
            Button("Browse sample folder") { model.open(PickedFolder(folder), access: nil) }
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
      }
    }
    .revealAfterLoading(waiting: opening, populated: ready)
    .background(AppColor.canvas)
    .navigationBarTitleDisplayMode(.inline)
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

struct GameSourceActions: View {
  let model: GameCollection
  let access: CatalogSnapshotAccess?
  @State private var picking = false
  @State private var importing = false

  var body: some View {
    Group {
      if case .ready(let folder, _) = model.phase {
        Menu {
          Button("Import catalog", systemImage: "square.and.arrow.down") { importing = true }
          Button("Choose folder", systemImage: "folder") { picking = true }
          Button(
            folder == nil ? "Forget catalog" : "Forget folder",
            systemImage: "folder.badge.minus", role: .destructive
          ) {
            model.forget(access)
          }
        } label: {
          MusicUtilityLabel(title: "Collection options", symbol: "ellipsis")
        }
        .menuStyle(.button).buttonStyle(MusicButtonStyle())
        .accessibilityLabel("Collection options")
      } else {
        VStack {
          Button("Import catalog", systemImage: "square.and.arrow.down") { importing = true }
            .buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(AppColor.onTint)
          DisclosureGroup("Create a catalog") {
            Text(
              "On your computer, run the game catalog tool from the Jukebox repository. Transfer the JSON file to Files or iCloud Drive."
            )
            .font(AppType.notice)
            Text("python3 -m tools.game_catalog Games > games.json").font(AppType.notice.monospaced())
              .textSelection(.enabled)
          }
          Button("Choose folder", systemImage: "folder.badge.plus") { picking = true }
            .accessibilityIdentifier("games-choose")
        }
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      switch result {
      case .success(let url): model.importCatalog(url, access: access)
      case .failure(let error):
        if (error as NSError).code != NSUserCancelledError {
          model.warning = "Couldn’t open this catalog."
        }
      }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url): model.open(PickedFolder(url), access: access)
      case .failure(let error):
        if (error as NSError).code != NSUserCancelledError {
          model.warning = "Couldn’t open this folder."
        }
      }
    }
  }
}
