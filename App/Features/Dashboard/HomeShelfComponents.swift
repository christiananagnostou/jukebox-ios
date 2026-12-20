import SwiftUI

@MainActor final class HomeScrollPositions {
  var offsets: [HomeSection?: CGFloat] = [:]
  var permitsColdReveal = true
  var lastFavoriteAddition: UUID?
  private var arrivalGroup: ContinuousClock.Instant?
  private var groupIndex = 0

  func delayForArrival() -> Double {
    let now = ContinuousClock.now
    if let arrivalGroup, now - arrivalGroup <= .milliseconds(45) {
      groupIndex = min(2, groupIndex + 1)
    } else {
      arrivalGroup = now
      groupIndex = 0
    }
    return Double(groupIndex) * 0.045
  }
}

struct HomeScrollRestoration: ViewModifier {
  let positions: HomeScrollPositions
  let section: HomeSection?
  let isCurrent: () -> Bool
  var favoriteAddition: UUID?
  @State private var position = ScrollPosition()

  func body(content: Content) -> some View {
    content.scrollPosition($position)
      .onChange(of: favoriteAddition, initial: true) {
        if let favoriteAddition, positions.lastFavoriteAddition != favoriteAddition {
          positions.lastFavoriteAddition = favoriteAddition
          positions.offsets[.favorites] = 0
          position.scrollTo(x: 0)
        }
      }
      .onAppear {
        if let distance = positions.offsets[section], distance > 0,
          favoriteAddition == nil || positions.lastFavoriteAddition == favoriteAddition
        {
          if section == nil {
            position.scrollTo(y: distance)
          } else {
            position.scrollTo(x: distance)
          }
        }
      }
      .onScrollPhaseChange { old, new, change in
        if new == .interacting { positions.permitsColdReveal = false }
        guard new == .idle, old != .tracking, isCurrent() else { return }
        let geometry = change.geometry
        let distance =
          section == nil
          ? geometry.contentOffset.y + geometry.contentInsets.top
          : geometry.contentOffset.x + geometry.contentInsets.leading
        if distance.isFinite { positions.offsets[section] = max(0, distance) }
      }
  }
}

private struct HomeTileStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .environment(\.homeTilePressed, configuration.isPressed)
      .hoverEffect(.highlight)
  }
}

struct HomeTile<Artwork: View>: View {
  let title: String
  let subtitle: String?
  let actionLabel: String
  let action: () -> Void
  @ViewBuilder let artwork: () -> Artwork

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 9) {
        artwork().fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
        if let subtitle {
          AlbumCardLabels(title: title, artist: subtitle)
        } else {
          Text(title).font(MusicType.control).lineLimit(1, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      }.contentShape(.rect)
    }.buttonStyle(HomeTileStyle()).accessibilityLabel(actionLabel)
      .accessibilityValue(subtitle ?? "")
  }
}

extension HomeSection {
  var catalogShelf: CatalogShelf? {
    switch self {
    case .artists: .artists
    case .discover: .discover
    case .favorites: .favorites
    default: nil
    }
  }
  var cardWidth: CGFloat {
    switch self {
    case .playlists, .genres: 119
    case .artists: 116
    default: AlbumCard.shelfWidth
    }
  }
}

struct HomeArtworkWash: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let sections: [HomeSection]
  private var tone: ArtworkTone? {
    guard let library = browser.authorizedLibrary,
      let origin = store.playbackOrigin(library: library)
    else { return nil }
    for section in sections {
      let item: MusicItem?
      switch section {
      case .recent: item = browser.recentAlbums.first
      case .playlists: item = browser.playlistIndex.items?.first?.artworkItem
      case .genres: item = browser.homeGenres.items.first?.covers.first
      case .artists, .favorites, .discover:
        item = section.catalogShelf.flatMap { browser.shelves[$0]?.items.first }
      }
      if let item, let tone = store.coverTone(item, origin: origin) { return tone }
    }
    return nil
  }
  var body: some View {
    if let tone { ArtworkToneGradient(tone: tone, strength: 0.62) }
  }
}

struct HomeRecentGrid<Tiles: View>: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @ViewBuilder let tiles: () -> Tiles
  var body: some View {
    LazyVGrid(
      columns: Array(
        repeating: GridItem(.flexible(), spacing: 7), count: typeSize.isAccessibilitySize ? 1 : 2),
      alignment: .leading, spacing: 6, content: tiles
    )
    .musicPagePadding()
  }
}

struct HomeShelfHeading: View {
  let section: HomeSection
  let loading: Bool
  let enabled: Bool
  let action: () -> Void

  private var title: some View {
    Text(section.title).font(MusicType.section)
  }

  var body: some View {
    Group {
      if section == .favorites {
        Button(action: action) {
          HStack {
            title
            Spacer()
            Image(systemName: "chevron.forward")
              .font(.body.weight(.semibold)).foregroundStyle(.secondary)
          }
          .frame(minHeight: MusicUI.target).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel("View all favorites")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("home-heading-favorites")
      } else {
        HStack {
          title.accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("home-heading-" + section.rawValue)
            .accessibilityValue(loading ? "Loading" : "")
          Spacer()
          if [.discover, .artists, .genres].contains(section) {
            Button(action: action) {
              Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
            }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!enabled)
              .accessibilityLabel("Refresh " + section.title)
          }
        }
      }
    }.musicPagePadding()
  }
}

struct HomeShelfSkeleton: View {
  let section: HomeSection
  var recentCount = 6

