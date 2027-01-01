import PDFKit
import SwiftUI

#if DEBUG
  @MainActor func bookReaderPreview(
    item: LibraryMedia = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
    singleLibrary: Bool = false, page: Int? = nil, mode: ReaderPreferences.Mode? = nil,
    colors: PDFColors? = nil, zoom: PDFZoom? = nil, settings: Bool = false
  ) -> some View {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: singleLibrary)
    return NavigationStack {
      BookReader(
        item: item, artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog),
        initialPage: page, initialMode: mode, initialColors: colors, initialZoom: zoom, initialSettings: settings)
    }.tint(AppColor.tint)
  }

  #Preview("Books — matching glass over white paper in dark mode") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .original, colors: .original)
      .preferredColorScheme(.dark)
  }

  #Preview("Books — matching glass over black paper in light mode") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .reader, colors: .black)
      .preferredColorScheme(.light)
  }

  #Preview("Books — Original with floating controls, dark system") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .original).preferredColorScheme(.dark)
  }

  #Preview("Books — Layout and page color over a PDF") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original, settings: true)
  }

  #Preview("Books — PDF Reader text margins and page color") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .reader, settings: true)
  }

  #Preview("Books — Original PDF layout controls in landscape", traits: .landscapeLeft) {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original)
  }

  #Preview("Books — Original PDF with amber ink at night") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original, colors: .night)
  }

  #Preview("Books — PDF with cropped margins") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original, zoom: .trim)
  }

  #Preview("Books — PDF reading settings on the last page") {
    bookReaderPreview(singleLibrary: true, page: 2, mode: .original)
  }

  #Preview("Books — EPUB reading settings") {
    bookReaderPreview(
      item: LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, format: "epub"),
      singleLibrary: true, page: 0, settings: true)
  }

  #Preview("Books — opening a long PDF") {
    NavigationStack {
      BookOpening().navigationTitle("On distant shores").pageHeader()
    }.preferredColorScheme(.dark)
  }

  #Preview("Books — scrolling Paper chapter in dark mode") {
    bookReaderPreview(
      item: LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, format: "epub"),
      singleLibrary: true
    ).preferredColorScheme(.dark)
  }

  #Preview("Books — Reader, printed cover before selectable text") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .reader)
  }

  #Preview("Books — turn from printed layout to Reader with large text") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .reader)
      .environment(\.dynamicTypeSize, .xxLarge).preferredColorScheme(.dark)
  }

  #Preview("Books — EPUB navigation and note return") {
    bookReaderPreview(
      item: LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, format: "epub"),
      singleLibrary: true, page: 1
    ).preferredColorScheme(.light)
  }

  #Preview("Books — restored PDF, page two") {
    bookReaderPreview(page: 1)
  }

  #Preview("Books — selectable text and illustration, printed folio 02") {
    bookReaderPreview(page: 1, mode: .reader).preferredColorScheme(.dark)
  }
#endif

