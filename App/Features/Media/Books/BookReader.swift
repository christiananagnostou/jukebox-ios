import PDFKit
import SwiftUI

#if DEBUG
  @MainActor func bookReaderPreview(
    item: LibraryMedia = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
    singleLibrary: Bool = false, page: Int? = nil, mode: ReaderPreferences.Mode? = nil, colors: PDFColors? = nil
  ) -> some View {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: singleLibrary)
    return NavigationStack {
      BookReader(
        item: item, artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog),
        initialPage: page, initialMode: mode, initialColors: colors)
    }.tint(AppColor.tint)
  }

  #Preview("Books — Original with floating controls, dark system") {
    bookReaderPreview(singleLibrary: true, page: 0, mode: .original).preferredColorScheme(.dark)
  }

  #Preview("Books — Original PDF zoom controls in landscape", traits: .landscapeLeft) {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original)
  }

  #Preview("Books — Original PDF with amber ink at night") {
    bookReaderPreview(singleLibrary: true, page: 1, mode: .original, colors: .night)
  }

  #Preview("Books — opening a long PDF") {
    NavigationStack {
      BookOpening().navigationTitle("On distant shores").navigationBarTitleDisplayMode(.inline)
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
  #endif

  private enum Panel: Int, Identifiable {
    case pages, information, appearance, pdfColors
    var id: Int { rawValue }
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
  @State private var zoomFactor = 1.0
  @State private var jumpPresented = false
  @State private var pageEntry = ""
  @State private var returnPage: Int?
  @State private var page = 0
  @State private var scrubPage: Int?
  @State private var scheduledPage: Int?
  @State private var savingMark = false
  @State private var quiet = false
  @State private var window = ReaderWindow()
  @Environment(\.scenePhase) private var scene
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

  private var controlsScheme: ColorScheme {
    if case .ready(_, .pdf) = state, style.value.mode == .original, guide.pdfColors?.dark == true {
      return .dark
    }
    return scheme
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
        }
      case .handoff(let copy):
        ContentUnavailableView {
          Label(item.title, systemImage: "book")
        } description: {
          Text("Open this \(copy.url.pathExtension.uppercased()) in Books or another compatible reader.")
        } actions: {
          ShareLink(item: copy.url) { Label("Open in…", systemImage: "square.and.arrow.up") }
            .buttonStyle(.glassProminent).foregroundStyle(AppColor.onTint)
        }
      case .ready(let copy, let book):
        reader(book, copy: copy)
      }
    }
    .background(AppColor.canvas)
    .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
    .toolbarColorScheme(controlsScheme, for: .navigationBar)
    .toolbarVisibility(.hidden, for: .tabBar)
    .task(id: attempt) { await open() }
    .task(id: item.id) { await space.loadFinished() }
  }

  private func reader(_ book: BookPublication, copy: ReadingCopy) -> some View {
    let adjustable = usesType(book)
    let leaf = adjustable ? window.displayed(at: page) : nil
    let printed = leaf?.isFixed == true
    let colors = guide.pdfColors ?? .original
    let mode = adjustable ? style.value.theme.scheme(following: scheme) : controlsScheme
    let paper: Color = if adjustable {
      style.value.theme.paper
    } else if case .pdf = book { colors.background } else { AppColor.canvas }
    let hidden = quiet && !voiceOver
    return PagedViewport(hidden: hidden) { margins in
      pageView(book, copy: copy, margins: margins)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(paper, ignoresSafeAreaEdges: [])
        .environment(\.colorScheme, mode)
    } footer: {
      ReaderFooter(count: guide.pageCount, page: $page, scrubPage: $scrubPage, leaf: leaf,
        pages: { panel = .pages }, appearance: adjustable ? { panel = .appearance } : nil) {
          if case .pdf = book, !adjustable {
            PDFZoomMenu(zoom: pdfZoom, factor: zoomFactor,
              openColors: { panel = .pdfColors },
              goToPage: { pageEntry = ""; jumpPresented = true },
              previous: returnPage == page ? nil : returnPage,
              goBack: { if let returnPage { jump(to: returnPage) } })
          }
          if case .pdf(let pdf) = book, let leaf, leaf.id == page, printed || leaf.isRecognized,
            copy.original?.allowsCopying == true {
            ScanAction(leaf: leaf, pdf: pdf).id(leaf.id)
          }
          if page + 1 == guide.pageCount {
            FinishBookButton(item: item, space: space).labelStyle(.iconOnly).frame(minWidth: AppSize.target)
          }
        }
    }
    .background { paper.ignoresSafeArea().environment(\.colorScheme, mode) }
    .environment(\.colorScheme, controlsScheme)
    .alert("Go to page", isPresented: $jumpPresented) {
      TextField("Page number", text: $pageEntry).keyboardType(.numberPad)
      Button("Go") {
        if let target = Int(pageEntry), (1...max(1, guide.pageCount)).contains(target) {
          jump(to: target - 1)
        }
      }.disabled(!(1...max(1, guide.pageCount)).contains(Int(pageEntry) ?? 0))
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Enter a page from 1 to \(guide.pageCount).")
    }
    .toolbar {
      if case .pdf = book {
        ToolbarItem(placement: .principal) {
          ReaderModePicker(mode: $style.value.mode)
            .fixedSize(horizontal: true, vertical: false)
        }
      }
      ToolbarItemGroup(placement: .topBarTrailing) {
        Button("Book information", systemImage: "info.circle") { panel = .information }
          .accessibilityIdentifier("book-info")
        let marked = guide.marks.contains(page)
        Button(marked ? "Remove bookmark" : "Bookmark page",
          systemImage: marked ? "bookmark.fill" : "bookmark", action: bookmark)
          .accessibilityIdentifier("book-bookmark").disabled(savingMark)
          .accessibilityAddTraits(marked ? .isSelected : [])
      }
    }
    .sheet(item: $panel) { selection in
      switch selection {
      case .pages:
        BookPages(publication: book, guide: guide, current: page) { target in
          if case .pdf = book, !adjustable { jump(to: target) } else { page = target }
        }
      case .pdfColors:
        PDFColorsView(colors: colors) { updated in
          guide.pdfColors = updated == .original ? nil : updated
          savePDFSettings()
        }
      case .information:
        BookInformation(item: item, pages: guide.pageCount,
          attributes: copy.original?.documentAttributes ?? [:], file: copy.url, space: space,
          originalOnly: printed)
      case .appearance:
        NavigationStack {
          ReaderOptions(style: style).navigationTitle("Reading appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
              ToolbarItem(placement: .confirmationAction) {
                MusicSheetClose(title: "Done", symbol: "checkmark", identifier: "reader-style-done")
              }.sharedBackgroundVisibility(.hidden)
            }
        }.modifier(LibrarySheetPresentation())
      }
    }
    .task(id: adjustable ? page : nil) { [page] in
      guard adjustable else { return window.leaveReader() }
      await window.show(page, in: book, count: guide.pageCount)
      await window.prepareNeighbors(in: book)
    }
    .task(id: page) { [page] in
      guard page != scheduledPage else { return }
      if scene == .active { try? await Task.sleep(for: .milliseconds(250)) }
      guard !Task.isCancelled, page == self.page else { return }
      savePage(page)
    }
    .onChange(of: scene) { _, phase in
      if phase != .active { flushPage() }
    }
    .onDisappear { flushPage() }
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
      let selection = Binding<Int?>(get: { active.id }, set: { if let index = $0 { page = index } })
      FeaturePager(items: window.pages, selection: selection,
        canSwipe: { active.canTurn }) { leaf in
          if let content = leaf.content {
            let title: String? = if case .epub = book {
              guide.chapters.first { $0.page == leaf.id }?.title
            } else { nil }
            ReadingPage(title: title, content: content, preferences: style.value,
              interaction: leaf.interaction, toggleControls: toggleControls)
              .pageMargins(margins)
          } else if let document = copy.original {
            if leaf.isFixed || leaf.id == page {
              PDFPages(document: document, page: .constant(leaf.id), fixed: leaf)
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
          if page == active.id, (0..<guide.pageCount).contains(number) { page = number }
        }
    } else if case .comic(let comic) = book {
      ComicPages(book: comic, page: $page, toggleControls: toggleControls).padding(margins)
    } else if case .pdf(let index) = book, let document = copy.original {
      PDFPages(document: document, page: $page, zoom: usesType(book) ? nil : pdfZoom,
        index: index, factor: $zoomFactor)
        .modifier(PDFPageColors(colors: usesType(book) ? .original : guide.pdfColors ?? .original))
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
    returnPage = page
    page = target
  }

  private var pdfZoom: Binding<PDFZoom> {
    Binding(get: { guide.pdfZoom ?? .page }, set: { zoom in
      guard zoom != (guide.pdfZoom ?? .page) else { return }
      guide.pdfZoom = zoom
      savePDFSettings()
    })
  }

  private func savePDFSettings() {
    guard let access = space.access else { return }
    Task {
      do {
        try await access.storage.saveBookGuide(guide, for: item, access: access)
      } catch is CancellationError {
      } catch {
        guard space.selected?.id == item.libraryID, space.access?.lease == access.lease else { return }
        space.notice = "Couldn’t save PDF settings."
      }
    }
  }

  private func bookmark() {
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

  private func flushPage() {
    let target = scrubPage ?? page
    if scrubPage != nil {
      page = target
      scrubPage = nil
    }
    savePage(target)
  }

  private func savePage(_ target: Int) {
    guard let access = space.access, target != scheduledPage,
      (0..<guide.pageCount).contains(target) else { return }
    let pageCount = guide.pageCount
    let previous = space.pendingBookSave
    scheduledPage = target
    space.pendingBookSave = Task { @MainActor [weak space, item, scheduled = $scheduledPage] in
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
      let previous = await BookGuide.load(item, access: space.access)
      let book: BookPublication
      let updated: BookGuide
      do {
        book = try await BookPublication.open(copy.url, scans: ScanCache(copy.source, access: space.access))
        updated = try await book.guide(updating: previous)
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
        await space.pendingBookSave?.value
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
        if previous != updated && (!updated.chapters.isEmpty || previous.pageCount > 0) {
          try? await access.storage.saveBookGuide(updated, for: item, access: access)
        }
      }
      try Task.checkCancellation()
      let requested = initialPage.map { page in
        if previous.pageCount == book.legacyPages.count, book.legacyPages.indices.contains(page) {
          return book.legacyPages[page]
        }
        return page
      }
      page = requested.flatMap { (0..<updated.pageCount).contains($0) ? $0 : nil } ?? saved
      if usesType(book) {
        await window.show(page, in: book, count: updated.pageCount)
        try Task.checkCancellation()
      }
      scheduledPage = saved
      guide = updated
      #if DEBUG
        if let initialColors { guide.pdfColors = initialColors }
      #endif
      state = .ready(copy, book)
      if page != saved { savePage(page) }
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
      AppColor.canvas.ignoresSafeArea()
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
          Label("Share book", systemImage: "square.and.arrow.up")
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
        .font(AppType.control).frame(minHeight: AppSize.target).contentShape(.rect)
    }
    .accessibilityHint(done ? "Undo finished" : "Add to Finished")
    .accessibilityIdentifier("book-mark-finished")
    .accessibilityAddTraits(done ? .isSelected : [])
    .disabled(space.savingBook)
  }
}
