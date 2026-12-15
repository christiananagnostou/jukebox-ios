import SwiftUI

struct PhotoFolderCover: View {
  let folder: MediaFolder
  let artwork: MediaArtwork
  var aspect: CGFloat = 1
  var sample: LibraryMedia?

  var body: some View {
    if let sample, folder.id == folder.library.id {
      MediaCover(item: sample, artwork: artwork, aspect: aspect, radius: 12)
        .overlay(alignment: .bottomLeading) {
          Image(systemName: "photo.stack.fill").font(.caption).padding(6)
            .background(.regularMaterial, in: .circle).padding(7)
        }.accessibilityHidden(true)
    } else if let tag = folder.imageTag {
      MediaCover(item: LibraryMedia(id: folder.id, title: folder.name, kind: .photo,
        imageTag: tag, libraryID: folder.library.id), artwork: artwork, aspect: aspect, radius: 12)
    } else {
      let root = folder.id == folder.library.id
      let tint = root ? MusicUI.tint : Color.teal
      RoundedRectangle(cornerRadius: 12)
        .fill(tint.opacity(0.16).gradient)
        .aspectRatio(aspect, contentMode: .fit)
        .overlay {
          Image(systemName: root ? "photo.stack.fill" : "folder.fill")
            .resizable().scaledToFit().foregroundStyle(tint)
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
    let query = MediaQuery(library: folder.library, folder: folder, sort: .newest)
    NavigationLink(value: MediaGroup(title: folder.name, request: query)) {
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
    LazyVStack(alignment: .leading, spacing: 10) {
      if space.folderError {
        RetryNotice(message: "Couldn’t refresh folders.") { Task { await space.loadFolders() } }
      }
      if let tree = space.folders {
        if let parent {
          ForEach(tree.children(of: parent)) { row($0, tree: tree) }
        } else if let query {
          if let result, result.query == query, !result.matches.isEmpty {
            Text("Folders").font(.headline)
            ForEach(result.matches) { row($0, tree: tree, path: true) }
          }
        } else {
          let pinned = space.pinnedFolders
          if !pinned.isEmpty {
            Text("Pinned").font(.headline)
            ForEach(pinned) { row($0, tree: tree, path: true) }
          }
          ForEach(space.libraries) { root in
            let folder = MediaFolder.root(root)
            PhotoFolderLink(space: space, folder: folder) {
              HStack {
                Text(root.title).font(.title3.bold())
                Image(systemName: "chevron.forward").font(.subheadline.bold()).foregroundStyle(.secondary)
                Spacer()
                Text("View all").font(.subheadline).foregroundStyle(MusicUI.tint)
              }.frame(minHeight: 44)
            }.padding(.top, 4)
            ForEach(tree.children(of: root.id)) { row($0, tree: tree) }
          }
        }
      } else if !space.folderError {
        ForEach(0..<3) { _ in MusicSkeleton().frame(height: 54) }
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

  private func row(_ folder: MediaFolder, tree: PhotoFolders, path: Bool = false) -> some View {
    PhotoFolderLink(space: space, folder: folder) {
      HStack(spacing: 12) {
        PhotoFolderCover(folder: folder, artwork: artwork).frame(width: 54)
        VStack(alignment: .leading, spacing: 3) {
          Text(folder.name).font(.body.weight(.medium)).lineLimit(2)
          let count = tree.children(of: folder.id).count
          if path, folder.id != folder.library.id {
            Text(tree.path(to: folder)).font(.caption).foregroundStyle(.secondary)
              .lineLimit(2).truncationMode(.middle)
          } else if count > 0 {
            Text(count == 1 ? "1 folder" : "\(count.formatted()) folders")
              .font(.subheadline).foregroundStyle(.secondary)
          }
        }
        Spacer()
        if space.pinnedFolderIDs.contains(folder.id) {
          Image(systemName: "pin.fill").font(.caption).foregroundStyle(MusicUI.tint)
        }
        Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.tertiary)
      }.frame(minHeight: 54)
    }
  }
}
