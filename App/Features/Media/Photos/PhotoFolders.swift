import SwiftUI

extension MediaFolder {
  var browseStep: BrowseStep {
    .group(title: name, request: MediaQuery(library: library, folder: self, sort: .newest))
  }
}

struct PhotoNavigation {
  let space: MediaSpace
  let page: MediaTab
  let path: Binding<[BrowseStep]>

  @MainActor func folder(containing item: LibraryMedia, from source: MediaBrowser) -> MediaFolder? {
    let steps = path.wrappedValue
    let group = steps.last?.group?.request
    guard steps.isEmpty || group != nil else { return nil }
    return space.folder(containing: item, from: source, on: page, group: group)
  }
}

struct PhotoFolderButton: View {
  let item: LibraryMedia
  let source: MediaBrowser
  @Environment(\.photoNavigation) private var navigation

  var body: some View {
    if let navigation, let folder = navigation.folder(containing: item, from: source) {
      Button("Show in folder", systemImage: "folder") {
        guard navigation.folder(containing: item, from: source) == folder else { return }
        navigation.path.wrappedValue.append(folder.browseStep)
      }
    }
  }
}

struct PhotoFolderCover: View {
  let folder: MediaFolder
  let artwork: MediaArtwork
  var aspect: CGFloat = 1
  var radius: CGFloat = AppRadius.panel
  var sample: LibraryMedia?

  var body: some View {
    if let sample {
      MediaCover(item: sample, artwork: artwork, aspect: aspect, radius: radius)
    } else if let tag = folder.imageTag {
      MediaCover(item: LibraryMedia(id: folder.id, title: folder.name, kind: .photo,
        imageTag: tag, libraryID: folder.library.id), artwork: artwork, aspect: aspect, radius: radius)
    } else {
      let root = folder.id == folder.library.id
      RoundedRectangle(cornerRadius: radius)
        .fill(AppColor.placeholder)
        .aspectRatio(aspect, contentMode: .fit)
        .overlay {
          Image(systemName: root ? "photo.stack.fill" : "folder.fill")
            .resizable().scaledToFit().foregroundStyle(AppColor.tint)
            .scaleEffect(0.50)
        }.accessibilityHidden(true)
    }
  }
}

struct PhotoFolderPin: View {
  let space: MediaSpace
  let folder: MediaFolder

  var body: some View {
    let pinned = space.pinnedFolderIDs.contains(folder.id)
    Button(pinned ? "Unpin folder" : "Pin to Home", systemImage: pinned ? "pin.slash" : "pin") {
      Task { await space.togglePin(folder) }
    }.disabled(space.savingPin)
      .accessibilityIdentifier("photo-pin-" + folder.id)
      .accessibilityValue(pinned ? "Pinned" : "Not pinned")
  }
}

struct PhotoFolderLink<Content: View>: View {
  let space: MediaSpace
  let folder: MediaFolder
  @ViewBuilder var content: () -> Content

  var body: some View {
    NavigationLink(value: folder.browseStep) {
      content().multilineTextAlignment(.leading).contentShape(.rect)
    }.buttonStyle(.plain)
      .accessibilityIdentifier("media-folder-" + folder.id)
      .contextMenu { PhotoFolderPin(space: space, folder: folder) }
  }
}

struct FolderLinks: View {
  let space: MediaSpace
  let artwork: MediaArtwork
  var parent: String?
  var search = ""
  @State private var editingPins = false
  @State private var result: (query: Query, matches: [MediaFolder])?

