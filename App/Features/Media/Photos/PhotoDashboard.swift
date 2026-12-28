import SwiftUI

struct PhotoHighlights: View {
  static let aspect: CGFloat = 1.55
  let items: [LibraryMedia]
  let space: MediaSpace
  let feed: MediaBrowser
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Color.clear.aspectRatio(Self.aspect, contentMode: .fit)
      .overlay {
        GeometryReader { box in
          let height = max(6, box.size.height)
          let available = max(8, box.size.width)
          let side = (height - AppSpacing.detail) / 2
          HStack(spacing: AppSpacing.detail) {
            if let first = items.first {
              let width = items.count == 1 ? available :
                items.count == 2 ? (available - AppSpacing.detail) / 2 : max(1, available - side - AppSpacing.detail)
              tile(first, aspect: width / height, featured: true).frame(width: width)
            }
            if items.count == 2 {
              tile(items[1], aspect: (available - AppSpacing.detail) / 2 / height)
            } else if items.count >= 3 {
              VStack(spacing: AppSpacing.detail) {
                ForEach(items.dropFirst().prefix(2)) { item in tile(item, aspect: 1) }
              }.frame(width: side)
            }
          }
        }
      }
      .clipShape(.rect(cornerRadius: AppRadius.feature))
      .animation(reduceMotion ? nil : AppMotion.reveal, value: items.first?.id)
  }

  private func tile(_ item: LibraryMedia, aspect: CGFloat, featured: Bool = false) -> some View {
    MediaItemButton(item: item, space: space, source: feed, open: open) {
      MediaCover(item: item, artwork: artwork, aspect: aspect, radius: 0)
        .overlay(alignment: .bottomLeading) {
          if featured, let year = item.year {
            Text(String(year)).font(.title.bold()).foregroundStyle(AppColor.onArtwork)
              .lineLimit(1).minimumScaleFactor(0.65).padding(AppSpacing.edge).padding(.top, AppSize.control)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(LinearGradient(colors: [.clear, AppColor.artworkBadge],
                startPoint: .top, endPoint: .bottom))
          }
        }
    }
  }
}

struct PhotoHomeLinks: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      let layout = type.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: AppSpacing.compact)) : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
      layout {
        Button { browse(.all) } label: {
          shortcut("All photos", "photo.on.rectangle")
        }.accessibilityIdentifier("photo-show-all")
        NavigationLink(value: BrowseStep.group(title: "Favorites", request: space.acrossPhotos(
          MediaQuery(library: library, sort: .newest, favorites: true)))) {
          shortcut("Favorites", "heart")
        }.accessibilityIdentifier("photo-favorites")
        NavigationLink(value: BrowseStep.group(title: "Videos", request: space.acrossPhotos(
          MediaQuery(library: library, sort: .newest, kind: .video)))) {
          shortcut("Videos", "video")
        }.accessibilityIdentifier("photo-videos")
      }.buttonStyle(.plain).pagePadding()

      Button { browse(.folders) } label: {
        ShelfTitle(title: "Folders")
      }.buttonStyle(.plain).pagePadding().padding(.top, AppSpacing.block)
        .accessibilityLabel("See all folders").accessibilityIdentifier("photo-show-folders")
      let folderWidth: CGFloat = type.isAccessibilitySize ? 212 : 150
      let folderAspect: CGFloat = 1.38
      if let tree = space.folders {
        let pinned = space.pinnedFolders
        let suggestions = space.libraries.map(MediaFolder.root)
          + space.libraries.flatMap { tree.children(of: $0.id).prefix(4) }
        let cards = pinned + suggestions.filter { !space.pinnedFolderIDs.contains($0.id) }
        let samples = space.homeRows(.rediscover)
        CardShelf(snapsToCards: true) {
          ForEach(cards) { folder in
            PhotoFolderLink(space: space, folder: folder) {
              VStack(alignment: .leading, spacing: AppSpacing.compact) {
                PhotoFolderCover(folder: folder, artwork: artwork, aspect: folderAspect,
                  sample: samples.first { $0.libraryID == folder.id })
                  .fixedSize(horizontal: false, vertical: true)
                  .overlay(alignment: .topTrailing) {
                    if space.pinnedFolderIDs.contains(folder.id) {
                      Image(systemName: "pin.fill").font(AppType.secondary).padding(AppSpacing.compact)
                        .background(.regularMaterial, in: .circle).padding(AppSpacing.compact)
                    }
                  }
                MediaCardCaption(title: folder.name, subtitle: tree.path(to: folder))
                  .truncationMode(.middle)
              }.frame(width: folderWidth)
            }
          }
        }
      } else if !space.folderError {
        MediaCardPlaceholders(width: folderWidth, aspect: folderAspect, radius: AppRadius.panel)
      }
      if space.folderError {
        RetryNotice(message: "Couldn’t refresh folders.") {
          Task { await space.loadFolders() }
        }.pagePadding()
      }
    }
    .padding(.bottom, AppSpacing.block)
    .task(id: space.folderRevision) { await space.loadFolders() }
  }

  private func browse(_ tab: PhotoTab) {
    if tab == .all { space.configure(MediaQuery(library: library, sort: .newest), on: .library) }
    space.photoTab = tab
    showLibrary()
  }

  private func shortcut(_ title: String, _ symbol: String) -> some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(HStackLayout(spacing: AppSpacing.group)) : AnyLayout(VStackLayout(spacing: AppSpacing.compact))
    return layout {
      Image(systemName: symbol).font(.title3).foregroundStyle(AppColor.tint)
      Text(title).font(AppType.control)
    }.frame(maxWidth: .infinity, minHeight: 58).padding(.vertical, AppSpacing.compact)
      .themePanel().contentShape(.rect)
  }
}

struct PhotoEmptyState: View {
  var body: some View {
    ContentUnavailableView(
      "No photos yet", systemImage: "photo.on.rectangle",
      description: Text("Use Add photos on Home or in Library, or pull down to refresh."))
  }
}
