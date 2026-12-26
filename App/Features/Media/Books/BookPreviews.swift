#if DEBUG
  import SwiftUI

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