  private struct Query: Equatable {
    let term: String
    let tree: UUID
  }
  private var query: Query? {
    guard !search.isEmpty, let folders = space.folders else { return nil }
    return Query(term: search, tree: folders.id)
  }

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      if space.folderError {
        RetryNotice(message: "Couldn’t refresh folders.") { Task { await space.loadFolders() } }
          .padding(.bottom, AppSpacing.group)
      }
      if let tree = space.folders {
        if let parent {
          ForEach(tree.children(of: parent)) { row($0, tree: tree) }
        } else if let query {
          if let result, result.query == query, !result.matches.isEmpty {
            ShelfTitle(title: "Folders", showsChevron: false)
            ForEach(result.matches) { row($0, tree: tree, path: true) }
          }
        } else {
          let pinned = space.pinnedFolders
          if !pinned.isEmpty {
            HStack {
              ShelfTitle(title: "Pinned folders", showsChevron: false)
              Spacer()
              if pinned.count > 1 {
                Button(editingPins ? "Done" : "Reorder") { editingPins.toggle() }
                  .font(AppType.control).frame(minHeight: AppSize.target)
                  .accessibilityLabel(editingPins ? "Finish reordering" : "Reorder pinned folders")
                  .accessibilityIdentifier("photo-reorder-pins")
              }
            }
            ForEach(pinned) { folder in
              if editingPins && pinned.count > 1 {
                editRow(folder, first: folder == pinned.first, last: folder == pinned.last)
              } else {
                row(folder, tree: tree, path: true)
              }
            }
          }
          ForEach(space.libraries) { root in
            let folder = MediaFolder.root(root)
            PhotoFolderLink(space: space, folder: folder) {
              ShelfTitle(title: root.title)
            }.padding(.top, AppSpacing.detail)
            ForEach(tree.children(of: root.id)) { row($0, tree: tree) }
          }
        }
      } else if !space.folderError {
        Skeleton.rows("Loading folders", count: 3, height: AppSize.folder, spacing: AppSpacing.group)
      }
    }
    .task(id: space.folderRevision) { await space.loadFolders() }
    .task(id: query) {
      guard let query, let tree = space.folders,
        let matches = try? await tree.matching(query.term, in: space.libraries),
        !Task.isCancelled else { return }
      result = (query, matches)
    }
  }

  private func editRow(_ folder: MediaFolder, first: Bool, last: Bool) -> some View {
    HStack(spacing: AppSpacing.compact) {
      PhotoFolderCover(folder: folder, artwork: artwork).frame(width: AppSize.folder)
      Text(folder.name).font(AppType.section).frame(maxWidth: .infinity, alignment: .leading)
      Button {
        Task { await space.movePin(folder, .earlier) }
      } label: {
        PageActionLabel(title: "Move \(folder.name) earlier", symbol: "arrow.up")
      }.disabled(first).accessibilityIdentifier("photo-pin-earlier-" + folder.id)
      Button {
        Task { await space.movePin(folder, .later) }
      } label: {
        PageActionLabel(title: "Move \(folder.name) later", symbol: "arrow.down")
      }.disabled(last).accessibilityIdentifier("photo-pin-later-" + folder.id)
    }.disabled(space.savingPin).padding(.bottom, AppSpacing.group)
  }

  private func row(_ folder: MediaFolder, tree: PhotoFolders, path: Bool = false) -> some View {
    PhotoFolderLink(space: space, folder: folder) {
      HStack(spacing: AppSpacing.group) {
        PhotoFolderCover(folder: folder, artwork: artwork).frame(width: AppSize.folder)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(folder.name).font(AppType.section).lineLimit(2)
          let count = tree.children(of: folder.id).count
          if path, folder.id != folder.library.id {
            Text(tree.path(to: folder)).font(AppType.secondary).foregroundStyle(AppColor.supporting)
              .lineLimit(2).truncationMode(.middle)
          } else if count > 0 {
            Text(count == 1 ? "1 folder" : "\(count.formatted()) folders")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
          }
        }
        Spacer()
        if space.pinnedFolderIDs.contains(folder.id) {
          Image(systemName: "pin.fill").font(AppType.secondary).foregroundStyle(AppColor.tint)
        }
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(.tertiary)
      }.frame(minHeight: AppSize.folder)
    }.padding(.bottom, AppSpacing.group)
  }
}
