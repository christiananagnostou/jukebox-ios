import SwiftUI

#if DEBUG
  #Preview("Books — Home, saved page and cover details") {
    BookHomePreview(reading: ["coast"], pageCount: 314)
  }

  #Preview("Books — Home, new reader without played titles") {
    BookHomePreview(reading: [], firstVisit: true)
  }

  #Preview("Books — Home, only Want to Read") {
    BookHomePreview(reading: [], wantedOnly: true)
  }

  #Preview("Books — Home, first book at large type") {
    BookHomePreview(reading: []).environment(\.dynamicTypeSize, .accessibility3)
  }

  #Preview("Books — Home, cold start at large type") {
    NavigationStack {
      MediaPlaceholders(section: .books, page: .home, layout: .grid)
    }.environment(\.dynamicTypeSize, .accessibility3)
  }

  #Preview("Books — Home, continue reading and listening") {
    BookHomePreview(reading: ["coast"])
  }

  #Preview("Books — Home, three books in progress") {
    BookHomePreview(reading: ["coast", "fieldwork", "signal"])
  }

  #Preview("Books — Home, multiple titles, large type and RTL") {
    BookHomePreview(reading: ["fieldwork", "coast"])
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }

  private struct BookHomePreview: View {
    let reading: [String]
    var pageCount = 3
    var firstVisit = false
    var wantedOnly = false
    @State private var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true))
    var body: some View {
      NavigationStack {
        if let library = space.selected {
          MediaHome(
            space: space, library: library, artwork: MediaArtwork(service: space.service),
            access: nil, showLibrary: {}, resume: { _ in }, open: { _ in })
        } else {
          MediaPlaceholders(section: .books, page: .home, layout: .grid)
        }
      }.environment(\.bookHomeLayout, layout).tint(AppColor.tint).task {
        await space.open()
        guard let library = space.selected else { return }
        if wantedOnly {
          let book = LibraryMedia(id: "coast", title: "Coastal Atlas", kind: .book, libraryID: library.id)
          await space.toggleBook(book, in: .wanted)
        }
        if firstVisit {
          let audio = LibraryMedia(id: "sound", title: "A field recording", kind: .audioBook, libraryID: library.id)
          space.setLocalPosition(0, for: audio)
        }
        for id in reading.reversed() {
          let book = LibraryMedia(id: id, title: id, kind: .book, libraryID: library.id)
          space.setLocalPosition(Double(pageCount / 3), for: book, pageCount: pageCount)
        }
      }
    }

    private var layout: ShelfLayout<BookHome.Shelf.ID> {
      var value = ShelfLayout<BookHome.Shelf.ID>()
      if wantedOnly {
        for id in value.order where id != .wanted { value.setVisible(false, section: id) }
      }
      return value
    }
  }

  #Preview("Books — Home, cold start") {
    NavigationStack {
      MediaPlaceholders(section: .books, page: .home, layout: .grid)
    }
  }
#endif

