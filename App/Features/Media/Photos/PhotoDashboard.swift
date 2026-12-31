import SwiftUI

#if DEBUG
  #Preview("Photos — Home before year and folder data arrive") {
    NavigationStack { MediaPlaceholders(section: .photos, page: .home, layout: .grid) }
  }

  #Preview("Photos — Continue watching while saved videos load") {
    VStack(alignment: .leading, spacing: 0) { PhotoShelfLoading(section: .local) }
  }

  #Preview("Photos — large text with no pin history, right to left") {
    @Previewable @State var space = MediaSpace(section: .photos, service: FixtureCatalog.preview())
    NavigationStack {
      if let library = space.selected {
        MediaHome(space: space, library: library, artwork: MediaArtwork(service: space.service),
          access: nil, showLibrary: {}, resume: { _ in }, open: { _ in })
      }
    }
    .task { await space.open() }
    .environment(\.dynamicTypeSize, .accessibility1)
    .environment(\.layoutDirection, .rightToLeft)
  }
#endif

struct PhotoHomeView: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.photoHomeLayout) private var layout

  var body: some View {
    let visible = layout.visible
    let state = space.photoHomeContent(visible: visible)
    let needsFolders = visible.contains { $0 == .timeline || $0 == .folders || $0 == .favorites }
    VStack(alignment: .leading, spacing: 0) {
      switch state {
      case .hidden: HomeGuide(.hidden, mode: .collection(.photos))
      case .sparse: HomeGuide(.sparse, mode: .collection(.photos), action: showLibrary)
      case .empty:
        HomeGuide(.empty, mode: .collection(.photos)) { Task { await space.open(refresh: true) } }
      case .shelves: EmptyView()
      }
      ForEach(visible) { section in
        switch section {
        case .links:
          if state == .shelves {
            PhotoHomeLinks(space: space, library: library, showLibrary: showLibrary)
              .padding(.bottom, AppSpacing.block)
          }
        case .folders:
          if state == .shelves {
            PhotoHomeFolders(space: space, artwork: artwork, showLibrary: showLibrary)
          }
        default:
          if let shelf = section.shelf, let request = space.homeRequest(for: shelf), let feed = space.shelves[shelf] {
            PhotoHomeShelf(section: section, space: space, feed: feed, load: request,
              artwork: artwork, open: open)
          }
        }
      }
    }.photoFolderAccess(space, needed: needsFolders)
  }
}

private struct PhotoHomeShelf: View {
  let section: PhotoHomeSection
  let space: MediaSpace
  let feed: MediaBrowser
  let load: MediaSpace.HomeRequest
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @State private var day = PhotoSample.today

  private var allQuery: MediaQuery {
    var query = load.query
    query.limit = MediaPage.size
    return query
  }

