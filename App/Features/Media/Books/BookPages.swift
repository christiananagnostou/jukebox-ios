import SwiftUI

#if DEBUG
  #Preview("Books — shared navigation and recent locations") {
    var guide = BookGuide()
    let _ = guide.update(count: 3, chapters: [
      .init(page: 0, title: "Introduction"), .init(page: 1, title: "A changing shoreline"),
    ])
    let _ = guide.toggle(1)
    let url = Bundle.main.resourceURL!.appendingPathComponent("Fixtures/shores.pdf")
    var history = ReaderHistory()
    let _ = history.record(0)
    let _ = history.record(1)
    BookPages(publication: .pdf(PDFPageIndex(url: url)), guide: guide, current: 2,
      history: history.entries(from: 2), goBack: { _ in }, choose: { _ in }).tint(AppColor.tint)
  }

  #Preview("Books — saved page ribbon on light and dark paper") {
    HStack(spacing: AppSpacing.block) {
      ForEach([Color.white, Color.black], id: \.self) { paper in
        RoundedRectangle(cornerRadius: AppRadius.artwork)
          .fill(paper).aspectRatio(0.708, contentMode: .fit)
          .overlay(alignment: .topTrailing) { SavedPageRibbon() }
      }
    }.padding().background(AppColor.panel)
  }

  #Preview("Books — scanned search result in dark mode") {
    NavigationStack {
      BookSearchExcerpt(title: "Recognized text", page: 0, text: "The first light over the meadow.") {}
    }
    .tint(AppColor.tint).preferredColorScheme(.dark)
  }
#endif

private struct BookSearchExcerpt: View {
  let title: String
  let page: Int
  let text: String
  let jump: () -> Void

  var body: some View {
    ScrollView {
      Text(text).textSelection(.enabled).font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pagePadding().padding(.vertical, AppSpacing.block)
    }
    .themeCanvas()
    .navigationTitle(title)
    .pageHeader()
    .safeAreaInset(edge: .bottom) {
      MediaStartButton(title: "Open page \(page + 1)", reading: true, identifier: "book-open-match", action: jump)
        .pagePadding().padding(.vertical, AppSpacing.compact)
    }
  }
}

struct BookPages: View {
  private enum Result {
    case all, searching
    case matches(String, BookSearchResults)
    case unavailable
  }

  private enum Mode: String {
    case pages = "Pages", chapters = "Contents", marks = "Bookmarks", search = "Search"
  }
  let publication: BookPublication
  let guide: BookGuide
  let preferences: ReaderPreferences
  let current: Int
  let bookmarksAvailable: Bool
  let history: [ReaderHistory.Entry]
  let goBack: ((ReaderHistory.Entry) -> Void)?
  let choose: (Int) -> Void
  @State private var text: String
  @State private var mode: Mode
  @State private var result = Result.all
  @State private var excerpt: Excerpt?
  @State private var requestedScan: Int?
  @State private var scanRevision = 0
  @Environment(\.dismiss) private var dismiss

  init(publication: BookPublication, guide: BookGuide, current: Int,
    preferences: ReaderPreferences = ReaderPreferences(), text: String = "",
    bookmarksAvailable: Bool = true, history: [ReaderHistory.Entry] = [],
    goBack: ((ReaderHistory.Entry) -> Void)? = nil,
    choose: @escaping (Int) -> Void) {
    self.publication = publication
    self.guide = guide
    self.preferences = preferences
    self.current = current
    self.bookmarksAvailable = bookmarksAvailable
    self.history = history
    self.goBack = goBack
    self.choose = choose
    _text = State(initialValue: text)
    _mode = State(initialValue: text.isEmpty ? .pages : .search)
  }

  #if DEBUG
    init(url: URL, count: Int, current: Int, text: String = "", choose: @escaping (Int) -> Void) {
      var guide = BookGuide()
      guide.update(count: count, chapters: [])
      self.init(publication: .pdf(PDFPageIndex(url: url)), guide: guide, current: current,
        text: text, choose: choose)
    }
  #endif

  private func jump(_ selected: Int) {
    choose(selected)
    dismiss()
  }

  private var modes: [Mode] {
    if case .comic = publication {
      return [.pages] + (guide.chapters.isEmpty ? [] : [.chapters]) + [.marks]
    }
    return [.pages, .chapters, .search, .marks]
  }

  private var activeQuery: String {
    mode == .search ? text.trimmingCharacters(in: .whitespacesAndNewlines) : ""
  }

