import SwiftUI

struct BookPages: View {
  private enum Result {
    case all, searching
    case matches([Int])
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
        Skeleton(radius: AppRadius.tile).frame(width: 96, height: 135)
        Text("Finding pages…").font(AppType.primary).foregroundStyle(.secondary)
      }
    case .matches(let matches):
      if matches.isEmpty {
        ContentUnavailableView(
          "No matching pages", systemImage: "text.magnifyingglass",
          description: Text("Search finds selectable text in this book."))
      } else {
        grid(matches, focus: nil)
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
      .navigationTitle("Pages")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          MusicSheetClose(title: "Close pages", symbol: "xmark", identifier: "close-book-pages")
        }.sharedBackgroundVisibility(.hidden)
      }
    }
    .task(id: text) {
      let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !query.isEmpty else {
        result = .all
        return
      }
      result = .searching
      do {
        try await Task.sleep(for: .milliseconds(220))
        let pages = try await publication.matches(query)
        if !Task.isCancelled { result = .matches(pages) }
      } catch {
        if !Task.isCancelled { result = .unavailable }
      }
    }
  }

  private func grid<Pages: RandomAccessCollection<Int>>(_ pages: Pages, focus: Int?) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVGrid(
          columns: [.init(.adaptive(minimum: min(columnWidth, 170)), spacing: AppSpacing.block)],
          spacing: AppSpacing.section
        ) {
          ForEach(pages, id: \.self) { page in
            Button { jump(page) } label: {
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
          if case .epub(let book) = publication {
            Text(book.pages[page].text.prefix(350))
              .font(AppType.support).multilineTextAlignment(.leading)
              .padding(AppSpacing.compact)
          } else if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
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
