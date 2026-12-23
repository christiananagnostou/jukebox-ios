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
      LazyVStack(alignment: .leading, spacing: 0) {
        if page == .home {
          GameCollectionHeader(directory: directory)
        }
        if !folders.isEmpty {
          ShelfTitle(title: "Folders", showsChevron: false)
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 220 : 150), spacing: AppSpacing.compact)],
            spacing: AppSpacing.compact
          ) {
            ForEach(folders, id: \.self) { folder in
              NavigationLink {
                Subfolder(url: folder)
              } label: {
                Label(folder.lastPathComponent, systemImage: "folder.fill")
                  .font(AppType.control).lineLimit(2)
                  .padding(.horizontal, AppSpacing.group).frame(
                    maxWidth: .infinity, minHeight: 56, alignment: .leading
                  )
                  .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
              }.buttonStyle(.plain).accessibilityLabel(folder.lastPathComponent)
            }
          }.padding(.bottom, AppSpacing.block)
        }
        if includeFolders {
          if index == nil {
            Skeleton.status("Searching subfolders").padding(.bottom, AppSpacing.group)
          }
          if index?.incomplete == true {
            Text("Some folders couldn’t be searched. Open a smaller folder to see more.")
              .font(AppType.primary).foregroundStyle(.secondary).padding(.bottom, AppSpacing.group)
          }
        }
        if layout == .index {
          formats
        } else if !files.isEmpty {
          if page == .home { ShelfTitle(title: "Games", showsChevron: false) }
          if layout == .grid {
            LazyVGrid(
              columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 220 : 148), spacing: AppSpacing.group)],
              spacing: AppSpacing.group
            ) {
              ForEach(files) { file in game(file) }
            }
          } else {
            ForEach(files) { file in game(file).padding(.bottom, AppSpacing.group) }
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
      }.pagePadding().padding(.top, page == .home ? AppSpacing.detail : 0)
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
      VStack(spacing: AppSpacing.compact) {
        MediaSearchField(title: "Search games", text: $model.term, focused: focused)
        if !directory.folders.isEmpty {
          Toggle("Include subfolders", isOn: $model.searchAll)
            .tint(AppColor.switchOn).font(AppType.primary)
        }
      }.pagePadding().padding(.top, AppSpacing.detail).padding(.bottom, AppSpacing.compact)
    } else if page == .library {
      VStack(spacing: 0) {
        HStack(spacing: AppSpacing.compact) {
          Text(nested ? "Games" : directory.title).font(AppType.section).lineLimit(1)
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
        }.pagePadding().padding(.top, AppSpacing.detail)
        if let format = model.format {
          LibraryFilterBar(reset: clearFormat) {
            LibraryFilterChip(
              title: format, label: "Format", identifier: "games-format-filter",
              edit: { showingFormats = true }, remove: clearFormat)
          }.pagePadding()
        }
      }.padding(.bottom, AppSpacing.compact)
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
        HStack(spacing: AppSpacing.group) {
          Image(systemName: "opticaldisc").font(.title)
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text(format).font(AppType.section)
            Text("^[\(files.count) file](inflect: true)").font(AppType.secondary).foregroundStyle(.secondary)
          }
          Spacer()
          let size = files.reduce(0.0) { $0 + Double($1.bytes ?? 0) }
          if size > 0, size < Double(Int64.max) {
            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
              .font(AppType.primary)
          }
          Image(systemName: "chevron.forward").foregroundStyle(.secondary)
        }.padding(AppSpacing.block).background(AppColor.panel, in: .rect(cornerRadius: AppRadius.album))
      }.buttonStyle(.plain).accessibilityIdentifier("games-format-" + format)
        .padding(.bottom, AppSpacing.group)
    }
  }

  private func game(_ file: GameFile) -> some View {
    let grid = layout == .grid
    let stack =
      grid
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.compact))
      : AnyLayout(HStackLayout(spacing: AppSpacing.group))
    return Button {
      focused.wrappedValue = false
      selection = file
    } label: {
      stack {
        if layout != .wall {
          Image(systemName: "opticaldisc").font(grid ? .largeTitle : .title2).foregroundStyle(
            AppColor.tint
          )
          .frame(width: 48, height: 48)
          .background(AppColor.quiet, in: .rect(cornerRadius: AppRadius.panel))
        }
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(file.title).font(AppType.section).lineLimit(type.isAccessibilitySize ? nil : grid ? 3 : 2)
          if layout != .wall {
            Text(file.summary).font(AppType.primary).foregroundStyle(.secondary)
          }
          if includeFolders, let url = file.url, url.deletingLastPathComponent() != directory.url {
            Text(url.deletingLastPathComponent().lastPathComponent)
              .font(AppType.secondary).foregroundStyle(.secondary)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        if !grid { Image(systemName: "ellipsis").foregroundStyle(.secondary) }
      }.padding(grid ? AppSpacing.group : 0).frame(minHeight: AppSize.target)
        .background(grid ? AppColor.panel : .clear, in: .rect(cornerRadius: 16))
        .contentShape(.rect)
    }.buttonStyle(.plain).accessibilityHint("Show game details")
      .accessibilityIdentifier(file.url == nil ? "server-" + file.id : "game-file")
  }
}

struct GameCollectionHeader: View {
  let directory: GameDirectory

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Image(systemName: "gamecontroller.fill").font(.largeTitle).foregroundStyle(AppColor.tint)
      Text(directory.title).font(AppType.identity)
      if directory.url == nil {
        Text("^[\(directory.games.count) game](inflect: true) · Catalog only")
          .font(AppType.primary).foregroundStyle(.secondary).accessibilityIdentifier(
            "games-count")
        Text("Play on a streaming host with Moonlight. Disc images stay on the server.")
          .font(AppType.notice).foregroundStyle(.secondary)
      } else {
        Text(
          "^[\(directory.folders.count) folder](inflect: true) · ^[\(directory.games.count) file](inflect: true)"
        )
        .font(AppType.primary).foregroundStyle(.secondary)
      }
    }.padding(AppSpacing.block).frame(maxWidth: .infinity, alignment: .leading)
      .background(
        LinearGradient(
          colors: [AppColor.tint.opacity(0.18), AppColor.panel],
          startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: AppRadius.feature))
      .padding(.bottom, AppSpacing.block)
  }
}
