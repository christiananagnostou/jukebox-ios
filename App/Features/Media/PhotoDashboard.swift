import SwiftUI

struct PhotoHighlightPlaceholder: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      MusicSkeleton().frame(width: 138, height: 22).padding(.vertical, 11)
      MusicSkeleton(radius: 20).aspectRatio(1.55, contentMode: .fit)
    }.accessibilityElement(children: .ignore).accessibilityLabel("Loading photos")
  }
}

struct PhotoHighlights: View {
  let items: [LibraryMedia]
  let space: MediaSpace
  let feed: MediaBrowser
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Color.clear.aspectRatio(1.55, contentMode: .fit)
      .overlay {
        GeometryReader { box in
          let height = max(6, box.size.height)
          let available = max(8, box.size.width)
          let side = (height - 4) / 2
          HStack(spacing: 4) {
            if let first = items.first {
              let width = items.count == 1 ? available :
                items.count == 2 ? (available - 4) / 2 : max(1, available - side - 4)
              tile(first, aspect: width / height, featured: true).frame(width: width)
            }
            if items.count == 2 {
              tile(items[1], aspect: (available - 4) / 2 / height)
            } else if items.count >= 3 {
              VStack(spacing: 4) {
                ForEach(items.dropFirst().prefix(2)) { item in tile(item, aspect: 1) }
              }.frame(width: side)
            }
          }
        }
      }
      .clipShape(.rect(cornerRadius: 20))
      .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: items.first?.id)
  }

  private func tile(_ item: LibraryMedia, aspect: CGFloat, featured: Bool = false) -> some View {
    MediaItemButton(item: item, space: space, source: feed, open: open) {
      MediaCover(item: item, artwork: artwork, aspect: aspect, radius: 0)
        .overlay(alignment: .bottomLeading) {
          if featured, let year = item.year {
            Text(String(year)).font(.title.bold()).foregroundStyle(.white)
              .lineLimit(1).minimumScaleFactor(0.65).padding(14).padding(.top, 34)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(LinearGradient(colors: [.clear, .black.opacity(0.66)],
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
    VStack(alignment: .leading, spacing: 14) {
      let layout = type.isAccessibilitySize
        ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
      layout {
        Button { browse(.all) } label: {
          shortcut("All photos", "photo.on.rectangle")
        }.accessibilityIdentifier("photo-show-all")
        NavigationLink(value: MediaGroup(title: "Favorites", request: space.acrossPhotos(
          MediaQuery(library: library, sort: .newest, favorites: true)))) {
          shortcut("Favorites", "heart")
        }.accessibilityIdentifier("photo-favorites")
        NavigationLink(value: MediaGroup(title: "Videos", request: space.acrossPhotos(
          MediaQuery(library: library, sort: .newest, kind: .video)))) {
          shortcut("Videos", "video")
        }.accessibilityIdentifier("photo-videos")
      }.buttonStyle(.plain).musicPagePadding()

      HStack {
        Text("Folders").font(.title3.bold()).accessibilityAddTraits(.isHeader)
        Spacer()
        Button("See all") { browse(.folders) }
          .font(.subheadline.weight(.medium)).frame(minHeight: 44)
          .accessibilityLabel("See all folders").accessibilityIdentifier("photo-show-folders")
      }.musicPagePadding()
      if let tree = space.folders {
        let pinned = space.pinnedFolders
        let suggestions = space.libraries.map(MediaFolder.root)
          + space.libraries.flatMap { tree.children(of: $0.id).prefix(4) }
        let cards = pinned + suggestions.filter { !space.pinnedFolderIDs.contains($0.id) }
        let samples = space.homeRows(.rediscover)
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach(cards) { folder in
              PhotoFolderLink(space: space, folder: folder) {
                VStack(alignment: .leading, spacing: 7) {
                  PhotoFolderCover(folder: folder, artwork: artwork, aspect: 1.38,
                    sample: samples.first { $0.libraryID == folder.id })
                    .overlay(alignment: .topTrailing) {
                      if space.pinnedFolderIDs.contains(folder.id) {
                        Image(systemName: "pin.fill").font(.caption).padding(7)
                          .background(.regularMaterial, in: .circle).padding(7)
                      }
                    }
                  Text(folder.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                  let path = tree.path(to: folder)
                  if !path.isEmpty {
                    Text(path).font(.caption).foregroundStyle(.secondary)
                      .lineLimit(1).truncationMode(.middle)
                  }
                }.frame(width: type.isAccessibilitySize ? 212 : 150)
              }
            }
          }.scrollTargetLayout().musicPagePadding()
        }.scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
      } else if !space.folderError {
        HStack { ForEach(0..<2) { _ in MusicSkeleton(radius: 14).frame(height: 110) } }
          .musicPagePadding()
      }
      if space.folderError {
        RetryNotice(message: "Couldn’t refresh folders.") {
          Task { await space.loadFolders() }
        }.musicPagePadding()
      }
    }
    .padding(.bottom, 20)
    .task(id: space.folderRevision) { await space.loadFolders() }
  }

  private func browse(_ tab: PhotoTab) {
    if tab == .all { space.configure(MediaQuery(library: library, sort: .newest), on: .library) }
    space.photoTab = tab
    showLibrary()
  }

  private func shortcut(_ title: String, _ symbol: String) -> some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 6))
    return layout {
      Image(systemName: symbol).font(.title3).foregroundStyle(MusicUI.tint)
      Text(title).font(.subheadline.weight(.medium))
    }.frame(maxWidth: .infinity, minHeight: 58).padding(.vertical, 7)
      .background(MusicUI.panel, in: .rect(cornerRadius: 15)).contentShape(.rect)
  }
}
