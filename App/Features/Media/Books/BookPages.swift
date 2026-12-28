import SwiftUI

#if DEBUG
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
  let current: Int
  let choose: (Int) -> Void
  @State private var text: String
  @State private var mode = Mode.pages
  @State private var result = Result.all
  @State private var excerpt: Excerpt?
  @State private var requestedScan: Int?
  @State private var scanRevision = 0
  @Environment(\.dismiss) private var dismiss
  @ScaledMetric private var columnWidth = 96.0

  init(publication: BookPublication, guide: BookGuide, current: Int, text: String = "",
    choose: @escaping (Int) -> Void) {
    self.publication = publication
    self.guide = guide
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
      .toolbar {
        PageIconItem(placement: .cancellationAction) {
          MusicSheetClose(title: "Close pages", symbol: AppSymbol.close, identifier: "close-book-pages")
        }
      }
    }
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
    ScrollViewReader { proxy in
      ScrollView {
        LazyVGrid(
          columns: [.init(.adaptive(minimum: min(columnWidth, 170)), spacing: AppSpacing.block)],
          spacing: AppSpacing.section
        ) {
          ForEach(pages, id: \.self) { page in
            Button {
              if case .matches(_, let hits) = result, let match = hits.excerpts[page] {
                switch match {
                case .footnote(let body): excerpt = Excerpt(page: page, body: body)
                case .scan: requestedScan = page
                }
              } else { jump(page) }
            } label: {
              PageThumbnail(publication: publication, page: page, selected: page == current)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Page \(page + 1)")
            .accessibilityAddTraits(page == current ? .isSelected : [])
            .accessibilityIdentifier("book-page-\(page + 1)")
          }
        }.pagePadding().padding(.vertical, AppSpacing.block)
      }
      .scrollDismissesKeyboard(.interactively)
      .onAppear {
        if let focus { proxy.scrollTo(focus, anchor: .center) }
      }
    }
  }
}

private struct PageThumbnail: View {
  let publication: BookPublication
  let page: Int
  let selected: Bool
  @State private var image: CGImage?

  var body: some View {
    VStack(spacing: AppSpacing.compact) {
      RoundedRectangle(cornerRadius: AppRadius.artwork)
        .fill(AppColor.quiet)
        .aspectRatio(0.708, contentMode: .fit)
        .overlay {
          if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
          } else if case .epub(let book) = publication {
            Text(book.pages[page].text.prefix(350))
              .font(AppType.support).multilineTextAlignment(.leading)
              .padding(AppSpacing.compact)
          }
        }
        .clipShape(.rect(cornerRadius: AppRadius.artwork))
        .overlay {
          if selected {
            RoundedRectangle(cornerRadius: AppRadius.tile)
              .strokeBorder(AppColor.tint, lineWidth: 2.5).padding(-AppSpacing.detail)
          }
        }
      Text("\(page + 1)").font(AppType.control.monospacedDigit())
        .foregroundStyle(selected ? AppColor.tint : Color.secondary)
    }.contentShape(.rect)
      .task(id: page) {
        let value = await publication.thumbnail(page)
        if !Task.isCancelled { image = value }
      }
  }
}