  var body: some View {
    if section == .recent {
      HomeRecentGrid {
        ForEach(0..<recentCount, id: \.self) { _ in
          RecentAlbumTileLabel(title: "", placeholder: true) { MusicSkeleton(radius: 0) }
        }
      }.accessibilityHidden(true)
    } else if section == .favorites || section == .discover {
      AlbumShelfSkeleton().accessibilityHidden(true)
    } else {
      MusicCardShelf {
        ForEach(0..<3) { _ in
          VStack(alignment: .leading, spacing: 9) {
            if section == .artists {
              MusicSkeleton(radius: 100).aspectRatio(1, contentMode: .fit)
            } else {
              CollectionSleeves(count: 3) { _ in MusicSkeleton(radius: 6) }
            }
            if section == .playlists {
              AlbumCardLabels(title: "Album title", artist: "Artist", context: .inactive)
                .redacted(reason: .placeholder)
            } else {
              Text("Collection").font(MusicType.control).lineLimit(1, reservesSpace: true)
                .redacted(reason: .placeholder)
            }
          }.frame(width: section.cardWidth, alignment: .leading)
        }
      }.accessibilityHidden(true)
    }
  }
}

struct HomeShelfArrival<Placeholder: View, Contents: View>: View {
  let waiting: Bool
  let populated: Bool
  let positions: HomeScrollPositions
  @ViewBuilder let placeholder: () -> Placeholder
  @ViewBuilder let contents: () -> Contents
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var revealed: Bool

  init(
    waiting: Bool, populated: Bool, positions: HomeScrollPositions,
    @ViewBuilder placeholder: @escaping () -> Placeholder,
    @ViewBuilder contents: @escaping () -> Contents
  ) {
    self.waiting = waiting
    self.populated = populated
    self.positions = positions
    self.placeholder = placeholder
    self.contents = contents
    _revealed = State(initialValue: !waiting)
  }

  var body: some View {
    let blend = !reduceMotion && populated && positions.permitsColdReveal && !revealed
    ZStack(alignment: .topLeading) {
      if !waiting {
        contents().opacity(blend ? 0.16 : 1)
      }
      if waiting || blend {
        placeholder().allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
      }
    }.onChange(of: waiting) { wasWaiting, isWaiting in
      guard wasWaiting, !isWaiting, !revealed else { return }
      if blend {
        withAnimation(AppMotion.reveal.delay(positions.delayForArrival())) {
          revealed = true
        }
      } else {
        revealed = true
      }
    }
  }
}

struct HomeCollectionArt: View {
  let store: PlayerStore
  let origin: PlaybackOrigin?
  let covers: [MusicItem]
  let fallbackTitle: String

  private struct Request: Equatable {
    let origin: PlaybackOrigin?
    let covers: [MusicItem]
  }
  private struct Photos {
    var images: [Data] = []
    mutating func add(_ data: Data?) -> Bool {
      if let data, !images.contains(data) { images.append(data) }
      return images.count == 3
    }
  }
  private var available: [Data] {
    guard let origin else { return [] }
    var photos = Photos()
    for item in covers {
      if photos.add(store.cover(item, origin: origin)) { break }
    }
    return photos.images
  }

  var body: some View {
    let images = available
    CollectionSleeves(count: images.count) { index in
      CoverArt(
        data: images.indices.contains(index) ? images[index] : nil,
        demo: false, fallbackTitle: fallbackTitle)
    }.task(id: Request(origin: origin, covers: covers)) {
      guard let origin else { return }
      var photos = Photos()
      for item in covers {
        guard !Task.isCancelled else { return }
        await store.loadCover(item, origin: origin)
        if photos.add(store.cover(item, origin: origin)) { return }
      }
    }
  }
}

struct HomeLayoutEditor: View {
  let browser: MusicBrowser
  let scope: UUID
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    let layout = browser.homeLayout
    NavigationStack {
      List {
        Section {
          ForEach(layout.order) { section in
            let visible = !layout.hidden.contains(section)
            HStack {
              Text(section.title).font(MusicType.primary)
              Spacer()
              Button {
                change { $0.setVisible(!visible, section: section) }
              } label: {
                Image(systemName: visible ? "eye" : "eye.slash").frame(width: 44, height: 44)
              }.buttonStyle(.borderless).accessibilityLabel(
                (visible ? "Hide " : "Show ") + section.title)
              Menu {
                Button("Move earlier", systemImage: "arrow.up") { move(section, by: -1) }
                  .disabled(section == layout.order.first)
                Button("Move later", systemImage: "arrow.down") { move(section, by: 1) }
                  .disabled(section == layout.order.last)
              } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
              }.accessibilityLabel("Move " + section.title)
            }.accessibilityIdentifier("edit-home-" + section.rawValue)
          }
          .onMove { source, destination in change { $0.move(from: source, to: destination) } }
        }
        Button("Restore default layout") { browser.setHomeLayout(HomeLayout(), scope: scope) }
          .disabled(layout == HomeLayout())
      }
      .environment(\.editMode, .constant(.active))
      .navigationTitle("Customize Home").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
        }
      }
    }.presentationDragIndicator(.visible)
  }

  private func move(_ section: HomeSection, by delta: Int) {
    guard let index = browser.homeLayout.order.firstIndex(of: section),
      browser.homeLayout.order.indices.contains(index + delta)
    else { return }
    change { $0.move(from: IndexSet(integer: index), to: delta < 0 ? index - 1 : index + 2) }
  }
  private func change(_ update: (inout HomeLayout) -> Void) {
    var layout = browser.homeLayout
    update(&layout)
    browser.setHomeLayout(layout, scope: scope)
  }
}

#if DEBUG
  #Preview("Customize Home — large text and RTL") {
    @Previewable @State var browser = MusicBrowser(
      service: FixtureCatalog(
        source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"),
        singleLibrary: true))
    HomeLayoutEditor(browser: browser, scope: browser.scope)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
      .task { await browser.start() }
  }
#endif
