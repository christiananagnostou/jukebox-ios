import SwiftUI

#if DEBUG
  #Preview("Books — saved pages and chapters") {
    let guide = {
      var guide = BookGuide()
      guide.update(count: 180, chapters: [
        .init(page: 0, title: "The blue crossing"),
        .init(page: 35, title: "The sea wall"),
        .init(page: 98, title: "Where the birds turn"),
        .init(page: 143, title: "Homeward"),
      ])
      guide.toggle(18)
      return guide
    }()
    VStack {
      BookBookmarksButton(guide: guide) { _ in }
      BookContents(guide: guide) { _ in }
    }.pagePadding()
  }
  #Preview("Books — bookmark ribbon and saved locations") {
    BookmarkRibbonPreview()
  }

  private struct BookmarkRibbonPreview: View {
    @State private var guide: BookGuide = {
      var guide = BookGuide()
      guide.update(count: 180, chapters: [
        .init(page: 0, title: "The blue crossing"),
        .init(page: 35, title: "The sea wall"),
      ])
      guide.toggle(18)
      guide.toggle(35)
      return guide
    }()
    @State private var page = 35

    var body: some View {
      NavigationStack {
        Text("Page \(page + 1)").font(AppType.identity)
          .navigationTitle("On distant shores")
          .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
              BookBookmarkRibbon(guide: guide, current: page, available: true, saving: false,
                toggle: { guide.toggle(page) }, choose: { page = $0 })
            }
          }
      }.tint(AppColor.tint)
    }
  }

  #Preview("Books — pages and timestamps, large text") {
    VStack {
      BookChapterLabel(title: "The blue crossing", location: "Page 36", current: true)
      Divider()
      BookChapterLabel(title: "The sea wall", location: "1:24:05")
      Divider()
      BookChapterLabel(title: "", location: "Page 97")
    }
    .pagePadding().environment(\.dynamicTypeSize, .accessibility2)
  }
#endif

struct BookBookmarksButton: View {
  let guide: BookGuide
  let onSelect: (Int) -> Void

  var body: some View {
    if !guide.marks.isEmpty {
      BookGuidePicker(title: "Bookmarks", chapters: guide.bookmarks, onSelect: onSelect) {
        Label("Bookmarks", systemImage: "bookmark")
      }
      .accessibilityIdentifier("book-saved-pages")
    }
  }
}

struct BookContents: View {
  let guide: BookGuide
  let onSelect: (Int) -> Void

  var body: some View {
    if !guide.chapters.isEmpty {
      VStack(spacing: 0) {
        if guide.chapters.count > 3 {
          BookGuidePicker(title: "Contents", chapters: guide.chapters, onSelect: onSelect) {
            ShelfTitle(title: "Contents")
          }.buttonStyle(.plain)
        } else {
          ShelfTitle(title: "Contents", showsChevron: false)
        }
        BookGuideRows(chapters: Array(guide.chapters.prefix(3)), choose: onSelect)
      }
    }
  }
}

private struct BookGuidePicker<Label: View>: View {
  let title: String
  let chapters: [BookGuide.Chapter]
  let onSelect: (Int) -> Void
  @ViewBuilder let label: Label
  @State private var showing = false
  @State private var destination: Int?

  var body: some View {
    Button { showing = true } label: { label }
    .sheet(isPresented: $showing, onDismiss: openSelection) {
      MusicInformationSheet(title: title, closeID: "close-book-" + title.lowercased()) {
        BookGuideRows(chapters: chapters) { page in
          destination = page
          showing = false
        }
      }.modifier(LibrarySheetPresentation())
    }
  }

  private func openSelection() {
    guard let page = destination else { return }
    destination = nil
    onSelect(page)
  }
}

extension BookGuide {
  func chapterTitle(at page: Int) -> String? {
    chapters.filter { $0.page <= page }.max { $0.page < $1.page }?.title
  }

  func locationMenuTitle(for page: Int, action: String) -> String {
    let destination = "\(action) \(page + 1)"
    return chapterTitle(at: page).map { destination + " · " + $0 } ?? destination
  }

  var bookmarks: [Chapter] {
    marks.sorted().map { page in
      Chapter(page: page, title: chapterTitle(at: page) ?? "")
    }
  }
}

struct BookBookmarkRibbon: View {
  let guide: BookGuide
  let current: Int
  let available: Bool
  let saving: Bool
  let toggle: () -> Void
  let choose: (Int) -> Void

  var body: some View {
    let marked = guide.marks.contains(current)
    Menu {
      if available && !saving {
        if guide.marks.isEmpty {
          Button("No bookmarks yet", systemImage: "bookmark") {}
            .disabled(true)
        } else {
          ForEach(guide.bookmarks) { entry in
            Button {
              choose(entry.page)
            } label: {
              let title = guide.locationMenuTitle(for: entry.page, action: "Go to page")
              if entry.page == current {
                Label(title, systemImage: "checkmark")
              } else {
                Text(title)
              }
            }
          }
        }
      }
    } label: {
      Label(marked ? "Remove bookmark" : "Bookmark page",
        systemImage: marked ? "bookmark.fill" : "bookmark")
    } primaryAction: {
      if available && !saving { toggle() }
    }
    .menuIndicator(.hidden)
    .menuOrder(.fixed)
    .accessibilityIdentifier("book-bookmark")
    .accessibilityHint("Touch and hold to see saved bookmarks.")
    .accessibilityAddTraits(marked ? .isSelected : [])
    .disabled(saving || !available)
  }
}

struct BookGuideRows: View {
  let chapters: [BookGuide.Chapter]
  var current: Int?
  var identifierPrefix = "book-jump-"
  let choose: (Int) -> Void

  var body: some View {
    LazyVStack(spacing: 0) {
      ForEach(chapters) { chapter in
        Button { choose(chapter.page) } label: {
          BookChapterLabel(title: chapter.title, location: "Page \(chapter.page + 1)",
            current: current == chapter.page)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chapter.page == current ? .isSelected : [])
        .accessibilityIdentifier(identifierPrefix + String(chapter.page + 1))
        Divider()
      }
    }
  }
}

struct BookChapterLabel: View {
  let title: String
  let location: String
  var current = false
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let layout = size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: AppSpacing.group))
    return layout {
      HStack(spacing: AppSpacing.compact) {
        if current { Image(systemName: "book").accessibilityHidden(true) }
        Text(title.isEmpty ? location : title)
          .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if !title.isEmpty {
        Text(location).font(AppType.notice.monospacedDigit())
          .foregroundStyle(.secondary).fixedSize(horizontal: !size.isAccessibilitySize, vertical: true)
      }
    }
    .font(AppType.primary)
    .frame(minHeight: AppSize.target).padding(.vertical, AppSpacing.detail)
    .contentShape(.rect)
  }
}
