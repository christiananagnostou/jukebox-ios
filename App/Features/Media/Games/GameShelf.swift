import SwiftUI

struct GameShelf: View {
  let directory: GameDirectory
  @Bindable var model: GameCollection
  let page: MediaTab
  let focused: FocusState<Bool>.Binding
  var nested = false
  @State private var selection: GameFile?
  @State private var cachedIndex: GameDirectory.SearchIndex?
  @State private var showingFormats = false
  @Environment(\.dynamicTypeSize) private var type

  private var layout: MediaLayout { page == .library ? model.layout : .list }
  private var searching: Bool { page == .search || nested }
  private var includeFolders: Bool { page == .search && model.searchAll }

  var body: some View {
    let index = cachedIndex?.revision == directory.revision ? cachedIndex : nil
    let term = searching ? model.term.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    let folders = term.isEmpty ? directory.folders : directory.folders.filter {
      $0.lastPathComponent.localizedStandardContains(term)
    }
    let games = includeFolders ? directory.games + (index?.games ?? []) : directory.games
    let format = page == .library ? model.format : nil
    let files = term.isEmpty && format == nil ? games : games.filter {
      (term.isEmpty || $0.title.localizedStandardContains(term))
        && (format == nil || format == $0.format)
    }
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 16) {
        if page == .home {
          VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "gamecontroller.fill").font(.largeTitle).foregroundStyle(MusicUI.tint)
            Text(directory.title).font(.title2.bold())
            if directory.url == nil {
              Text("^[\(directory.games.count) game](inflect: true) · Catalog only")
                .font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier(
                  "games-count")
              Text("Play on a streaming host with Moonlight. Disc images stay on the server.")
                .font(.footnote).foregroundStyle(.secondary)
            } else {
              Text(
                "^[\(directory.folders.count) folder](inflect: true) · ^[\(directory.games.count) file](inflect: true)"
              )
              .font(.subheadline).foregroundStyle(.secondary)
            }
          }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(
              LinearGradient(
                colors: [MusicUI.tint.opacity(0.18), MusicUI.panel],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 18))
        }
        if !folders.isEmpty {
          Text("Folders").font(.headline).accessibilityAddTraits(.isHeader)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 220 : 150))]) {
            ForEach(folders, id: \.self) { folder in
              NavigationLink {
                Subfolder(url: folder)
              } label: {
                Label(folder.lastPathComponent, systemImage: "folder.fill")
                  .font(.subheadline.weight(.medium)).lineLimit(2)
                  .padding(.horizontal, 14).frame(
                    maxWidth: .infinity, minHeight: 56, alignment: .leading
                  )
                  .background(MusicUI.panel, in: .rect(cornerRadius: 12))
              }.buttonStyle(.plain).accessibilityLabel(folder.lastPathComponent)
            }
          }
        }
        if includeFolders {
          if index == nil {
            MusicSkeleton.status("Searching subfolders")
          }
          if index?.incomplete == true {
            Text("Some folders couldn’t be searched. Open a smaller folder to see more.")
              .font(.subheadline).foregroundStyle(.secondary)
          }
        }
        if layout == .index {
          formats
        } else if !files.isEmpty {
          if page == .home { Text("Games").font(.headline).accessibilityAddTraits(.isHeader) }
          if layout == .grid {
            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 220 : 148))],
              spacing: 14
            ) {
              ForEach(files) { file in game(file) }
            }
          } else {
            ForEach(files) { file in game(file) }
          }
        } else if folders.isEmpty, !includeFolders || index != nil {
          if term.isEmpty {
            ContentUnavailableView(
              "No games here", systemImage: "opticaldisc",
              description: Text("Choose a folder with disc images or subfolders."))
          } else {
            ContentUnavailableView.search(text: term)
          }
        }
      }.musicPagePadding().padding(.vertical, 10)
    }
    .safeAreaInset(edge: .top, spacing: 0) { controls }
    .scrollDismissesKeyboard(.interactively)
    .sheet(item: $selection) { GameHandoff(file: $0) }
    .task(id: includeFolders ? directory.revision : nil) {
      guard includeFolders, index == nil else { return }
      if let result = try? await directory.subfolderIndex(), !Task.isCancelled { cachedIndex = result }
    }
  }

  @ViewBuilder private var controls: some View {
    if page == .search {
      VStack(spacing: 8) {
        MediaSearchField(title: "Search games", text: $model.term, focused: focused)
        if !directory.folders.isEmpty {
          Toggle("Include subfolders", isOn: $model.searchAll).font(.subheadline)
        }
      }.musicPagePadding().padding(.bottom, 8)
    } else if page == .library {
      VStack(spacing: 0) {
        HStack(spacing: 7) {
          Text(nested ? "Games" : directory.title).font(.headline).lineLimit(1)
          Spacer(minLength: 0)
          LibraryControlGroup {
            if layout != .index, canFilter {
              LibraryFilterButton(
                active: model.format != nil, title: "Filter by format",
                value: model.format ?? "All formats", identifier: "games-options"
              ) { showingFormats = true }
            }
            MediaLayoutControl(
              layout: Binding(
                get: { model.layout },
                set: {
                  model.layout = $0
                  if $0 == .index { model.format = nil }
                }), section: .games)
          }
        }.padding(.horizontal, 12).padding(.vertical, 4)
        if let format = model.format {
          LibraryFilterBar(reset: clearFormat) {
            LibraryFilterChip(
              title: format, label: "Format", identifier: "games-format-filter",
              edit: { showingFormats = true }, remove: clearFormat)
          }.musicPagePadding()
        }
      }.padding(.bottom, 8)
        .sheet(isPresented: $showingFormats) { formatSheet }
    }
  }

  private var canFilter: Bool {
    if model.format != nil { return true }
    guard let first = directory.games.first else { return false }
    return directory.games.dropFirst().contains { $0.format != first.format }
  }

  private func clearFormat() { model.format = nil }

  private var formatSheet: some View {
    LibrarySortSheet(
      title: "Format", identifier: "games-format-sheet", closeID: "close-game-formats",
      reset: model.format == nil ? nil : { clearFormat() }
    ) {
      LibrarySortChoice(
        title: "All formats", symbol: nil, selected: model.format == nil,
        identifier: "games-filter-all", action: clearFormat)
      ForEach(Set(directory.games.map(\.format)).sorted(), id: \.self) { format in
        LibrarySortChoice(
          title: format, symbol: nil, selected: model.format == format,
          identifier: "games-filter-" + format
        ) { model.format = format }
      }
    }
  }

  private var formats: some View {
    let groups = Dictionary(grouping: directory.games, by: \.format)
    return ForEach(groups.keys.sorted(), id: \.self) { format in
      let files = groups[format] ?? []
      Button {
        model.format = format
        model.layout = .list
      } label: {
        HStack {
          Image(systemName: "opticaldisc").font(.title)
          VStack(alignment: .leading) {
            Text(format).font(.headline)
            Text("^[\(files.count) file](inflect: true)").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          let size = files.reduce(0.0) { $0 + Double($1.bytes ?? 0) }
          if size > 0, size < Double(Int64.max) {
            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
              .font(.subheadline)
          }
          Image(systemName: "chevron.forward").foregroundStyle(.secondary)
        }.padding().background(MusicUI.panel, in: .rect(cornerRadius: 14))
      }.buttonStyle(.plain).accessibilityIdentifier("games-format-" + format)
    }
  }

  private func game(_ file: GameFile) -> some View {
    let grid = layout == .grid
    let stack =
      grid
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
      : AnyLayout(HStackLayout(spacing: 14))
    return Button {
      focused.wrappedValue = false
      selection = file
    } label: {
      stack {
        if layout != .wall {
          Image(systemName: "opticaldisc").font(grid ? .largeTitle : .title2).foregroundStyle(
            MusicUI.tint
          )
          .frame(width: 48, height: 48)
          .background(MusicUI.quiet, in: .rect(cornerRadius: 12))
        }
        VStack(alignment: .leading, spacing: 4) {
          Text(file.title).font(.headline).lineLimit(type.isAccessibilitySize ? nil : grid ? 3 : 2)
          if layout != .wall {
            Text(file.summary).font(.subheadline).foregroundStyle(.secondary)
          }
          if includeFolders, let url = file.url, url.deletingLastPathComponent() != directory.url {
            Text(url.deletingLastPathComponent().lastPathComponent)
              .font(.caption).foregroundStyle(.secondary)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        if !grid { Image(systemName: "ellipsis").foregroundStyle(.secondary) }
      }.padding(grid ? 14 : 0).frame(minHeight: 44)
        .background(grid ? MusicUI.panel : .clear, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }.buttonStyle(.plain).accessibilityHint("Show game details")
      .accessibilityIdentifier(file.url == nil ? "server-" + file.id : "game-file")
  }
}
