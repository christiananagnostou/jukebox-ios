import SwiftUI

struct ComicPages: View {
  let book: ComicBook
  @Binding var page: Int
  let toggleControls: () -> Void

  var body: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(0..<book.pageCount, id: \.self) { index in
          Group {
            if abs(index - page) <= 1 {
              ComicPage(book: book, index: index, toggleControls: toggleControls)
            } else {
              Color.clear
            }
          }
          .containerRelativeFrame([.horizontal, .vertical])
        }
      }.scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: Binding<Int?>(get: { page }, set: { if let next = $0 { page = next } }),
      anchor: .center)
  }
}

private struct ComicPage: View {
  let book: ComicBook
  let index: Int
  let toggleControls: () -> Void
  private enum Phase {
    case loading, failed
    case ready(UIImage)
  }
  @State private var state = Phase.loading

  var body: some View {
    Group {
      switch state {
      case .ready(let image):
        ZoomableImage(image: image, toggle: toggleControls)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Comic page \(index + 1)")
          .accessibilityAddTraits(.isImage)
          .accessibilityAction(named: Text("Show or hide controls"), toggleControls)
          .accessibilityIdentifier("comic-page-\(index + 1)")
      case .loading:
        Skeleton().aspectRatio(0.7, contentMode: .fit).padding()
          .onTapGesture(perform: toggleControls)
      case .failed:
        ContentUnavailableView(
          "Couldn’t display page \(index + 1)", systemImage: "photo",
          description: Text("Swipe to another page or open the book in another reader."))
          .onTapGesture(perform: toggleControls)
      }
    }
    .task(id: index) {
      do {
        let image = try await book.image(at: index)
        if !Task.isCancelled { state = .ready(UIImage(cgImage: image)) }
      } catch {
        if !Task.isCancelled { state = .failed }
      }
    }
  }
}

#if DEBUG
  #Preview("Books — Comic fit and zoom") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
    NavigationStack {
      BookReader(
        item: LibraryMedia(id: "signal", title: "Signal 29", kind: .book, format: "cbz"),
        artwork: MediaArtwork(service: catalog), space: MediaSpace(section: .books, service: catalog))
    }.tint(AppColor.tint)
  }
#endif
