#if DEBUG
  import SwiftUI

  #Preview("Books — Library and private shelves") {
    @Previewable @State var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
    MediaLibraryPreview(space: space).task { await space.open() }
  }

  #Preview("Books — detail at page 42") {
    @Previewable @State var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav")))
    let store = PlayerStore(storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    let item = LibraryMedia(id: "coast", title: "On distant shores", kind: .book, year: 2021,
      overview: "A traveller follows a lighthouse keeper’s trail, one ferry and one tide at a time.",
      format: "pdf", authors: ["A. Rowan"], libraryID: "demo")
    NavigationStack {
      BookDetail(item: item, artwork: MediaArtwork(service: space.service), store: store, space: space)
        .task {
          await space.open()
          space.setLocalPosition(41, for: item, pageCount: 180)
        }
    }.tint(AppColor.tint)
  }
#endif
