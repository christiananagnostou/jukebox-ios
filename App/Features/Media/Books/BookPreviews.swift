#if DEBUG
  import SwiftUI

  #Preview("Books — Finished timeline and grid") {
    FinishedBooksPreview()
  }

  #Preview("Books — Finished, large text and RTL") {
    FinishedBooksPreview()
      .preferredColorScheme(.dark)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }

  private struct FinishedBooksPreview: View {
    @State private var space: MediaSpace?
    @State private var route: LibraryMedia?
    @State private var store = PlayerStore(storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    @FocusState private var focused: Bool

    var body: some View {
      NavigationStack {
        if let space {
          MediaLibraryScreen(
            space: space, page: .library, store: store, artwork: MediaArtwork(service: space.service),
            focused: $focused, showLibrary: {}, route: $route)
        } else {
          FinishedTimelinePlaceholder()
        }
      }.tint(AppColor.tint).task {
        guard space == nil else { return }
        let catalog = FixtureCatalog(
          source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
        let calendar = Calendar(identifier: .gregorian)
        await catalog.played.finish("coast", on: calendar.date(from: .init(year: 2026, month: 6, day: 18)))
        await catalog.played.finish("crossings", on: calendar.date(from: .init(year: 2026, month: 2, day: 7)))
        await catalog.played.finish("fieldwork", on: calendar.date(from: .init(year: 2025, month: 9, day: 23)))
        await catalog.played.finish("sound", on: nil)
        await catalog.favorites.set("coast", true)
        let books = MediaSpace(section: .books, service: catalog)
        await books.open()
        guard let library = books.selected else { return }
        await books.loadPlaces(nil)
        books.configure(MediaQuery(library: library, bookTab: .finished), on: .library)
        space = books
      }
    }
  }

  #Preview("Books — Library and private shelves") {
    @Previewable @State var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
    @Previewable @FocusState var focused: Bool
    NavigationStack {
      if let request = space.request(for: .library) {
        MediaResultsView(
          space: space, browser: space.library, page: .library, request: request,
          artwork: MediaArtwork(service: space.service), layout: $space.layout,
          anchor: $space.libraryAnchor, focused: $focused, open: { _ in })
      } else {
        MediaPlaceholders(section: .books, page: .library, layout: .grid)
      }
    }.tint(AppColor.tint).task { await space.open() }
  }

  #Preview("Books — detail at page 42") {
    @Previewable @State var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"))
    let store = PlayerStore(storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    let item = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, year: 2021,
      overview: "A traveller follows a lighthouse keeper’s trail, one ferry and one tide at a time.",
      format: "pdf", authors: ["A. Rowan"], libraryID: "demo")
    NavigationStack {
      BookDetail(item: item, artwork: MediaArtwork(service: catalog), store: store, space: space)
        .task {
          await space.open()
          space.setLocalPosition(41, for: item, pageCount: 180)
        }
    }.tint(AppColor.tint)
  }
#endif
