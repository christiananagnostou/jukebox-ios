import PDFKit
import SwiftUI

private actor PageIndex {
  private let url: URL
  private lazy var document = PDFDocument(url: url)
  private let thumbnails = NSCache<NSNumber, UIImage>()

  init(url: URL) {
    self.url = url
    thumbnails.totalCostLimit = 8 * 1024 * 1024
  }

  func thumbnail(_ page: Int) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let key = NSNumber(value: page)
    if let thumbnail = thumbnails.object(forKey: key) { return thumbnail.cgImage }
    guard let page = document?.page(at: page) else { return nil }
    let preview = page.thumbnail(of: CGSize(width: 126, height: 178), for: .cropBox)
    if let image = preview.cgImage {
      thumbnails.setObject(preview, forKey: key, cost: image.bytesPerRow * image.height)
    }
    return preview.cgImage
  }

  func matches(_ text: String) async throws -> [Int] {
    guard let document, !document.isLocked else { throw ClientError.invalidResponse }
    var matches: [Int] = []
    for page in 0..<document.pageCount {
      try Task.checkCancellation()
      let contains = autoreleasepool {
        document.page(at: page)?.string?.localizedStandardContains(text) ?? false
      }
      if contains { matches.append(page) }
      if page.isMultiple(of: 16) { await Task.yield() }
    }
    return matches
  }
}

struct BookPages: View {
  private enum Result {
    case all, searching
    case matches([Int])
    case unavailable
  }

  let count: Int
  let current: Int
  let choose: (Int) -> Void
  @State private var index: PageIndex
  @State private var text: String
  @State private var result = Result.all
  @Environment(\.dismiss) private var dismiss
  @ScaledMetric private var columnWidth = 96.0

  init(url: URL, count: Int, current: Int, text: String = "", choose: @escaping (Int) -> Void) {
    self.count = count
    self.current = current
    self.choose = choose
    _text = State(initialValue: text)
    _index = State(initialValue: PageIndex(url: url))
  }

  var body: some View {
    NavigationStack {
      Group {
        switch result {
        case .all:
          grid(0..<count, focus: current)
        case .searching:
          VStack(spacing: AppSpacing.group) {
            Skeleton(radius: AppRadius.tile).frame(width: 96, height: 135)
            Text("Finding pages…").font(AppType.primary).foregroundStyle(.secondary)
          }
        case .matches(let pages):
          if pages.isEmpty {
            ContentUnavailableView(
              "No matching pages", systemImage: "text.magnifyingglass",
              description: Text("Search finds selectable text in this PDF."))
          } else {
            grid(pages, focus: nil)
          }
        case .unavailable:
          ContentUnavailableView(
            "Search unavailable", systemImage: "text.magnifyingglass",
            description: Text("Clear the search to browse by page."))
        }
      }
      .navigationTitle("Pages")
      .navigationBarTitleDisplayMode(.inline)
      .searchable(
        text: $text, placement: .navigationBarDrawer(displayMode: .always),
        prompt: "Find text in this book"
      )
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
        }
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
        let pages = try await index.matches(query)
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
          columns: [.init(.adaptive(minimum: min(columnWidth, 170)), spacing: AppSpacing.block)], spacing: 20
        ) {
          ForEach(pages, id: \.self) { page in
            Button {
              choose(page)
              dismiss()
            } label: {
              PageThumbnail(index: index, page: page, selected: page == current)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Page \(page + 1)")
            .accessibilityAddTraits(page == current ? .isSelected : [])
            .accessibilityIdentifier("book-page-\(page + 1)")
          }
        }.padding(18)
      }
      .scrollDismissesKeyboard(.interactively)
      .onAppear {
        if let focus { proxy.scrollTo(focus, anchor: .center) }
      }
    }
  }
}

private struct PageThumbnail: View {
  let index: PageIndex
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
          }
        }
        .clipShape(.rect(cornerRadius: AppRadius.artwork))
        .overlay {
          if selected {
            RoundedRectangle(cornerRadius: 9).strokeBorder(AppColor.tint, lineWidth: 2.5).padding(-4)
          }
        }
      Text("\(page + 1)").font(.subheadline.monospacedDigit().weight(.medium))
        .foregroundStyle(selected ? AppColor.tint : Color.secondary)
    }.contentShape(.rect)
      .task(id: page) {
        let value = await index.thumbnail(page)
        if !Task.isCancelled { image = value }
      }
  }
}