struct BookReader: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let space: MediaSpace
  var initialPage: Int?
  #if DEBUG
    var initialMode: ReaderPreferences.Mode?
    var initialColors: PDFColors?
    var initialZoom: PDFZoom?
    var initialSettings = false
  #endif

  private enum Panel: Int, Identifiable {
    case pages, information, appearance
    var id: Int { rawValue }
  }

  private static let settingsFraction: CGFloat = 0.68

  private struct PageRequest: Equatable {
    let number: Int
    let simple: Bool
  }

  private enum ReadingState {
    case loading
    case ready(ReadingCopy, BookPublication)
    case handoff(ReadingCopy)
    case failed(String)
  }

  @State private var attempt = 0
  @State private var state = ReadingState.loading
  @State private var style = ReaderStyle()
  @State private var panel: Panel?
  @State private var guide = BookGuide()
  @State private var history = ReaderHistory()
  @State private var page = 0
  @State private var preview: Int?
  @State private var scheduledPage: Int?
  @State private var bookmarksAvailable = false
  @State private var savingMark = false
  @State private var quiet = false
  @State private var window = ReaderWindow()
  @Environment(\.scenePhase) private var scene
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.dynamicTypeSize) private var typeSize

  private var paperScheme: ColorScheme {
    guard case .ready(_, let book) = state, !isComic(book) else { return scheme }
    return style.value.scheme(following: scheme)
  }

  var body: some View {
    Group {
      switch state {
      case .loading: BookOpening()
      case .failed(let message):
        ContentUnavailableView {
          Label("Couldn’t open book", systemImage: "book.closed")
        } description: {
          Text(message)
        } actions: {
          Button("Try again") { attempt += 1 }
        }.themeCanvas()
      case .handoff(let copy):
        ContentUnavailableView {
          Label(item.title, systemImage: "book")
        } description: {
          Text("Open this \(copy.url.pathExtension.uppercased()) in Books or another compatible reader.")
        } actions: {
          ShareLink(item: copy.url) { Label("Open in…", systemImage: AppSymbol.share) }
            .buttonStyle(.glassProminent).foregroundStyle(AppColor.onTint)
        }.themeCanvas()
      case .ready(let copy, let book):
        reader(book, copy: copy)
      }
    }
    .navigationTitle(item.title).pageHeader(.immersive)
    .toolbarColorScheme(paperScheme, for: .navigationBar)
    .toolbarVisibility(.hidden, for: .tabBar)
    .preference(key: ReadingInShell.self, value: true)
    .task(id: attempt) { await open() }
    .task(id: item.id) { await space.loadFinished() }
  }

  private func reader(_ book: BookPublication, copy: ReadingCopy) -> some View {
    let adjustable = usesType(book)
    let epub: EPUBSettings? = if case .epub = book { style.value.epubSettings } else { nil }
    let simple = epub?.layout == .simple
    let leaf = adjustable ? window.displayed(at: page) : nil
    let printed = leaf?.isFixed == true
    let colors = style.value.palette(scheme)
    let printedScheme: ColorScheme = !isComic(book) && colors.dark ? .dark : scheme
    let mode = epub?.scheme(scheme) ?? (adjustable ? style.value.scheme(following: scheme) : printedScheme)
    let paper: Color = if let epub { epub.paper } else if adjustable {
      style.value.paper
    } else if case .pdf = book { colors.background } else { AppColor.document }
    let hidden = quiet && !voiceOver
    let choose: (Int) -> Void = { target in
      if isComic(book) { page = target } else { jump(to: target) }
    }
    return PagedViewport(hidden: hidden) { margins in
      pageView(book, copy: copy, margins: margins)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
          if let preview, preview != page {
            BookPagePreview(publication: book, page: preview, guide: guide, preferences: style.value,
              margins: margins)
              .allowsHitTesting(false).accessibilityHidden(true)
          }
        }
        .clipped()
        .background(paper, ignoresSafeAreaEdges: [])
        .environment(\.colorScheme, mode)
    } footer: {
      ReaderFooter(count: guide.pageCount, page: $page, preview: $preview, leaf: leaf, chapters: guide.chapters,
        marks: guide.marks, pages: { panel = .pages }, scrub: choose,
        appearance: isComic(book) ? nil : { panel = .appearance },
        appearanceValue: adjustable ? nil : pdfZoom.wrappedValue.label) {
          if case .pdf(let pdf) = book, let leaf, leaf.id == page, printed || leaf.isRecognized,
            copy.original?.allowsCopying == true {
            ScanAction(leaf: leaf, pdf: pdf).id(leaf.id)
          }
          if page + 1 == guide.pageCount {
            FinishBookButton(item: item, space: space).labelStyle(.iconOnly)
          }
        }
        .environment(\.colorScheme, paperScheme)
    }
    .background { paper.ignoresSafeArea().environment(\.colorScheme, mode) }
    .toolbar {
      ToolbarItem(placement: .principal) {
        Text(item.title).font(AppType.primary.weight(.semibold))
          .modifier(ReaderCaption())
          .environment(\.colorScheme, paperScheme)
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("book-reader-title")
      }.sharedBackgroundVisibility(.hidden)
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button { panel = .information } label: {
          PageActionLabel(title: "Book information", symbol: AppSymbol.information)
        }.accessibilityIdentifier("book-info")
        BookBookmarkRibbon(guide: guide, current: preview ?? page,
          available: bookmarksAvailable && preview == nil, saving: savingMark, toggle: bookmark) { target in
            guard preview == nil, bookmarksAvailable, !savingMark, guide.marks.contains(target) else { return }
            choose(target)
          }
      }
    }
    .sheet(item: $panel) { selection in
      switch selection {
      case .pages:
        BookPages(publication: book, guide: guide, current: page, preferences: style.value,
          bookmarksAvailable: bookmarksAvailable, history: history.entries(from: page),
          goBack: { entry in
            if let previous = history.back(from: page, to: entry) { page = previous }
          }, choose: choose)
      case .information:
        BookInformation(item: item, pages: guide.pageCount,
          attributes: copy.original?.documentAttributes ?? [:], file: copy.url, space: space,
          originalOnly: printed)
      case .appearance:
        NavigationStack {
          ReaderOptions(style: style, format: isPDF(book) ? .pdf : .epub)
            .navigationTitle("Reading settings").pageHeader()
            .toolbar {
              PageIconItem(placement: .confirmationAction) {
                MusicSheetClose(title: "Done", symbol: "checkmark", identifier: "reader-style-done")
              }
            }
        }
        .modifier(LibrarySheetPresentation(fraction: Self.settingsFraction))
        .presentationBackgroundInteraction(.enabled(upThrough: .fraction(Self.settingsFraction)))
        .environment(\.dynamicTypeSize, typeSize)
      }
    }
    .task(id: adjustable ? PageRequest(number: page, simple: simple) : nil) { [page] in
      guard adjustable else { return window.leaveReader() }
      await window.show(page, in: book, count: guide.pageCount, simple: simple)
      await window.prepareNeighbors(in: book)
    }
    .onChange(of: page) { _, target in
      checkCompletion(target, in: book)
    }
    .task(id: page) { [page] in
      guard page != scheduledPage else { return }
      if scene == .active { try? await Task.sleep(for: .milliseconds(250)) }
      guard !Task.isCancelled, page == self.page else { return }
      savePage(page)
    }
    .onChange(of: scene) { _, phase in
      if phase != .active { savePage(page) }
    }
    .onDisappear { savePage(page) }
  }

  private func usesType(_ book: BookPublication) -> Bool {
    switch book {
    case .pdf: style.value.mode == .reader
    case .epub: true
    case .comic: false
    }
  }

  @ViewBuilder private func pageView(_ book: BookPublication, copy: ReadingCopy, margins: EdgeInsets) -> some View {
    if usesType(book), let active = window.displayed(at: page) {
      let selection = Binding<Int?>(get: { window.displayed(at: page)?.id }, set: { index in
        if let index, active.id == page { page = index }
      })
      FeaturePager(items: window.pages, selection: selection,
        canSwipe: { active.canTurn }, commit: .afterSlide) { leaf in
          if let content = leaf.content {
            let title: String? = if case .epub = book {
              guide.chapters.first { $0.page == leaf.id }?.title
            } else { nil }
            let epub: EPUBSettings? = if case .epub = book { style.value.epubSettings } else { nil }
            ReadingPage(title: title, content: content, preferences: epub?.type ?? style.value,
              interaction: leaf.interaction, toggleControls: toggleControls, epub: epub)
              .id(epub?.layout)
              .pageMargins(margins)
          } else if let document = copy.original {
            if leaf.isFixed || leaf.id == page {
              PDFPages(document: document, leaf: leaf, jump: { target in
                if page == leaf.id { jump(to: target) }
              })
                .modifier(PDFPageColors(colors: style.value.palette(scheme)))
                .padding(margins)
                .accessibilityIdentifier("book-printed-page")
                .simultaneousGesture(tapToToggle)
            }
          }
        }
        .allowsHitTesting(active.id == page)
        .accessibilityIdentifier("reading-deck")
        .onChange(of: active.interaction.destination) { _, number in
          guard let number else { return }
          active.interaction.destination = nil
          if page == active.id { jump(to: number) }
        }
    } else if case .comic(let comic) = book {
      ComicPages(book: comic, page: $page, toggleControls: toggleControls).padding(margins)
    } else if case .pdf(let index) = book, let document = copy.original, !usesType(book) {
      OriginalPDF(document: document, index: index, page: $page, zoom: pdfZoom, jump: jump)
        .id(pdfZoom.wrappedValue.trimmed)
        .modifier(PDFPageColors(colors: style.value.palette(scheme)))
        .padding(margins)
        .simultaneousGesture(tapToToggle)
    } else {
      BookOpening()
    }
  }

  private var tapToToggle: some Gesture {
    TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { gesture in
      if case .second = gesture { toggleControls() }
    }
  }

  private func toggleControls() {
    guard !voiceOver else { return }
    quiet.toggle()
  }

  private func jump(to target: Int) {
    guard (0..<guide.pageCount).contains(target), page != target else { return }
    history.record(page)
    page = target
  }

  private func isPDF(_ book: BookPublication) -> Bool {
    if case .pdf = book { return true }
    return false
  }

  private func isComic(_ book: BookPublication) -> Bool {
    if case .comic = book { return true }
    return false
  }

  private var pdfZoom: Binding<PDFZoom> {
    Binding(get: { style.value.zoom }, set: { style.value.zoom = $0 })
  }

  private func bookmark() {
    guard bookmarksAvailable else { return }
    let saved = page
    guide.toggle(saved)
    guard let access = space.access else { return }
    savingMark = true
    Task {
      defer { savingMark = false }
      do {
        try await access.storage.saveBookGuide(guide, for: item, access: access)
      } catch is CancellationError {
      } catch {
        guard space.selected?.id == item.libraryID, space.access?.lease == access.lease else { return }
        guide.toggle(saved)
        space.notice = "Couldn’t save bookmarks."
      }
    }
  }

  private func checkCompletion(_ target: Int, in book: BookPublication) {
    if case .comic = book { return }
    let count = guide.pageCount
    guard target == count - 1 else { return }
    Task { [space, item] in await space.reachedBookPage(target, count: count, for: item) }
  }

  private func savePage(_ target: Int) {
    guard let access = space.access, target != scheduledPage,
      (0..<guide.pageCount).contains(target) else { return }
    let pageCount = guide.pageCount
    let previous = space.pendingPositionSave
    scheduledPage = target
    space.pendingPositionSave = Task { @MainActor [weak space, item, scheduled = $scheduledPage] in
      await previous?.value
      do {
        try await access.storage.saveMediaPosition(
          Double(target), item: item.id, library: item.libraryID, pageCount: pageCount, access: access)
        guard !Task.isCancelled, let space, space.selected?.id == item.libraryID,
          space.access?.lease == access.lease else { return }
        space.setLocalPosition(Double(target), for: item, pageCount: pageCount)
      } catch is CancellationError {
        return
      } catch {
        guard !Task.isCancelled, let space, space.selected?.id == item.libraryID,
          space.access?.lease == access.lease, scheduled.wrappedValue == target else { return }
        scheduled.wrappedValue = nil
        space.notice = "Couldn’t save your reading position."
      }
    }
  }

  private func open() async {
    if case .ready = state { return }
    state = .loading
    do {
      let copy = try await ReadingCopy.open(item, in: space)
      try Task.checkCancellation()
      await style.load(space.access)
      #if DEBUG
        if let initialMode { style.value.mode = initialMode }
      #endif
      let previous: BookGuide?
      do {
        previous = try await BookGuide.load(item, access: space.access)
      } catch is CancellationError {
        return
      } catch {
        previous = nil
      }
      try Task.checkCancellation()
      let book: BookPublication
      let updated: BookGuide
      do {
        book = try await BookPublication.open(copy.url, access: ReaderAccess(copy.source, access: space.access))
        updated = try await book.guide(updating: previous ?? BookGuide())
      } catch is CancellationError {
        throw ClientError.forbidden
      } catch {
        if !Task.isCancelled {
          if copy.temporary { space.readingFiles.discard(copy.url) }
          state = .handoff(copy)
        }
        return
      }
      try Task.checkCancellation()
      var saved = 0
      if let access = space.access {
        await space.pendingPositionSave?.value
        try Task.checkCancellation()
        guard space.selected?.id == item.libraryID else { return }
        do {
          saved = try await access.storage.restoreBookPage(
            item, pageCount: updated.pageCount, legacyPages: book.legacyPages, access: access)
          if !book.legacyPages.isEmpty, space.localPlace(for: item)?.pageCount == book.legacyPages.count {
            await space.loadPlaces(access)
            try Task.checkCancellation()
          }
        } catch is CancellationError {
          return
        } catch {
          guard !Task.isCancelled, space.selected?.id == item.libraryID else { return }
          space.notice = "Couldn’t restore your reading position."
        }
        if let previous {
          if previous != updated && (!updated.chapters.isEmpty || previous.pageCount > 0) {
            try? await access.storage.saveBookGuide(updated, for: item, access: access)
          }
        } else {
          space.notice = "Couldn’t load bookmarks. Reopen the book to try again."
        }
      }
      try Task.checkCancellation()
      let requested = initialPage.map { page in
        if previous?.pageCount == book.legacyPages.count, book.legacyPages.indices.contains(page) {
          return book.legacyPages[page]
        }
        return page
      }
      page = requested.flatMap { (0..<updated.pageCount).contains($0) ? $0 : nil } ?? saved
      if usesType(book) {
        await window.show(page, in: book, count: updated.pageCount, simple: !isPDF(book) && style.value.flow.layout == .simple)
        try Task.checkCancellation()
      }
      scheduledPage = saved
      guide = updated
      bookmarksAvailable = previous != nil
      #if DEBUG
        if let initialColors { style.value.pageColors = initialColors }
        if let initialZoom { style.value.zoom = initialZoom }
        if initialSettings { panel = .appearance }
      #endif
      state = .ready(copy, book)
      if page != saved {
        savePage(page)
        checkCompletion(page, in: book)
      }
      guard copy.temporary else { return }
      if case .pdf = book { await artwork.rememberFirstPage(copy.url, for: item) }
      if case .comic(let comic) = book { await artwork.rememberFirstPage(comic, for: item) }
    } catch {
      guard !Task.isCancelled else { return }
      if (error as? URLError)?.code == .dataLengthExceedsMaximum {
        state = .failed("This book exceeds the 512 MB reading limit.")
      } else if error as? ClientError == .forbidden {
        state = .failed("This account may not have download access to the book.")
      } else {
        state = .failed("Check the connection and try again.")
      }
    }
  }
}