struct BookHomeView: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.bookHomeLayout) private var layout
  private enum ListLoad { case places, finished, ready }
  @State private var listLoad = ListLoad.places
  @State private var selectedBook: String?
  @State private var selectedAudio: String?

  var body: some View {
    let visible = layout.visible
    let page = space.bookHome(in: library, selectedBook: selectedBook, visible: visible)
    let requests = page.requests
    let finishedFailed = page.syncFinished && space.finishedFailed
    let failures = requests.filter {
      if case .failed = space.shelves[$0.shelf]?.phase { return true }
      return false
    }
    let remaining = requests.filter {
      space.progressRequests[$0.shelf]?.request == $0 && space.shelves[$0.shelf]?.phase == .ready
    }
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      if visible.isEmpty {
        HomeGuide(.hidden, mode: .collection(.books))
      } else if page.isEmpty, listLoad != .ready {
        BookHomeLoading()
      } else {
        let loadingShelf = visible.first { $0 != .reader && $0 != .audio }
        ForEach(visible) { key in
          switch key {
          case .reader:
            if page.loading.contains(.reader) {
              BookHomeLoading.reader(continuing: requests.contains { $0.shelf == .local })
            } else if let first = page.books.first {
              let shelf = readingShelf(for: first)
              BookResumePages(items: page.books, space: space, selected: $selectedBook,
                title: shelf.title, identifier: shelf.identifier, browse: { browse(shelf.query) }, content: reading)
            }
          case .audio:
            if page.loading.contains(.audio) {
              BookHomeLoading.audio
            } else if !page.audiobooks.isEmpty {
              BookResumePages(items: page.audiobooks, space: space, selected: $selectedAudio,
                title: "Continue listening", identifier: "media-all-listening",
                browse: { browse(MediaQuery(library: library, bookTab: .reading)) }, content: listening)
            }
          default:
            if page.loading.contains(.shelves), key == loadingShelf {
              BookShelfLoading(title: key.title)
            } else if let shelf = page.shelves.first(where: { $0.id == key }) {
              section(shelf)
            }
          }
        }
        if page.loading.isEmpty {
          if !failures.isEmpty || finishedFailed {
            RetryNotice(message: "Couldn’t refresh all book shelves.") {
              Task {
                if finishedFailed { await space.loadFinished() }
                await space.prepareBooks(failures)
              }
            }.pagePadding()
          }
          if !remaining.isEmpty {
            Button("Load more titles in progress") {
              Task { await space.prepareBooks(remaining) }
            }.font(AppType.control).frame(minHeight: AppSize.target).pagePadding()
          } else if failures.isEmpty, !finishedFailed, page.isEmpty {
            if space.emptyBookLibrary {
              HomeGuide(.empty, mode: .collection(.books)) {
                Task { await space.refreshBookHome(in: library, visible: visible) }
              }
            } else {
              HomeGuide(.sparse, mode: .collection(.books), action: showLibrary)
            }
          }
        }
      }
    }
    .environment(\.bindHomeBooks, true)
    .padding(.bottom, AppSpacing.block)
    .revealAfterLoading(waiting: page.loading.contains(.reader), populated: !page.books.isEmpty)
    .task(id: visible.isEmpty ? nil : page.syncFinished) {
      guard !visible.isEmpty else {
        listLoad = .places
        return
      }
      await space.loadPlaces(space.access, sync: false)
      guard !Task.isCancelled else { return }
      if page.syncFinished {
        listLoad = .finished
        await space.loadFinished()
      }
      if !Task.isCancelled { listLoad = .ready }
    }
    .task(id: listLoad == .places ? [] : requests) {
      guard listLoad != .places else { return }
      await space.prepareBooks(requests)
    }
  }

  private func browse(_ query: MediaQuery) {
    space.configure(query, on: .library)
    showLibrary()
  }

  private func section(_ shelf: BookHome.Shelf) -> some View {
    let credit = shelf.query.credit
    let subtitle = credit.flatMap { series in
      space.bookDirectory.map { "Book series · \($0.ids(for: series).count) volumes" }
    }
    return VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: shelf.title, subtitle: subtitle, identifier: "media-all-\(shelf.id.rawValue)",
        action: { browse(shelf.query) })
      if shelf.id == .series {
        BookSeriesPair(items: shelf.items, space: space, artwork: artwork, open: open).pagePadding()
      } else {
        MediaShelfCards(
          items: shelf.items[...], space: space, feed: space.library, artwork: artwork, open: open)
      }
    }
  }

  private func readingShelf(for item: LibraryMedia) -> (title: String, identifier: String, query: MediaQuery) {
    if space.localPlace(for: item)?.bookProgress != nil {
      return ("Continue reading", "media-all-local", MediaQuery(library: library, bookTab: .reading))
    }
    if space.bookLists.wanted == [item.id] {
      return (BookTab.wanted.rawValue, "media-all-wanted", MediaQuery(library: library, bookTab: .wanted))
    }
    return ("Discover books", "media-all-explore", MediaQuery(library: library, kind: .book))
  }

  private func reading(_ item: LibraryMedia) -> some View {
    let progress = space.localPlace(for: item)?.bookProgress
    return BookReadingCard(title: item.title, authors: item.authors, progress: progress, resume: { resume(item) }) {
      MediaItemButton(item: item, space: space, source: space.library, open: open, bookProgress: progress) {
        MediaCover(item: item, artwork: artwork, aspect: MediaSection.books.aspect)
      }
      .accessibilityHint("Opens book details")
    }
  }

  private func listening(_ item: LibraryMedia) -> some View {
    let position = space.listeningPoint(for: item).seconds
    let subtitle = audioDescription(item, at: position)
    return BookListeningRow(title: item.title, resume: { resume(item) }) {
      MediaItemButton(item: item, space: space, source: space.library, open: open) {
        HStack(spacing: AppSpacing.group) {
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: AppRadius.tile)
            .frame(width: BookAudioLabel.side)
          BookAudioLabel(title: item.title, subtitle: subtitle)
        }.multilineTextAlignment(.leading)
      }.accessibilityValue(subtitle)
    }
  }

  private func audioDescription(_ item: LibraryMedia, at position: Double) -> String {
    var parts: [String] = []
    if let chapter = item.chapters.lastIndex(where: { $0.start <= position }) {
      parts.append("Chapter \(chapter + 1)")
    }
    if let duration = item.duration, duration > position, let time = listeningTime(duration - position) {
      parts.append("\(time) left")
    }
    return parts.isEmpty ? "Continue listening" : parts.joined(separator: " · ")
  }
}