  var body: some View {
    let rows = space.homeRows(load.shelf)
    let waiting = feed.query != load.query || (!feed.hasPage && feed.phase == .opening)
    VStack(alignment: .leading, spacing: 0) {
      if section == .timeline {
        timeline(rows, waiting: waiting)
      } else {
        if feed.query == load.query, case .failed(let message) = feed.phase {
          RetryNotice(message: "\(section.title) · \(message)") {
            Task { await feed.retry() }
          }.pagePadding().padding(.bottom, AppSpacing.block)
        }
        if waiting {
          PhotoShelfLoading(section: section)
        } else if !rows.isEmpty {
          switch section {
          case .local:
            HomeShelfHeading(title: section.title)
            MediaShelfCards(items: rows[...], space: space, feed: feed, artwork: artwork, open: open)
              .padding(.bottom, AppSpacing.block)
          case .favorites, .videos:
            NavigationLink(value: BrowseStep.group(title: section.title, request: allQuery)) {
              HomeShelfHeading(title: section.title).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("See all \(section.title.lowercased())")
            .accessibilityIdentifier("photo-" + section.rawValue)
            PhotoHomeGrid {
              ForEach(rows.prefix(section == .videos ? 3 : 6)) { item in
                MediaItemButton(item: item, space: space, source: feed, open: open) {
                  MediaCover(item: item, artwork: artwork, aspect: 1, radius: 0)
                    .overlay(alignment: .bottomTrailing) {
                      if item.kind == .video {
                        if let duration = item.duration.flatMap(listeningTime) {
                          Text(duration).font(AppType.secondary.monospacedDigit()).photoVideoBadge()
                        } else {
                          Image(systemName: item.kind.symbol).font(AppType.secondary).photoVideoBadge()
                        }
                      }
                    }
                }
              }
            }
          case .timeline, .links, .folders: EmptyView()
          }
        }
      }
    }
    .revealAfterLoading(waiting: waiting, populated: !rows.isEmpty)
    .task(id: space.photoLoad(for: load)) { await space.prepareShelf(load) }
  }

  @ViewBuilder private func timeline(_ rows: [LibraryMedia], waiting: Bool) -> some View {
    let sample = PhotoSample(rows, indexedYears: load.query.year == nil ? nil : space.photoYears?.years)
    if space.photoYearsFailed {
      RetryNotice(message: "Couldn’t refresh photo years.") {
        Task { await space.prepareShelf(load) }
      }.pagePadding()
    }
    if let year = load.query.year ?? sample.years.last {
      let active = load.query.year ?? space.chosenPhotoYear.flatMap { sample.years.contains($0) ? $0 : nil } ?? year
      let collage = sample.collage(year: active, day: day)
      PhotoTimeline(years: sample.years, year: active, collage: collage, select: space.choosePhotoYear,
        retry: !waiting && collage == nil ? { Task { await feed.retry() } } : nil
      ) { item, aspect, selection in
        MediaItemButton(item: item, space: space, source: feed, open: open, collage: selection) {
          MediaCover(item: item, artwork: artwork, aspect: aspect, radius: 2)
        }
      }.pagePadding()
        .onAppear { day = PhotoSample.today }
    } else if waiting {
      PhotoShelfLoading(section: .timeline)
    } else if case .failed(let message) = feed.phase {
      RetryNotice(message: "\(section.title) · \(message)") {
        Task { await feed.retry() }
      }.pagePadding().padding(.bottom, AppSpacing.block)
    }
  }
}

private extension View {
  func photoVideoBadge() -> some View {
    foregroundStyle(AppColor.onArtwork).padding(AppSpacing.detail)
      .background(AppColor.artworkBadge, in: .rect(cornerRadius: AppRadius.artwork))
      .padding(AppSpacing.inset)
  }
}

private struct PhotoHomeGrid<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    let column = GridItem(.flexible(), spacing: PhotoMosaic.gap)
    LazyVGrid(columns: [column, column, column], spacing: PhotoMosaic.gap, content: content)
      .clipShape(.rect(cornerRadius: AppRadius.feature))
      .pagePadding().padding(.bottom, AppSpacing.block)
  }
}

struct PhotoHomeLinks: View {
  let space: MediaSpace
  let library: MediaLibrary
  let showLibrary: () -> Void

  var body: some View {
    HomeShortcuts {
      Button { browse(.all) } label: {
        Label("All photos", systemImage: "square.grid.2x2")
      }.accessibilityIdentifier("photo-show-all")
      Button { browse(.years) } label: {
        Label("Years", systemImage: "calendar")
      }.accessibilityIdentifier("photo-show-years")
      Button { browse(.folders) } label: {
        Label("Folders", systemImage: "folder")
      }.accessibilityIdentifier("photo-show-folders")
    }
  }

  private func browse(_ tab: PhotoTab) {
    if tab == .all { space.configure(MediaQuery(library: library, sort: .newest), on: .library) }
    space.photoTab = tab
    showLibrary()
  }
}

#if DEBUG
  #Preview("Photos — drag pinned folders on Home") {
    PhotoPinPreview()
  }

  #Preview("Photos — pinned folders, large right-to-left text") {
    PhotoPinPreview().environment(\.layoutDirection, .rightToLeft)
      .environment(\.dynamicTypeSize, .accessibility1)
  }

  private struct PhotoPinPreview: View {
    @State private var space = MediaSpace(section: .photos, service: FixtureCatalog.preview(longAlbum: true))

    var body: some View {
      NavigationStack {
        VStack(alignment: .leading, spacing: 0) {
          PhotoHomeFolders(space: space, artwork: MediaArtwork(service: space.service), showLibrary: {})
        }
      }.task {
        guard space.folders == nil else { return }
        await space.open()
        await space.loadFolders()
        for id in ["trips", "paper", "shore", "scan-coast"].reversed() {
          if let folder = space.folders?.entries.first(where: { $0.id == id }) {
            await space.togglePin(folder)
          }
        }
      }
    }
  }
#endif

struct PhotoHomeFolders: View {
  let space: MediaSpace
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 128

