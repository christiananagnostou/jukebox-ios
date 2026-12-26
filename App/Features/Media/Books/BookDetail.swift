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
  @State private var tone: ArtworkTone?
  @State private var guide = BookGuide()
  @State private var confirmClear = false
  @Environment(\.dynamicTypeSize) private var type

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
    .background { ArtworkToneGradient(tone: tone).background(AppColor.canvas).ignoresSafeArea() }
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if !space.offlineBooks { MediaFavoriteAction(item: item, space: space) }
      ToolbarItem(placement: .topBarTrailing) {
        BookDownloadButton(item: item, space: space).labelStyle(.iconOnly)
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          BookListAction(item: item, space: space, list: .finished)
          BookListAction(item: item, space: space, list: .wanted)
          if started {
            Button("Clear progress", systemImage: "gobackward", role: .destructive) { confirmClear = true }
          }
        } label: {
          MusicUtilityLabel(title: "Book options", symbol: "ellipsis")
        }.accessibilityIdentifier("progress-options")
      }
    }
    .task(id: item.id) {
      await space.loadPlaces(space.access)
      if reading { guide = await BookGuide.load(item, access: space.access) }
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
      ListeningView(item: item, artwork: artwork, store: store, start: start) {
        space.setLocalPosition($0, for: item)
      }
    }
    .confirmationDialog("Clear progress on this device?", isPresented: $confirmClear, titleVisibility: .visible) {
      Button("Clear progress", role: .destructive) { Task { await clear() } }
    }
  }

  private var availableLink: ((BookCredit) -> Void)? {
    guard showLibrary != nil else { return nil }
    return browse
  }

  private var overview: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      MediaDetailHero(item: item, artwork: artwork, tone: $tone, browse: availableLink)
      if started {
        if let value = reading ? progress?.fraction : point.fraction {
          ProgressView(value: value).tint(AppColor.tint).accessibilityLabel("Progress")
        }
        if let label = progress?.pageLabel { Text(label).font(AppType.notice).foregroundStyle(.secondary) }
      }
      actions
      if let overview = item.overview, !overview.isEmpty {
        Text("About").font(AppType.section).accessibilityAddTraits(.isHeader)
        Text(overview).font(AppType.body).lineSpacing(3).textSelection(.enabled)
      }
      ForEach(item.narrators, id: \.self) { name in
        Button { browse(BookCredit(role: .narrator, name: name)) } label: {
          Label("Narrated by \(name)", systemImage: "headphones").font(AppType.control)
        }.disabled(showLibrary == nil)
      }
      if space.bookDownloads?.contains(item) == true {
        Label("Available offline", systemImage: "checkmark.circle")
          .font(AppType.notice).foregroundStyle(.secondary)
      }
      if reading {
        BookContents(guide: guide) { page = Page(index: $0) }
      } else if !item.chapters.isEmpty {
        chapters
      }
    }.pagePadding().frame(maxWidth: 640).frame(maxWidth: .infinity)
  }

  private var actions: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.compact))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    return layout {
      MediaStartButton(title: actionTitle, reading: reading) {
        if reading { page = Page(index: nil) } else { selection = point }
      }
      if started, !reading {
        Button("Start over", systemImage: "arrow.counterclockwise") { jump(0) }
          .labelStyle(.iconOnly).accessibilityIdentifier("media-restart")
      } else if finished || !started {
        BookListAction(item: item, space: space, list: finished ? .finished : .wanted, compact: true)
          .font(AppType.control)
      }
      if reading {
        BookBookmarksButton(guide: guide) { page = Page(index: $0) }.labelStyle(.iconOnly)
      }
    }.controlSize(.large).buttonStyle(.glass)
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

  private func clear() async {
    await space.pendingBookSave?.value
    do {
      if let access = space.access {
        try await access.storage.saveMediaPosition(0, item: item.id, library: item.libraryID,
          pageCount: place?.pageCount, audiobook: !reading, access: access)
      }
      space.setLocalPosition(0, for: item)
    } catch {
      space.notice = "Couldn’t clear progress on this device."
    }
  }
}
