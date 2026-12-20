import SwiftUI

#if DEBUG
  #Preview("North Window — similar artists") {
    @Previewable @State var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    @Previewable @State var artists: [MusicItem] = []
    VStack {
      SimilarArtistShelf(
        store: store, artists: artists, origin: store.playbackOrigin(library: "fixture-music"),
        open: { _ in })
    }.task {
      await store.enterFixture(
        service: FixtureCatalog(
          source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
          singleLibrary: true))
      await store.browser?.loadLibraries()
      let artist = CatalogFixtures.artist(0)
      let profile = store.browser?.artistBrowser(artist)
      await profile?.loadArtistMetadata(artist)
      artists = await profile?.similarArtists() ?? []
    }
  }
#endif

struct ArtistAppearanceSection: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let open: (MusicItem) -> Void
  let search: (String, MusicCategory) -> Void

  var body: some View {
    let page = browser.appearancePage
    let owner = browser.scope
    let library = browser.authorizedLibrary
    let current = {
      browser.metadataIsCurrent(scope: owner, library: library) && browser.category == .albums
        && browser.appearancePage?.id == page?.id
    }
    if let page, !page.albums.isEmpty || page.offset > 0 || page.hasMore {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        ShelfTitle(title: "Appears On", showsChevron: false)
        ForEach(page.albums) { album in
          VStack(alignment: .leading, spacing: 0) {
            Text(album.title).font(AppType.primary.weight(.semibold)).accessibilityAddTraits(
              .isHeader)
            ForEach(album.tracks) { track in
              CatalogSongRow(
                song: CatalogSong(
                  store: store, track: track, selection: store.playbackSelection([track], library: library),
                  action: .init(isCurrent: current), open: open, find: search),
                albumIndex: 0)
            }
          }
        }
        if page.offset > 0 || page.hasMore {
          HStack {
            if page.offset > 0 {
              Button("Earlier appearances") {
                if current() { Task { await browser.loadAppearances(at: page.offset - 40) } }
              }
            }
            Spacer()
            if page.hasMore {
              Button("More appearances") {
                if current() { Task { await browser.loadAppearances(at: page.offset + 40) } }
              }
            }
          }.font(AppType.control).frame(minHeight: AppSize.target).disabled(browser.appearancesLoading)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
    if browser.appearancesLoading {
      VStack(spacing: 0) {
        ForEach(0..<2) { _ in AlbumTrackSkeleton() }
      }.accessibilityElement(children: .ignore).accessibilityLabel("Loading appearances")
    } else if let offset = browser.appearanceFailure {
      RetryNotice(message: "Appearances couldn’t load.") {
        if current() { Task { await browser.loadAppearances(at: offset) } }
      }
    }
  }
}

struct ArtistDetailView: View {
  enum Page {
    case profile(browse: (MusicCategory, MusicBrowser) -> Void)
    case catalog(MusicCategory)

    var category: MusicCategory {
      if case .catalog(let category) = self { return category }
      return .albums
    }
  }

  let store: PlayerStore
  let parent: MusicBrowser
  let artist: MusicItem
  let canvas: CGRect
  let open: (MusicItem, MusicBrowser, Namespace.ID?) -> Void
  let page: Page
  @Binding var shellSheet: ShellSheet?
  let isCurrent: () -> Bool
  let search: (String, MusicCategory, MusicBrowser) -> Void
  @State private var model: MusicBrowser?
  @State private var showInformation = false

  var body: some View {
    Group {
      if let model {
        let owner = model.scope
        let current = { isCurrent() && model.scope == owner && model.metadataIsCurrent }
        Group {
          switch page {
          case .profile(let browse):
            ArtistOverview(
              store: store, model: model, artist: artist, canvas: canvas, isCurrent: current,
              open: { open($0, model, $1) }, browse: { browse($0, model) },
              search: { search($0, $1, model) }, about: { showInformation = true }
            ).id(owner).musicTextMotion(allowed: !showInformation)
          case .catalog:
            MusicListView(
              store: store, browser: model,
              open: { if current() { open($0, model, $1) } },
              artistTitle: artist.title, libraryBounds: canvas,
              search: { if current() { search($0, $1, model) } })
          }
        }.toolbar {
          MusicHeaderActions(
            store: store, browser: model, context: owner, isCurrent: current, shellSheet: $shellSheet)
        }
      } else {
        switch page {
        case .profile: MusicLoadingRows(label: "Loading artist", count: 5).pagePadding()
        case .catalog: MusicLoadingRows(label: "Loading music", count: 5).pagePadding()
        }
      }
    }.task {
      if model == nil { model = parent.artistBrowser(artist, category: page.category) }
    }.sheet(isPresented: $showInformation) {
      MusicInformationSheet(title: "Artist information", closeID: "close-artist-information") {
        if let model, model.metadataIsCurrent {
          let owner = model.scope
          let library = model.authorizedLibrary
          MusicHeroTitle(text: artist.title)
          if let details = model.artistMetadata?.details, details.hasContent(for: "MusicArtist") {
            MusicMetadataContent(
              details: details, kind: "MusicArtist",
              isCurrent: {
                model.metadataIsCurrent(scope: owner, library: library)
              })
          } else {
            switch model.artistMetadataState {
            case .loading: LoadingText(label: "Loading artist details")
            case .empty:
              Text("Jellyfin hasn’t supplied additional details for this artist.").font(
                AppType.notice
              ).foregroundStyle(.secondary)
            case .unavailable, .available:
              RetryNotice(message: "Artist details couldn’t load.") {
                Task { await model.loadArtistMetadata(artist) }
              }
            }
          }
        }
      }
    }
  }
}

private struct ArtistOverview: View {
  let store: PlayerStore
  let model: MusicBrowser
  let artist: MusicItem
  let canvas: CGRect
  let isCurrent: () -> Bool
  let open: (MusicItem, Namespace.ID?) -> Void
  @Namespace private var artwork
  let browse: (MusicCategory) -> Void
  let search: (String, MusicCategory) -> Void
  let about: () -> Void
  @State private var songs: ArtistSongs?
  @State private var similar: [MusicItem] = []
  @State private var position = ScrollPosition()
  @State private var distance: CGFloat = 0

  var body: some View {
    let library = model.authorizedLibrary
    let owner = model.scope
    let current = { isCurrent() && model.metadataIsCurrent(scope: owner, library: library) }
    BrowseScrollViewport(canvas: canvas) { insets, height in
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          ArtistHero(
            store: store, artist: model.artistMetadata, name: artist.title,
            origin: store.playbackOrigin(library: library), topInset: insets.top,
            readableHeight: height)
          VStack(alignment: .leading, spacing: AppSpacing.block) {
            ArtistProfileActions(
              store: store, songs: songs, library: library, isCurrent: current, about: about)
              .pagePadding()
            let highlights = songs?.highlights ?? []
            VStack(alignment: .leading, spacing: 0) {
              sectionHeading(
                songs?.hasHistory == true ? "Your most played" : "Songs",
                link: "All songs", category: .songs, current: current)
              if !highlights.isEmpty {
                let selection = store.playbackSelection(highlights, library: library)
                ForEach(highlights.enumerated(), id: \.element.id) { index, track in
                  ArtistHighlightRow(
                    song: CatalogSong(
                      store: store, track: track, selection: selection, action: .init(isCurrent: current),
                      open: { open($0, nil) }, find: search),
                    rank: index + 1)
                }
              } else if songs?.failed == true {
                RetryNotice(message: "Songs couldn’t load.") {
                  if current() { Task { await songs?.load() } }
                }
              } else if songs == nil || songs?.loading == true {
                VStack(spacing: 0) {
                  ForEach(0..<5) { index in ArtistHighlightRow(song: nil, rank: index + 1) }
                }.accessibilityElement(children: .ignore).accessibilityLabel("Loading artist songs")
              } else {
                Text("No songs in this library.").font(AppType.primary).foregroundStyle(
                  .secondary)
              }
            }.revealAfterLoading(
              waiting: highlights.isEmpty && (songs == nil || songs?.loading == true),
              populated: !highlights.isEmpty)
              .pagePadding()
            VStack(alignment: .leading, spacing: 0) {
              sectionHeading("Discography", link: "All albums", category: .albums, current: current)
                .pagePadding()
              if let error = model.window.error {
                RetryNotice(message: error) { if current() { model.retryListing() } }
                  .pagePadding()
              } else if model.window.items.isEmpty && model.window.loading {
                AlbumShelfSkeleton()
              } else if model.window.items.isEmpty {
                Text("No albums in this view.").font(AppType.primary).foregroundStyle(.secondary)
                  .pagePadding()
              }
              if !model.window.items.isEmpty {
                CardShelf {
                  ForEach(model.window.items.prefix(3)) { album in
                    AlbumCard(
                      store: store, album: album, browser: model, artwork: artwork,
                      open: open, isCurrent: current,
                      subtitle: album.details?.releaseYear(for: "MusicAlbum").map(String.init)
                    ).frame(width: AppSize.musicShelfItem)
                  }
                }.accessibilityIdentifier("artist-discography")
              }
            }.revealAfterLoading(
              waiting: model.window.items.isEmpty && model.window.loading,
              populated: !model.window.items.isEmpty)
            ArtistAppearanceSection(store: store, browser: model, open: { open($0, nil) }, search: search)
              .pagePadding()
            if !similar.isEmpty, model.artistMetadata != nil {
              SimilarArtistShelf(
                store: store, artists: similar, origin: store.playbackOrigin(library: library)
              ) { if current() { open($0, nil) } }
            }
          }.frame(maxWidth: 960).frame(maxWidth: .infinity)
            .padding(.top, AppSpacing.group).padding(.bottom, insets.bottom + AppSpacing.block)
        }
      }
      .browseScrollMargins(insets)
      .scrollEdgeEffectStyle(.soft, for: .vertical)
      .scrollPosition($position)
      .onAppear { if distance > 0 { position.scrollTo(y: distance) } }
      .onScrollPhaseChange { old, new, context in
        guard new == .idle, old != .tracking, current() else { return }
        let value = context.geometry.contentOffset.y + context.geometry.contentInsets.top
        if value.isFinite { distance = max(0, value) }
      }
      .accessibilityIdentifier("artist-scroll")
    }
    .background(AppColor.canvas).navigationTitle("").navigationBarTitleDisplayMode(.inline)
    .task {
      if songs == nil { songs = model.songsForArtist(artist) }
      async let tracks: Void? = songs?.load()
      async let metadata: Void = loadMetadata()
      if model.appearancePage == nil { await model.loadAppearances() }
      _ = await (tracks, metadata)
    }
    .task(id: model.artistMetadata?.id, priority: .utility) {
      guard model.artistMetadata != nil, similar.isEmpty else { return }
      let matches = await model.similarArtists()
      if !Task.isCancelled, current() { similar = matches }
    }
  }

  private func loadMetadata() async {
    if model.artistMetadata == nil { await model.loadArtistMetadata(artist) }
  }

  private func sectionHeading(
    _ title: String, link: String, category: MusicCategory,
    current: @escaping () -> Bool
  ) -> some View {
    HStack(spacing: AppSpacing.compact) {
      ShelfTitle(title: title, showsChevron: false)
      Button {
        if current() { browse(category) }
      } label: {
        Text(link).font(AppType.control).foregroundStyle(.secondary)
          .frame(minHeight: AppSize.target).contentShape(.rect)
      }.accessibilityIdentifier(category == .songs ? "artist-all-songs" : "artist-all-albums")
    }
  }
}

private struct SimilarArtistShelf: View {
  let store: PlayerStore
  let artists: [MusicItem]
  let origin: PlaybackOrigin?
  let open: (MusicItem) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ShelfTitle(title: "Similar artists", showsChevron: false).pagePadding()
      CardShelf {
        ForEach(artists) { artist in
          HomeTile(
            title: artist.title, subtitle: nil, actionLabel: "Open artist " + artist.title,
            action: { open(artist) }
          ) {
            CatalogCover(store: store, item: artist, origin: origin)
          }.frame(width: AppSize.musicShelfItem)
            .accessibilityIdentifier("similar-artist-" + artist.id)
        }
      }.accessibilityIdentifier("artist-similar")
    }
  }
}