  var body: some View {
    let pinned = space.pinnedFolders
    let cards = pinned.isEmpty ? space.photoFolderSuggestions : pinned
    if !cards.isEmpty {
      let canMove = pinned.count > 1 && !space.savingPin
      let revision = space.folderRevision
      HomeShelfHeading(title: pinned.isEmpty ? "Explore folders" : "Pinned folders", action: {
        space.photoTab = .folders
        showLibrary()
      })
      CardShelf(snapsToCards: true) {
        ForEach(cards) { folder in
          PhotoFolderLink(space: space, folder: folder) {
            VStack(spacing: AppSpacing.inset) {
              PhotoFolderArt(id: folder.id) { aspect in
                PhotoFolderCover(folder: folder, artwork: artwork, aspect: aspect,
                  radius: AppRadius.thumbnail, sample: space.folderSample(for: folder))
              }
              Text(folder.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                .truncationMode(.middle).frame(maxWidth: .infinity)
            }.frame(width: PhotoFolderFrame.side(width)).padding(.vertical, 3)
          }
          .accessibilityActions {
            if canMove, folder != pinned.first {
              Button("Move earlier") { Task { await space.movePin(folder, .earlier) } }
            }
            if canMove, folder != pinned.last {
              Button("Move later") { Task { await space.movePin(folder, .later) } }
            }
          }
        }
        .reorderable()
      }
      .reorderContainer(for: MediaFolder.self, isEnabled: canMove) { move in
        let target: String? = switch move.destination.position {
        case .before(let id): id
        case .end: nil
        }
        Task {
          guard space.folderRevision == revision else { return }
          await space.movePins(move.sources, before: target, in: pinned)
        }
      }
      .padding(.bottom, AppSpacing.block)
    } else if space.folders == nil && !space.folderError {
      PhotoShelfLoading(section: .folders)
    }
    if space.folderError {
      RetryNotice(message: "Couldn’t refresh folders.") {
        Task { await space.loadFolders() }
      }.pagePadding().padding(.bottom, AppSpacing.block)
    }
  }
}

struct PhotoHomeLoading: View {
  @Environment(\.photoHomeLayout) private var layout

  var body: some View {
    let visible = layout.visible
    if visible.isEmpty {
      HomeGuide(.hidden, mode: .collection(.photos))
    } else {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(visible) { section in
          if section != .local || visible.count == 1 { PhotoShelfLoading(section: section) }
        }
      }.loadingPlaceholder("Loading photos")
    }
  }
}

struct PhotoShelfLoading: View {
  let section: PhotoHomeSection
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .footnote) private var labelWidth: CGFloat = 34
  @ScaledMetric(relativeTo: .subheadline) private var folderWidth: CGFloat = 128

  var body: some View {
    Group {
      switch section {
      case .timeline:
        Skeleton(radius: AppRadius.feature).frame(height: PhotoMosaic.height)
          .padding(.top, PhotoMosaic.top).padding(.bottom, PhotoMosaic.dialHeight(labelWidth)).pagePadding()
      case .links:
        ShortcutPlaceholders().padding(.bottom, AppSpacing.block)
      case .folders:
        HomeShelfHeading(title: section.title)
        CardShelf {
          ForEach(0..<3) { _ in
            VStack(spacing: AppSpacing.inset) {
              Skeleton(radius: AppRadius.panel).photoFolderFrame()
              Text("Folder").font(.subheadline.weight(.semibold)).redacted(reason: .placeholder)
            }.frame(width: PhotoFolderFrame.side(folderWidth)).padding(.vertical, 3)
          }
        }.padding(.bottom, AppSpacing.block)
      case .favorites, .videos:
        HomeShelfHeading(title: section.title)
        PhotoHomeGrid {
          ForEach(0..<(section == .videos ? 3 : 6), id: \.self) { _ in
            Skeleton(radius: 0).aspectRatio(1, contentMode: .fit)
          }
        }
      case .local:
        HomeShelfHeading(title: section.title)
        MediaCardPlaceholders(
          width: MediaSection.photos.shelfWidth(type), aspect: MediaSection.photos.aspect,
          radius: MediaSection.photos.coverRadius(in: .grid))
          .padding(.bottom, AppSpacing.block)
      }
    }.accessibilityHidden(true)
  }
}

struct PhotoEmptyState: View {
  var body: some View {
    ContentUnavailableView(
      "No photos yet", systemImage: "photo.on.rectangle",
      description: Text("Use Add photos on Home or in Library, or pull down to refresh."))
  }
}