  private var excerptTitle: String {
    if case .epub = publication { return "Footnote" }
    return "Recognized text"
  }

  @ViewBuilder private var destination: some View {
    switch mode {
    case .pages:
      grid(0..<guide.pageCount, focus: current)
    case .chapters:
      if guide.chapters.isEmpty {
        ContentUnavailableView("No contents", systemImage: "list.bullet",
          description: Text("This book does not provide a table of contents."))
      } else {
        guideRows(guide.chapters)
      }
    case .marks:
      if !bookmarksAvailable {
        ContentUnavailableView("Bookmarks unavailable", systemImage: "bookmark.slash",
          description: Text("Reopen the book to try again."))
      } else if guide.marks.isEmpty {
        ContentUnavailableView("No bookmarks", systemImage: "bookmark",
          description: Text("Bookmark a page while reading to find it here."))
      } else {
        guideRows(guide.bookmarks)
      }
    case .search:
      searchResults
    }
  }

  private func guideRows(_ chapters: [BookGuide.Chapter]) -> some View {
    ScrollView {
      BookGuideRows(chapters: chapters, current: current, choose: jump).pagePadding()
    }
    .contentMargins(.vertical, AppSpacing.compact, for: .scrollContent)
    .accessibilityIdentifier("book-guide-rows")
  }

  @ViewBuilder private var searchResults: some View {
    switch result {
    case .all:
      ContentUnavailableView("Find text", systemImage: "magnifyingglass",
        description: Text("Search for words or phrases in this book."))
    case .searching:
      VStack(spacing: AppSpacing.group) {
        Skeleton(radius: AppRadius.tile).frame(width: AppSize.bookPlaceholder.width, height: AppSize.bookPlaceholder.height)
        Text("Finding pages…").font(AppType.primary).foregroundStyle(.secondary)
      }
    case .matches(_, let matches):
      if matches.pages.isEmpty {
        ContentUnavailableView(
          "No matching pages", systemImage: "text.magnifyingglass",
          description: Text("Search includes selectable and recognized text."))
      } else {
        grid(matches.pages, focus: nil)
      }
    case .unavailable:
      ContentUnavailableView(
        "Search unavailable", systemImage: "text.magnifyingglass",
        description: Text("Try the search again, or choose Pages to browse."))
    }
  }

  private var navigationBar: some View {
    VStack(spacing: 0) {
      LibraryControlRow {
        LibraryCategoryTabs(choices: modes, selection: mode, idPrefix: "book-pages-",
          title: { $0.rawValue }, select: { mode = $0 })
      }
      if mode == .search, case .matches(_, let matches) = result,
        case .pdf(let pdf) = publication, !matches.candidates.isEmpty {
        ScanBatch(pdf: pdf, candidates: matches.candidates) { scanRevision += 1 }
      }
    }
    .contentShape(.rect)
  }

  var body: some View {
    PageDrawer {
      destination
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaBar(edge: .top, spacing: 0) { navigationBar }
        .pageBar(.bottom) {
          if let previous = history.first, let goBack {
            Menu {
              ForEach(history) { entry in
                Button(guide.locationMenuTitle(for: entry.page, action: "Return to page")) {
                  goBack(entry)
                  dismiss()
                }
              }
            } label: {
              Label("Back to page \(previous.page + 1)", systemImage: "arrow.uturn.backward")
                .labelStyle(.titleAndIcon).font(AppType.control)
                .padding(.vertical, AppSpacing.inset).pageControlLabel().contentShape(.capsule)
            } primaryAction: {
              goBack(previous)
              dismiss()
            }
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .menuOrder(.fixed)
            .accessibilityHint("Touch and hold to see recent locations.")
            .pagePadding().padding(.vertical, AppSpacing.compact)
          }
        }
        .scrollEdgeEffectHidden(true, for: .bottom)
        .modifier(BookNavigationSearch(active: mode == .search, text: $text))
        .themeCanvas()
        .navigationTitle("Book navigation")
        .pageHeader()
        .navigationDestination(item: $excerpt) { match in
          BookSearchExcerpt(title: excerptTitle, page: match.page, text: match.body) { jump(match.page) }
        }
    }
    .accessibilityAction(.escape) { dismiss() }
    .task(id: requestedScan) {
      guard mode == .search, let page = requestedScan, case .pdf(let pdf) = publication else { return }
      do {
        let body = try await pdf.recognizedText(at: page)
        guard !Task.isCancelled, mode == .search, requestedScan == page else { return }
        if let body { excerpt = Excerpt(page: page, body: body) } else { jump(page) }
      } catch {
        guard !Task.isCancelled, mode == .search, requestedScan == page else { return }
        result = .unavailable
      }
      requestedScan = nil
    }
    .task(id: Search(query: activeQuery, revision: scanRevision)) {
      requestedScan = nil
      let query = activeQuery
      guard !query.isEmpty else {
        result = .all
        return
      }
      if case .matches(let previous, _) = result, previous == query {
        await search(query)
        return
      }
      result = .searching
      do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
      await search(query)
    }
  }

