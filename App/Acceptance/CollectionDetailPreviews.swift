#if DEBUG
  import SwiftUI

  #Preview("Books — series and multiple authors") {
    CollectionDetailPreview(.book)
  }
  #Preview("Audiobooks — resume, large text and RTL") {
    CollectionDetailPreview(.audioBook)
      .environment(\.dynamicTypeSize, .accessibility2).environment(\.layoutDirection, .rightToLeft)
  }
  #Preview("Movies — long title and resume") {
    CollectionDetailPreview(.movie)
  }
  #Preview("Movies — resume at large type") {
    CollectionDetailPreview(.movie).environment(\.dynamicTypeSize, .accessibility2)
  }
  #Preview("Movies — waiting for artwork, double-tap to reveal") {
    CollectionDetailPreview(.movie, artwork: .held)
  }
  #Preview("Movies — return with cached artwork") {
    CollectionDetailPreview(.movie, artwork: .cached)
  }

  struct CollectionDetailPreview: View {
    enum ArtworkState { case held, loaded, cached }
    private let kind: LibraryMedia.Kind
    private let state: ArtworkState
    @State private var space: MediaSpace
    @State private var artwork: MediaArtwork
    @State private var gate: FixtureCatalog.ListingGate?
    @State private var item: LibraryMedia?
    @State private var showBooks = false
    @State private var route: LibraryMedia?
    @FocusState private var focused: Bool
    @State private var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")

    init(_ kind: LibraryMedia.Kind, artwork: ArtworkState = .loaded) {
      self.kind = kind
      state = artwork
      var catalog = FixtureCatalog(
        source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
      if artwork == .held { catalog.listingGate = .init(.artwork) }
      _gate = State(initialValue: catalog.listingGate)
      _artwork = State(initialValue: MediaArtwork(service: catalog))
      _space = State(initialValue: MediaSpace(section: kind == .movie ? .movies : .books, service: catalog))
    }

    var body: some View {
      NavigationStack {
        if let item {
          if item.isBook {
            BookDetail(item: item, artwork: artwork, store: store, space: space) { showBooks = true }
              .navigationDestination(isPresented: $showBooks) {
                MediaLibraryScreen(space: space, page: .library, store: store, artwork: artwork,
                  focused: $focused, showLibrary: {}, route: $route)
              }
          } else {
            MediaDetail(item: item, artwork: artwork, access: nil, store: store, space: space)
          }
        }
      }
      .tint(AppColor.tint)
      .simultaneousGesture(TapGesture(count: 2).onEnded { gate?.release() })
      .onDisappear { gate?.release() }
      .task {
        await space.open()
        guard let library = space.selected else { return }
        let title = "The long way to the lighthouse"
        let description = "A traveller follows a lighthouse keeper’s trail, one ferry and one tide at a time."
        var sample = LibraryMedia(
          id: "tide", title: title, kind: kind, year: 2026, duration: 5_796,
          overview: description, imageTag: "print", format: "mp4", resume: 1_407,
          libraryID: library.id, genres: ["Documentary", "Travel"], rating: 8.3)
        if kind != .movie {
          let audio = kind == .audioBook
          sample = LibraryMedia(
            id: audio ? "sound" : "fieldwork", title: title, kind: kind, year: 2026,
            duration: audio ? 18_930 : nil, overview: description, imageTag: audio ? "square" : "print",
            format: audio ? "wav" : "epub", authors: ["A. Rowan", "M. Reed"], resume: audio ? 3_055 : 0,
            libraryID: library.id, genres: ["Travel"], narrators: audio ? ["K. Avery"] : [],
            series: "Coastlines", volume: 2)
          if !audio { space.setLocalPosition(41, for: sample, pageCount: 180) }
        }
        if state == .cached { _ = try? await artwork.image(for: sample) }
        item = sample
      }
    }
  }
#endif