private struct BookOpening: View {
  @State private var waiting = false
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    ZStack {
      ThemeBackdrop().ignoresSafeArea()
      if waiting {
        ProgressView("Opening book…")
          .font(AppType.notice)
          .foregroundStyle(.secondary)
          .transition(.opacity)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Opening book")
    .accessibilityIdentifier("book-opening")
    .task {
      do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
      withAnimation(reduced ? nil : AppMotion.feedback) { waiting = true }
    }
  }
}

struct BookInformation: View {
  let item: LibraryMedia
  let pages: Int
  let attributes: [AnyHashable: Any]
  var file: URL?
  var space: MediaSpace?
  var originalOnly = false

  private func embedded(_ key: PDFDocumentAttribute) -> String? {
    guard let value = attributes[key] as? String else { return nil }
    let text = value.prefix(500).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return text.isEmpty ? nil : text
  }

  private var facts: [MusicFact] {
    var facts = [
      MusicFact(title: "Format", value: file?.pathExtension.uppercased() ?? "PDF"),
      MusicFact(title: "Pages", value: pages.formatted()),
    ]
    if let year = item.year { facts.append(.init(title: "Year", value: String(year))) }
    let authors = item.authors.joined(separator: ", ")
    if !authors.isEmpty { facts.append(.init(title: "Author", value: authors)) }
    if let title = embedded(.titleAttribute), title != item.title {
      facts.append(.init(title: "PDF title", value: title))
    }
    if let author = embedded(.authorAttribute), author != authors {
      facts.append(.init(title: "PDF author", value: author))
    }
    if let subject = embedded(.subjectAttribute) {
      facts.append(.init(title: "PDF subject", value: subject))
    }
    return facts
  }