  private func search(_ query: String) async {
    do {
      let pages = try await publication.matches(query)
      if !Task.isCancelled, activeQuery == query { result = .matches(query, pages) }
    } catch {
      if !Task.isCancelled, activeQuery == query { result = .unavailable }
    }
  }

  private struct Excerpt: Hashable {
    let page: Int
    let body: String
  }

  private struct Search: Equatable {
    let query: String
    let revision: Int
  }

  private func grid<Pages: RandomAccessCollection<Int>>(_ pages: Pages, focus: Int?) -> some View {
    PageGrid(focus: focus) {
      ForEach(pages, id: \.self) { page in
        Button {
          if mode == .search, case .matches(_, let hits) = result, let match = hits.excerpts[page] {
            switch match {
            case .footnote(let body): excerpt = Excerpt(page: page, body: body)
            case .scan: requestedScan = page
            }
          } else { jump(page) }
        } label: {
          PageThumbnail(publication: publication, page: page, guide: guide,
            preferences: preferences, selected: page == current)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(page + 1)")
        .accessibilityValue(guide.marks.contains(page) ? "Bookmarked" : "")
        .accessibilityAddTraits(page == current ? .isSelected : [])
        .accessibilityIdentifier("book-page-\(page + 1)")
      }
    }
  }
}

private struct BookNavigationSearch: ViewModifier {
  let active: Bool
  @Binding var text: String

  @ViewBuilder func body(content: Content) -> some View {
    if active {
      content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always),
        prompt: "Find text in this book")
    } else {
      content
    }
  }
}

private struct PageGrid<Content: View>: View {
  let focus: Int?
  @ViewBuilder let content: () -> Content
  @State private var position = ScrollPosition(idType: Int.self)
  @ScaledMetric private var columnWidth = 96.0

  var body: some View {
    ScrollView {
      LazyVGrid(
        columns: [.init(.adaptive(minimum: min(columnWidth, 170)), spacing: AppSpacing.block)],
        spacing: AppSpacing.section, content: content
      )
      .scrollTargetLayout()
      .pagePadding()
    }
    .contentMargins(.vertical, AppSpacing.section, for: .scrollContent)
    .scrollPosition($position, anchor: .center)
    .onScrollGeometryChange(for: EdgeInsets.self) { $0.contentInsets } action: { _, _ in
      guard let focus, !position.isPositionedByUser else { return }
      position.scrollTo(id: focus, anchor: .center)
    }
    .scrollDismissesKeyboard(.interactively)
    .accessibilityIdentifier("book-page-grid")
  }
}

private struct SavedPageRibbon: View {
  var body: some View {
    Image(systemName: "bookmark.fill")
      .font(AppType.notice.weight(.semibold))
      .foregroundStyle(.primary)
      .padding(AppSpacing.detail + 2)
      .background(.regularMaterial, in: .circle)
      .padding(AppSpacing.detail)
      .accessibilityHidden(true)
  }
}

private struct PageThumbnail: View {
  let publication: BookPublication
  let page: Int
  let guide: BookGuide
  let preferences: ReaderPreferences
  let selected: Bool

  var body: some View {
    VStack(spacing: AppSpacing.compact) {
      RoundedRectangle(cornerRadius: AppRadius.artwork)
        .fill(AppColor.quiet)
        .aspectRatio(0.708, contentMode: .fit)
        .overlay {
          BookPagePreview(publication: publication, page: page, guide: guide, preferences: preferences)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        .clipShape(.rect(cornerRadius: AppRadius.artwork))
        .overlay(alignment: .topTrailing) {
          if guide.marks.contains(page) { SavedPageRibbon() }
        }
        .overlay {
          if selected {
            RoundedRectangle(cornerRadius: AppRadius.tile)
              .strokeBorder(AppColor.tint, lineWidth: 2.5).padding(-AppSpacing.detail)
          }
        }
      Text("\(page + 1)").font(AppType.control.monospacedDigit())
        .foregroundStyle(selected ? AppColor.tint : Color.secondary)
    }.contentShape(.rect)
  }
}

struct BookPagePreview: View {
  let publication: BookPublication
  let page: Int
  let guide: BookGuide
  let preferences: ReaderPreferences
  var margins: EdgeInsets?
  @Environment(\.colorScheme) private var scheme
  @State private var snapshot: Snapshot?
  @State private var requested: Int?
  @State private var rendering = false

