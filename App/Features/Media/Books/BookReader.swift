import PDFKit
import SwiftUI

private final class ReadingCopy: Sendable {
  let url: URL
  init(_ url: URL) { self.url = url }
  deinit { try? FileManager.default.removeItem(at: url) }
}

struct BookReader: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let space: MediaSpace
  @State private var attempt = 0
  @State private var state = ReadingState.loading
  @State private var page = 0
  @State private var scrubPage: Int?
  @State private var pendingSave: Task<Void, Never>?
  @Environment(\.scenePhase) private var scene
  private var displayedPage: Int { scrubPage ?? page }
  @State private var panel: Panel?

  private enum Panel: Int, Identifiable {
    case pages, information
    var id: Int { rawValue }
  }

  private enum ReadingState {
    case loading
    case document(ReadingCopy, PDFDocument?)
    case failed(String)
  }

  private func finishScrub() {
    guard let scrubPage else { return }
    page = scrubPage
    self.scrubPage = nil
  }

  private func flushPage() {
    guard scrubPage != nil || pendingSave != nil else { return }
    finishScrub()
    savePage(deferred: false)
  }

  private func savePage(deferred: Bool) {
    guard let access = space.access, case .document(_, let document?) = state else { return }
    let pageCount = document.pageCount
    pendingSave?.cancel()
    pendingSave = Task { [page] in
      if deferred { try? await Task.sleep(for: .milliseconds(250)) }
      guard !Task.isCancelled else { return }
      defer { if !Task.isCancelled { pendingSave = nil } }
      do {
        try await access.storage.saveMediaPosition(
          Double(page), item: item.id, library: item.libraryID, pageCount: pageCount, access: access)
        if !Task.isCancelled {
          space.setLocalPosition(Double(page), for: item, pageCount: pageCount)
        }
      } catch is CancellationError {
        return
      } catch {
        if !Task.isCancelled { space.notice = "Couldn’t save your reading position." }
      }
    }
  }

  var body: some View {
    Group {
      switch state {
      case .loading:
        VStack(alignment: .leading, spacing: AppSpacing.block) {
          Skeleton().frame(width: 146, height: 26).padding(.bottom)
          ForEach(0..<9) { line in
            Skeleton().frame(height: 12).padding(.trailing, line == 8 ? 90 : 0)
          }
          Spacer()
        }.padding(30).accessibilityElement(children: .ignore).accessibilityLabel("Opening book")
      case .failed(let message):
        ContentUnavailableView {
          Label("Couldn’t open book", systemImage: "book.closed")
        } description: {
          Text(message)
        } actions: {
          Button("Try again") { attempt += 1 }
        }
      case .document(let copy, let document):
        if let document, document.pageCount > 0, !document.isLocked {
          PDFPages(document: document, page: $page)
            .accessibilityIdentifier("book-reader")
            .safeAreaInset(edge: .bottom) {
              HStack {
                Text("\(displayedPage + 1) of \(document.pageCount)").monospacedDigit()
                  .accessibilityIdentifier("book-position")
                if document.pageCount > 1 {
                  Slider(
                    value: Binding(get: { Double(displayedPage) }, set: {
                      if scrubPage != nil { scrubPage = Int($0) } else { page = Int($0) }
                    }),
                    in: 0...Double(document.pageCount - 1), step: 1
                  ) { editing in
                    if editing { scrubPage = page } else { finishScrub() }
                  }
                  .accessibilityLabel("Page").accessibilityValue(String(displayedPage + 1))
                }
              }.font(AppType.primary).padding(.horizontal, 18).frame(height: 46)
                .glassEffect().padding(.horizontal, 20)
            }
            .onChange(of: page) { _, _ in savePage(deferred: scene == .active) }
            .onChange(of: scene) { _, phase in
              if phase != .active { flushPage() }
            }
            .onDisappear { flushPage() }
            .sheet(item: $panel) { selection in
              switch selection {
              case .pages:
                BookPages(url: copy.url, count: document.pageCount, current: page) { page = $0 }
              case .information:
                BookInformation(
                  item: item, pages: document.pageCount, attributes: document.documentAttributes ?? [:])
              }
            }
            .toolbar {
              Button("Browse pages", systemImage: "rectangle.grid.2x2") { panel = .pages }
                .accessibilityIdentifier("book-pages")
              Button("Book information", systemImage: "info.circle") { panel = .information }
                .accessibilityIdentifier("book-info")
              ShareLink(
                item: copy.url, preview: SharePreview(item.title, image: Image(systemName: "book")))
            }
        } else {
          ContentUnavailableView {
            Label(item.title, systemImage: "book")
          } description: {
            Text(
              "Open this \(copy.url.pathExtension.uppercased()) in Books or another compatible reader."
            )
          } actions: {
            ShareLink(item: copy.url) { Label("Open in…", systemImage: "square.and.arrow.up") }
              .buttonStyle(.glassProminent).foregroundStyle(AppColor.onTint)
          }
        }
      }
    }
    .background(AppColor.canvas)
    .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .task(id: attempt) {
      state = .loading
      do {
        let copy = try await ReadingCopy(artwork.service.document(item))
        try Task.checkCancellation()
        let document = copy.url.pathExtension == "pdf" ? PDFDocument(url: copy.url) : nil
        if let document, !document.isLocked, let access = space.access {
          page = (try? await access.storage.restoreBookPage(
            item, pageCount: document.pageCount, access: access)) ?? 0
        }
        try Task.checkCancellation()
        state = .document(copy, document)
        if let document, !document.isLocked {
          await artwork.rememberFirstPage(copy.url, for: item)
        }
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
}

struct BookInformation: View {
  let item: LibraryMedia
  let pages: Int
  let attributes: [AnyHashable: Any]

  private func embedded(_ key: PDFDocumentAttribute) -> String? {
    guard let value = attributes[key] as? String else { return nil }
    let text = value.prefix(500).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    return text.isEmpty ? nil : text
  }

  private var facts: [MusicFact] {
    var facts = [
      MusicFact(title: "Format", value: "PDF"), MusicFact(title: "Pages", value: pages.formatted()),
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
    }
  }
}

private struct PDFPages: UIViewRepresentable {
  let document: PDFDocument
  @Binding var page: Int

  func makeCoordinator() -> Coordinator { Coordinator(page: $page) }
  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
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
