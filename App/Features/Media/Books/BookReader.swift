import PDFKit
import SwiftUI

#if DEBUG
  #Preview("Books — scrolling Paper chapter in dark mode") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
    NavigationStack {
      BookReader(
        item: LibraryMedia(id: "fieldwork", title: "Fieldwork", kind: .book, format: "epub"),
        artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog))
    }.preferredColorScheme(.dark).tint(AppColor.tint)
  }

  #Preview("Books — restored PDF, page two") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    NavigationStack {
      BookReader(
        item: LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
        artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog),
        initialPage: 1)
    }.tint(AppColor.tint)
  }

  #Preview("Books — selectable text and illustration, printed folio 02") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    NavigationStack {
      BookReader(
        item: LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
        artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog),
        initialPage: 1, initialMode: .reader)
    }.preferredColorScheme(.dark).tint(AppColor.tint)
  }
#endif

struct BookReader: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let space: MediaSpace
  var initialPage: Int?
  #if DEBUG
    var initialMode: ReaderPreferences.Mode?
  #endif

  private enum Panel: Int, Identifiable {
    case pages, information, appearance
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
  @State private var page = 0
  @State private var scrubPage: Int?
  @State private var scheduledPage: Int?
  @State private var savingMark = false
  @State private var quiet = false
  private struct PageRequest: Equatable {
    let page: Int
    let mode: ReaderPreferences.Mode
  }

  @State private var extracted: (page: Int, presentation: BookPublication.Presentation)?

  private var originalOnly: Bool {
    guard extracted?.page == page, case .originalOnly = extracted?.presentation else { return false }
    return true
  }
  @Environment(\.scenePhase) private var scene
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    Group {
      switch state {
      case .loading: opening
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
    .modifier(MusicNavigationChrome())
    .toolbarColorScheme(scheme, for: .navigationBar)
    .toolbarVisibility(.hidden, for: .tabBar)
    .task(id: attempt) { await open() }
  }

  private var opening: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      Skeleton().frame(width: 146, height: 26).padding(.bottom)
      ForEach(0..<9) { line in
        Skeleton().frame(height: 12).padding(.trailing, line == 8 ? 90 : 0)
      }
      Spacer()
    }.padding(AppSpacing.section).accessibilityElement(children: .ignore)
      .accessibilityLabel("Opening book")
  }

  private func reader(_ book: BookPublication, copy: ReadingCopy) -> some View {
    let adjustable = usesType(book)
    let mode = adjustable ? style.value.theme.scheme(following: scheme) : scheme
    let paper = adjustable ? style.value.theme.paper : AppColor.canvas
    let hidden = quiet && !voiceOver
    return VStack(spacing: 0) {
      pageView(book, copy: copy)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .background(paper, ignoresSafeAreaEdges: hidden ? .all : [])
        .environment(\.colorScheme, mode)
      if !hidden {
        if page + 1 == guide.pageCount { FinishBookButton(item: item, space: space) }
        ReaderFooter(count: guide.pageCount, page: $page, scrubPage: $scrubPage,
          pages: { panel = .pages }, appearance: adjustable ? { panel = .appearance } : nil)
      }
    }
    .background(AppColor.canvas.ignoresSafeArea())
    .statusBarHidden(hidden)
    .toolbarVisibility(hidden ? .hidden : .visible, for: .navigationBar)
    .toolbar {
      if case .pdf = book, extracted != nil, !originalOnly {
        ToolbarItem(placement: .principal) {
          ReaderModePicker(mode: $style.value.mode)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(extracted?.page != page)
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
        BookPages(publication: book, guide: guide, current: page) { page = $0 }
      case .information:
        BookInformation(item: item, pages: guide.pageCount,
          attributes: copy.original?.documentAttributes ?? [:], file: copy.url, space: space,
          originalOnly: originalOnly)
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
    .task(id: PageRequest(page: page, mode: style.value.mode)) { [page, mode = style.value.mode] in
      if case .comic = book { return }
      if extracted?.page == page {
        if mode == .original { return }
        if case .reader = extracted?.presentation { return }
      }
      let result = await book.presentation(page, mode: mode)
      guard !Task.isCancelled, page == self.page else { return }
      extracted = (page, result)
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
    case .pdf: style.value.mode == .reader && !originalOnly
    case .epub: true
    case .comic: false
    }
  }

  @ViewBuilder private func pageView(_ book: BookPublication, copy: ReadingCopy) -> some View {
    if usesType(book) {
      if extracted?.page == page, case .reader(let content) = extracted?.presentation {
        let title: String? = if case .epub = book { guide.chapters.first { $0.page == page }?.title } else { nil }
        reading(content, title: title)
      } else { opening }
    } else if case .comic(let comic) = book {
      ComicPages(book: comic, page: $page, toggleControls: toggleControls)
    } else if let document = copy.original {
      PDFPages(document: document, page: $page)
        .simultaneousGesture(
          TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { gesture in
            if case .second = gesture { toggleControls() }
          })
    } else {
      ContentUnavailableView("Couldn’t display this page", systemImage: "doc")
    }
  }

  private func reading(_ content: ReaderPageContent, title: String?) -> some View {
    ReadingPage(title: title, content: content, preferences: style.value,
      turn: { step in
        let target = page + step
        if (0..<guide.pageCount).contains(target) { page = target }
      }, toggleControls: toggleControls)
      .id(page)
  }

  private func toggleControls() {
    guard !voiceOver else { return }
    withAnimation(reduced ? nil : AppMotion.selection) { quiet.toggle() }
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
        book = try await BookPublication.open(copy.url)
        updated = try await book.guide(updating: previous)
      } catch {
        if !Task.isCancelled { state = .handoff(copy) }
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
            item, pageCount: updated.pageCount, access: access)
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
      page = initialPage.flatMap { (0..<updated.pageCount).contains($0) ? $0 : nil } ?? saved
      scheduledPage = saved
      guide = updated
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
        Text("This page needs its original layout. Reader works on pages with selectable text in a clear reading order.")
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

private struct PDFPages: UIViewRepresentable {
  let document: PDFDocument
  @Binding var page: Int

  func makeCoordinator() -> Coordinator { Coordinator(page: $page) }
  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.backgroundColor = .clear
    view.displayMode = .singlePage
    view.displayDirection = .horizontal
    view.usePageViewController(true)
    view.document = document
    view.autoScales = true
    if let initial = document.page(at: page) { view.go(to: initial) }
    NotificationCenter.default.addObserver(
      context.coordinator, selector: #selector(Coordinator.changed),
      name: .PDFViewPageChanged, object: view)
    return view
  }
  func updateUIView(_ view: PDFView, context: Context) {
    if let target = document.page(at: page), view.currentPage !== target {
      context.coordinator.updating = true
      defer { context.coordinator.updating = false }
      view.go(to: target)
    }
  }
  @MainActor final class Coordinator: NSObject {
    let page: Binding<Int>
    var updating = false
    init(page: Binding<Int>) { self.page = page }
    @objc func changed(_ note: Notification) {
      guard !updating, let view = note.object as? PDFView, let doc = view.document,
        let current = view.currentPage
      else { return }
      let index = doc.index(for: current)
      if index < doc.pageCount, index != page.wrappedValue { page.wrappedValue = index }
    }
  }
}