  private enum Snapshot {
    case image(CGImage, PDFColors?)
    case text(ReaderLeaf, String?)
  }

  private var epub: EPUBSettings? {
    if case .epub = publication { preferences.epubSettings } else { nil }
  }

  private var type: ReaderPreferences { epub?.type ?? preferences }
  private var paper: Color { epub?.paper ?? type.paper }

  var body: some View {
    Group {
      switch snapshot {
      case .image(let pixels, let colors):
        let image = Image(decorative: pixels, scale: 1).resizable().scaledToFit()
        if let colors {
          image.modifier(PDFPageColors(colors: colors)).padding(margins ?? EdgeInsets())
        } else {
          image.padding(margins ?? EdgeInsets())
        }
      case .text(let leaf, let title):
        if let content = leaf.content {
          ReadingPage(title: title, content: content, preferences: type,
            interaction: leaf.interaction, toggleControls: {}, epub: epub)
            .id(leaf.id).pageMargins(margins ?? EdgeInsets())
        }
      case nil: Color.clear
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      if snapshot != nil {
        if case .image(_, let colors) = snapshot {
          colors?.background ?? AppColor.document
        } else { paper }
      }
    }
    .onChange(of: page, initial: true) {
      requested = page
      rendering = true
    }
    .onDisappear {
      snapshot = nil
      rendering = false
    }
    .task(id: rendering) { [rendering] in
      guard rendering else { return }
      while let target = requested, !Task.isCancelled {
        requested = nil
        let result = await load(target)
        guard !Task.isCancelled else { return }
        snapshot = result
        if margins != nil {
          do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
        }
      }
      self.rendering = false
    }
  }

  private func load(_ page: Int) async -> Snapshot? {
    let large = margins != nil
    switch publication {
    case .pdf(let index) where preferences.mode == .original:
      let raw = await index.thumbnail(page, large: large, trimmed: preferences.zoom.trimmed)
      return raw.map { .image($0, preferences.palette(scheme)) }
    case .comic(let comic):
      return await comic.thumbnail(at: page).map { .image($0, nil) }
    case .pdf, .epub:
      let leaf = ReaderLeaf(page)
      await leaf.prepare(in: publication, simple: epub?.layout == .simple)
      guard !Task.isCancelled else { return nil }
      if let content = leaf.content {
        let title: String? = if case .epub = publication {
          guide.chapters.first { $0.page == page }?.title
        } else { nil }
        if large { return .text(leaf, title) }
        return textThumbnail(content, title: title).map { .image($0, nil) }
      }
      if case .pdf(let index) = publication, let image = await index.thumbnail(page, large: large) {
        return .image(image, preferences.palette(scheme))
      }
      return nil
    }
  }

  private func textThumbnail(_ content: ReaderPageContent, title: String?) -> CGImage? {
    let size = CGSize(width: 360, height: 508)
    let inset = type.flow.inset
    let width = size.width - 2 * inset
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let mode = epub?.scheme(scheme) ?? type.scheme(following: scheme)
    let traits = UITraitCollection(userInterfaceStyle: mode == .dark ? .dark : .light)
    return UIGraphicsImageRenderer(size: size, format: format).image { context in
      traits.performAsCurrent {
        UIColor(paper).setFill()
        context.fill(CGRect(origin: .zero, size: size))
        var area = CGRect(x: inset, y: AppSpacing.section, width: width, height: size.height)
        if let title {
          (title as NSString).draw(in: CGRect(origin: area.origin, size: CGSize(width: width, height: 32)),
            withAttributes: [.font: UIFont.boldSystemFont(ofSize: 22),
              .foregroundColor: UIColor(epub?.ink ?? type.ink)])
          area.origin.y += 48
        }
        ReaderTypography(preferences: type, base: 17, epub: epub).format(content, width: width)
          .draw(with: area, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
      }
    }.cgImage
  }
}