  var body: some View {
    MusicInformationSheet(title: "Book information", closeID: "close-book-information") {
      Text(item.title).font(AppType.identity).textSelection(.enabled)
      MusicMetadataContent(
        details: MusicDetails(genres: item.genres, overview: item.overview), kind: "Book", facts: facts)
      if originalOnly {
        Text("Reader is showing the printed page to preserve its layout. Text settings apply again on pages with reflowable text.")
          .font(AppType.notice).foregroundStyle(.secondary)
      }
      if let space { FinishBookButton(item: item, space: space) }
      if let file {
        ShareLink(item: file, preview: SharePreview(item.title, image: Image(systemName: "book"))) {
          Label("Share book", systemImage: AppSymbol.share)
        }
      }
    }
  }
}

private struct FinishBookButton: View {
  let item: LibraryMedia
  let space: MediaSpace

  var body: some View {
    let done = space.bookLists.contains(item.id, in: .finished)
    Button {
      Task { await space.toggleBook(item, in: .finished) }
    } label: {
      Label(done ? "Finished" : "Mark finished",
        systemImage: done ? "checkmark.circle.fill" : "checkmark.circle")
        .font(AppType.control).frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
    }
    .accessibilityHint(done ? "Undo finished" : "Add to Finished")
    .accessibilityIdentifier("book-mark-finished")
    .accessibilityAddTraits(done ? .isSelected : [])
    .accessibilityRemoveTraits(done ? [] : .isSelected)
    .disabled(space.savingBook)
  }
}
