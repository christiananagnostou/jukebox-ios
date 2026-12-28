import SwiftUI

#if DEBUG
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

  private enum Mode: String { case pages = "Pages", chapters = "Contents", marks = "Bookmarks" }
  let publication: BookPublication
  let guide: BookGuide
  let preferences: ReaderPreferences
  let current: Int
  let choose: (Int) -> Void
  @State private var text: String
  @State private var mode = Mode.pages
  @State private var result = Result.all
  @State private var excerpt: Excerpt?
  @State private var requestedScan: Int?
  @State private var scanRevision = 0
  @Environment(\.dismiss) private var dismiss

  init(publication: BookPublication, guide: BookGuide, current: Int,
    preferences: ReaderPreferences = ReaderPreferences(), text: String = "",
    choose: @escaping (Int) -> Void) {
    self.publication = publication
    self.guide = guide
    self.preferences = preferences
    self.current = current
    self.choose = choose
    _text = State(initialValue: text)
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
    [.pages] + (guide.chapters.isEmpty ? [] : [.chapters]) + (guide.marks.isEmpty ? [] : [.marks])
  }

  private var excerptTitle: String {
    if case .epub = publication { return "Footnote" }
    return "Recognized text"
  }

  @ViewBuilder private var pages: some View {
    switch result {
    case .all:
      VStack(spacing: 0) {
        if modes.count > 1 {
          LibraryCategoryTabs(choices: modes, selection: mode, idPrefix: "book-pages-",
            title: { $0.rawValue }, select: { mode = $0 }).pagePadding()
        }
        switch mode {
        case .pages:
          grid(0..<guide.pageCount, focus: current)
        case .chapters, .marks:
          ScrollView {
            BookGuideRows(chapters: mode == .chapters ? guide.chapters : guide.bookmarks,
              current: current, choose: jump).pagePadding()
          }
        }
      }
    case .searching:
      VStack(spacing: AppSpacing.group) {
        Skeleton(radius: AppRadius.tile).frame(width: AppSize.bookPlaceholder.width, height: AppSize.bookPlaceholder.height)
        Text("Finding pages…").font(AppType.primary).foregroundStyle(.secondary)
      }
    case .matches(_, let matches):
      VStack(spacing: AppSpacing.detail) {
        if case .pdf(let pdf) = publication, !matches.candidates.isEmpty {
          ScanBatch(pdf: pdf, candidates: matches.candidates) { scanRevision += 1 }
        }
        if matches.pages.isEmpty {
          ContentUnavailableView(
            "No matching pages", systemImage: "text.magnifyingglass",
            description: Text("Search includes selectable and recognized text."))
        } else {
          grid(matches.pages, focus: nil)
        }
      }
    case .unavailable:
      ContentUnavailableView(
        "Search unavailable", systemImage: "text.magnifyingglass",
        description: Text("Clear the search to browse by page."))
    }
  }

  var body: some View {
    NavigationStack {
      Group {
        if case .comic = publication {
          pages
        } else {
          pages.searchable(
            text: $text, placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Find text in this book")
        }
      }
      .themeCanvas()
      .navigationTitle("Pages")
      .pageHeader()
      .navigationDestination(item: $excerpt) { match in
        BookSearchExcerpt(title: excerptTitle, page: match.page, text: match.body) { jump(match.page) }
      }
    }
    .presentationDragIndicator(.visible)
    .accessibilityAction(.escape) { dismiss() }
    .task(id: requestedScan) {
      guard let page = requestedScan, case .pdf(let pdf) = publication else { return }
      do {
        let body = try await pdf.recognizedText(at: page)
        guard !Task.isCancelled, requestedScan == page else { return }
        if let body { excerpt = Excerpt(page: page, body: body) } else { jump(page) }
      } catch {
        guard !Task.isCancelled, requestedScan == page else { return }
        result = .unavailable
      }
      requestedScan = nil
    }
    .task(id: Search(query: text, revision: scanRevision)) {
      requestedScan = nil
      let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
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
      if !Task.isCancelled { result = .matches(query, pages) }
    } catch {
      if !Task.isCancelled { result = .unavailable }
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
    PageGrid(position: focus) {
      ForEach(pages, id: \.self) { page in
        Button {
          if case .matches(_, let hits) = result, let match = hits.excerpts[page] {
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

private struct PageGrid<Content: View>: View {
  @State var position: Int?
  @ViewBuilder let content: () -> Content
  @ScaledMetric private var columnWidth = 96.0

  var body: some View {
    ScrollView {
      LazyVGrid(
        columns: [.init(.adaptive(minimum: min(columnWidth, 170)), spacing: AppSpacing.block)],
        spacing: AppSpacing.section, content: content
      )
      .scrollTargetLayout()
      .pagePadding().padding(.vertical, AppSpacing.block)
    }
    .scrollPosition(id: $position, anchor: .center)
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
