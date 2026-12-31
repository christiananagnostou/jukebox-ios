import SwiftUI

struct BookDetail: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let store: PlayerStore
  let space: MediaSpace
  var showLibrary: (() -> Void)?

  private struct Page: Hashable { let index: Int? }
  @State private var page: Page?
  @State private var selection: MediaResumePoint?
  @State private var related: LibraryMedia?
  @State private var guide = BookGuide()
  @State private var confirmClear = false

  private var place: MediaPlace? { space.localPlace(for: item) }
  private var point: MediaResumePoint { MediaResumePoint(place?.position ?? item.resume, duration: item.duration) }
  private var reading: Bool { item.kind == .book }
  private var progress: BookProgress? { reading ? place?.bookProgress : nil }
  private var started: Bool { reading ? progress != nil : point.seconds > 0 }
  private var finished: Bool { space.bookLists.contains(item.id, in: .finished) }

  var body: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: AppSpacing.section) {
        overview
        if showLibrary != nil, !item.bookCredits.isEmpty {
          RelatedBooks(item: item, space: space, artwork: artwork, browse: browse) { related = $0 }
        }
      }.padding(.vertical, AppSpacing.section)
    }
    .pageScrollEdges()
    .themeCanvas()
    .pageHeader()
    .toolbar {
      if !space.offlineBooks {
        ToolbarItem(placement: .topBarTrailing) {
          MediaFavoriteButton(item: item, space: space)
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        BookDownloadButton(item: item, space: space).labelStyle(.iconOnly)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          BookListAction(item: item, space: space, list: .finished)
          BookListAction(item: item, space: space, list: .wanted)
          if started {
            ClearProgressButton { confirmClear = true }
          }
        } label: {
          PageActionLabel(title: "Book options", symbol: AppSymbol.more)
        }.accessibilityIdentifier("progress-options")
      }
    }
    .task(id: item.id) {
      await space.loadPlaces(space.access, sync: false)
      if reading, let saved = try? await BookGuide.load(item, access: space.access), !Task.isCancelled {
        guide = saved
      }
      await space.loadFinished()
    }
    .task(id: item.libraryID) {
      if showLibrary != nil, !item.bookCredits.isEmpty { await space.loadBookDirectory() }
    }
    .navigationDestination(item: $page) { start in
      BookReader(item: item, artwork: artwork, space: space, initialPage: start.index)
    }
    .navigationDestination(item: $related) { other in
      BookDetail(item: other, artwork: artwork, store: store, space: space, showLibrary: showLibrary)
    }
    .fullScreenCover(item: $selection) { start in
      ListeningView(item: item, artwork: artwork, store: store, start: start, space: space)
    }
    .confirmationDialog("Clear progress on this device?", isPresented: $confirmClear, titleVisibility: .visible) {
      Button("Clear progress", role: .destructive) { Task { await space.clearBookProgress(item) } }
    }
  }

  private var overview: some View {
    let availableLink: ((BookCredit) -> Void)? = showLibrary.map { _ in browse }
    return MediaDetailColumn {
      MediaDetailHero(item: item, artwork: artwork, browse: availableLink,
        progress: reading ? nil : point.fraction, bookProgress: progress) {
        if store.isSample && !reading {
          SampleMediaNote()
        } else {
          actions
        }
      }
      ForEach(item.narrators, id: \.self) { name in
        BookCreditLabel(credit: BookCredit(role: .narrator, name: name), browse: availableLink)
      }
      if space.bookDownloads?.contains(item) == true {
        Label("Available offline", systemImage: "checkmark.circle")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
      if reading {
        BookContents(guide: guide) { page = Page(index: $0) }
      } else if !store.isSample, !item.chapters.isEmpty {
        chapters
      }
    }
  }

  private var actions: some View {
    MediaDetailActions {
      MediaStartButton(title: actionTitle, reading: reading) {
        if reading { page = Page(index: nil) } else { selection = point }
      }
      if started, !reading {
        MediaRestartButton { jump(0) }
      } else if finished || !started {
        BookListAction(item: item, space: space, list: finished ? .finished : .wanted, compact: true)
          .font(AppType.control)
      }
      if reading {
        BookBookmarksButton(guide: guide) { page = Page(index: $0) }.labelStyle(.iconOnly)
      }
    }
  }

  private var actionTitle: String {
    if reading { return started ? "Resume" : "Read" }
    if started, let time = listeningTime(point.seconds) { return "Resume at " + time }
    return "Listen"
  }

  private var chapters: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      ShelfTitle(title: "Chapters", showsChevron: false)
      ForEach(item.chapters) { chapter in
        Button { jump(chapter.start) } label: {
          BookChapterLabel(title: chapter.title, location: listeningTime(chapter.start) ?? "")
        }.buttonStyle(.plain)
        Divider()
      }
    }
  }

  private func jump(_ seconds: Double) {
    selection = MediaResumePoint(seconds, duration: item.duration)
  }

  private func browse(_ credit: BookCredit) {
    guard let root = space.selected, let showLibrary else { return }
    space.configure(MediaQuery(library: root, credit: credit), on: .library)
    showLibrary()
  }
}
