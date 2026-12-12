import PDFKit
import SwiftUI

private final class ReadingCopy: Sendable {
  let url: URL
  init(_ url: URL) { self.url = url }
  deinit { try? FileManager.default.removeItem(at: url) }
}

struct BookReader: View {
  let item: LibraryMedia
  let service: any MediaCatalogServing
  let access: CatalogSnapshotAccess?
  @State private var attempt = 0
  @State private var state = ReadingState.loading
  @State private var page = 0
  @State private var browsing = false

  private enum ReadingState {
    case loading
    case document(ReadingCopy, PDFDocument?)
    case failed(String)
  }

  var body: some View {
    Group {
      switch state {
      case .loading:
        VStack(alignment: .leading, spacing: 16) {
          MusicSkeleton().frame(width: 146, height: 26).padding(.bottom)
          ForEach(0..<9) { line in
            MusicSkeleton().frame(height: 12).padding(.trailing, line == 8 ? 90 : 0)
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
                Text("\(page + 1) of \(document.pageCount)").monospacedDigit()
                  .accessibilityIdentifier("book-position")
                if document.pageCount > 1 {
                  Slider(
                    value: Binding(get: { Double(page) }, set: { page = Int($0) }),
                    in: 0...Double(document.pageCount - 1), step: 1
                  )
                  .accessibilityLabel("Page").accessibilityValue(String(page + 1))
                }
              }.font(.subheadline).padding(.horizontal, 18).frame(height: 46)
                .glassEffect().padding(.horizontal, 20)
            }
            .onChange(of: page) { _, value in
              guard let access else { return }
              Task {
                try? await access.storage.saveMediaPosition(
                  Double(value), item: item.id, library: item.libraryID, access: access)
              }
            }
            .sheet(isPresented: $browsing) {
              BookPages(url: copy.url, count: document.pageCount, current: page) { page = $0 }
            }
            .toolbar {
              Button("Browse pages", systemImage: "rectangle.grid.2x2") { browsing = true }
                .accessibilityIdentifier("book-pages")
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
              .buttonStyle(.glassProminent)
          }
        }
      }
    }
    .background(MusicUI.canvas)
    .navigationTitle(item.title).navigationBarTitleDisplayMode(.inline)
    .toolbar(.hidden, for: .tabBar)
    .task(id: attempt) {
      state = .loading
      do {
        let copy = try await ReadingCopy(service.document(item))
        try Task.checkCancellation()
        let document = copy.url.pathExtension == "pdf" ? PDFDocument(url: copy.url) : nil
        if let document, let access,
          let saved = try? await access.storage.mediaPosition(item.id, access: access),
          saved >= 0, saved < Double(document.pageCount)
        {
          page = Int(saved)
        }
        try Task.checkCancellation()
        state = .document(copy, document)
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
