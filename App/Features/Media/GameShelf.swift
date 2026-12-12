import SwiftUI

struct GameShelf: View {
  let directory: GameDirectory
  var showFolderName = false
  @State private var search = ""
  @State private var selection: GameFile?

  var body: some View {
    let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let folders = directory.folders.filter {
      term.isEmpty || $0.lastPathComponent.localizedStandardContains(term)
    }
    let files = directory.games.filter { term.isEmpty || $0.title.localizedStandardContains(term) }
    List {
      if !folders.isEmpty {
        Section("Folders") {
          ForEach(folders, id: \.self) { folder in
            NavigationLink {
              Subfolder(url: folder)
            } label: {
              Label(folder.lastPathComponent, systemImage: "folder")
                .frame(minHeight: 44)
            }
          }
        }
      }
      if !files.isEmpty {
        Section {
          ForEach(files) { file in
            Button {
              selection = file
            } label: {
              HStack(spacing: 14) {
                Image(systemName: "opticaldisc").font(.title2).foregroundStyle(MusicUI.tint)
                  .frame(width: 46, height: 46).background(
                    MusicUI.quiet, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                  Text(file.title).font(.headline).foregroundStyle(.primary)
                  Text(file.summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "ellipsis").foregroundStyle(.secondary)
              }.contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Show file size and opening options")
          }
        } header: {
          if showFolderName { Text(directory.url.lastPathComponent).textCase(nil) }
        }
      }
    }
    .listStyle(.plain)
    .overlay {
      if files.isEmpty && folders.isEmpty {
        if term.isEmpty {
          ContentUnavailableView(
            "No games here", systemImage: "opticaldisc",
            description: Text("Choose a folder with disc images or subfolders."))
        } else {
          ContentUnavailableView.search(text: term)
        }
      }
    }
    .searchable(text: $search, prompt: "Search this folder")
    .scrollDismissesKeyboard(.interactively)
    .sheet(item: $selection) { file in
      GameHandoff(file: file)
    }
  }
}

private struct Subfolder: View {
  let url: URL
  @State private var state = Phase.loading
  @State private var attempt = 0

  private enum Phase {
    case loading
    case ready(GameDirectory)
    case failed
  }

  var body: some View {
    Group {
      switch state {
      case .loading:
        GameShelfPlaceholder()
      case .ready(let directory):
        GameShelf(directory: directory)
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
  fileprivate var summary: String {
    [format, bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }]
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
          Text(
            "Choose a compatible emulator in the share sheet. Opening a game from a network drive may copy the entire file to this device."
          )
          .font(.callout).foregroundStyle(.secondary)
          ShareLink(
            item: file.url,
            preview: SharePreview(file.title, image: Image(systemName: "opticaldisc"))
          ) {
            Label("Open in…", systemImage: "square.and.arrow.up")
          }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
        }.multilineTextAlignment(.center).padding(.horizontal, 24).padding(.bottom, 24)
      }
      .scrollBounceBehavior(.basedOnSize)
      .navigationTitle("Game file").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("game-close")
        }
      }
    }
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
  }
}