private struct BookResumePages<Content: View>: View {
  let items: [LibraryMedia]
  let space: MediaSpace
  @Binding var selected: String?
  let title: String
  let identifier: String
  let browse: () -> Void
  @ViewBuilder let content: (LibraryMedia) -> Content

  var body: some View {
    if let first = items.first, let last = items.last {
      let index = items.firstIndex { $0.id == selected } ?? 0
      let loadMore = items.count - index <= 2 && space.bookProgressSource(after: last) != nil
      VStack(alignment: .leading, spacing: 0) {
        HomeShelfHeading(title: title, identifier: identifier, action: browse) {
          if items.count > 1 {
            HomePageDots(items: items, selection: $selected, label: first.kind == .book ? "Reading" : "Listening")
          }
        }
        if items.count == 1 {
          content(first).pagePadding()
        } else {
          FeaturePager(items: items, selection: $selected, content: content)
            .accessibilityIdentifier(first.kind == .book ? "book-reading-cards" : "book-listening-cards")
            .pagePadding()
        }
      }
      .onChange(of: items.map(\.id), initial: true) { old, new in
        selected = BookHome.selection(selected, from: old, to: new)
      }
      .task(id: loadMore ? last.id : nil) {
        if loadMore { await space.moreBookProgress(after: last) }
      }
    }
  }
}

struct BookHomeLoading: View {
  @Environment(\.bookHomeLayout) private var layout

  var body: some View {
    let visible = layout.visible
    if visible.isEmpty {
      HomeGuide(.hidden, mode: .collection(.books))
    } else {
      let loadingShelf = visible.first { $0 != .reader && $0 != .audio }
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        ForEach(visible) { key in
          switch key {
          case .reader: Self.reader(continuing: true)
          case .audio: Self.audio
          default:
            if key == loadingShelf { BookShelfLoading(title: key.title) }
          }
        }
      }
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading books")
      .accessibilityIdentifier("book-home-loading")
    }
  }

  static func reader(continuing: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: continuing ? "Continue reading" : "Discover books")
      BookReadingCard(title: "Featured book", authors: ["Author"], progress: nil, resume: nil) {
        Skeleton(radius: AppRadius.artwork).aspectRatio(MediaSection.books.aspect, contentMode: .fit)
      }
      .pagePadding()
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading book")
      .accessibilityIdentifier("book-feature-loading")
    }
  }

  static var audio: some View {
    VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: "Continue listening")
      BookListeningRow(title: "", resume: nil) {
        Skeleton(radius: AppRadius.tile).frame(width: BookAudioLabel.side, height: BookAudioLabel.side)
        BookAudioLabel(title: "Audiobook", subtitle: "Chapter and time left").redacted(reason: .placeholder)
      }
      .pagePadding()
      .accessibilityElement(children: .ignore).accessibilityLabel("Loading audiobook")
      .accessibilityIdentifier("book-audio-loading")
    }
  }
}

struct BookShelfLoading: View {
  let title: String
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: title).redacted(reason: .placeholder)
      MediaCardPlaceholders(width: MediaSection.books.shelfWidth(type),
        aspect: MediaSection.books.aspect, radius: AppRadius.artwork)
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading books")
    .accessibilityIdentifier("book-home-loading")
  }
}
