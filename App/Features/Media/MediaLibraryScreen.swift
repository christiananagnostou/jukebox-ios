import SwiftUI

struct MediaLibraryScreen: View {
  let store: PlayerStore
  @State private var browser: MediaBrowser
  @State private var artwork: MediaArtwork
  @State private var text = ""
  @State private var selected: LibraryMedia?
  @Environment(\.dynamicTypeSize) private var typeSize

  init(section: MediaSection, service: any MediaCatalogServing, store: PlayerStore) {
    self.store = store
    _browser = State(initialValue: MediaBrowser(section: section, service: service))
    _artwork = State(initialValue: MediaArtwork(service: service))
  }

  private var photos: Bool { browser.section == .photos }
  private var aspect: CGFloat { photos ? 1 : 2.0 / 3.0 }
  private var gap: CGFloat { photos ? 3 : 14 }
  private var columns: [GridItem] {
    let minimum: CGFloat = photos ? 102 : typeSize.isAccessibilitySize ? 230 : 144
    return [GridItem(.adaptive(minimum: minimum), spacing: gap, alignment: .top)]
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: MusicUI.group) {
        if let query = browser.query, browser.libraries.count > 1 {
          libraryPicker(query: query)
        }
        if case .failed(let message) = browser.phase {
          RetryNotice(message: message) {
            Task {
              if browser.nextOffset != nil { await browser.more() } else { await browser.open() }
            }
          }.musicPagePadding()
        }
        if browser.items.isEmpty {
          if browser.phase == .opening {
            grid {
              ForEach(0..<9) { _ in
                VStack(alignment: .leading, spacing: 7) {
                  MusicSkeleton(radius: photos ? 2 : 6).aspectRatio(aspect, contentMode: .fit)
                  if !photos { MusicSkeleton().frame(height: 14).padding(.trailing, 28) }
                }.accessibilityHidden(true)
              }
            }.accessibilityElement(children: .ignore).accessibilityLabel("Loading library")
          } else if browser.phase == .ready {
            empty
          }
        } else {
          grid {
            ForEach(browser.items) { item in
              Button {
                selected = item
              } label: {
                MediaCard(item: item, artwork: artwork, aspect: aspect, photoGrid: photos)
              }
              .buttonStyle(.plain)
              .accessibilityLabel(item.title)
              .accessibilityValue(item.subtitle)
              .accessibilityIdentifier("media-item-" + item.id)
            }
            if let next = browser.nextOffset,
              browser.phase == .ready || browser.phase == .loadingMore
            {
              MusicSkeleton(radius: photos ? 2 : 6).aspectRatio(aspect, contentMode: .fit)
                .accessibilityHidden(true).task(id: next) { await browser.more() }
            }
          }
        }
      }
      .padding(.vertical, photos ? 4 : 12)
      .frame(maxWidth: .infinity)
    }
    .scrollEdgeEffectStyle(.soft, for: .vertical)
    .background(MusicUI.canvas)
    .navigationTitle(browser.section.rawValue)
    .navigationBarTitleDisplayMode(.inline)
    .searchable(
      text: $text, placement: .navigationBarDrawer(displayMode: .always),
      prompt: "Search \(browser.section.rawValue.lowercased())"
    )
    .scrollDismissesKeyboard(.interactively)
    .toolbar { controls }
    .refreshable { await browser.open() }
    .task(id: text) {
      if browser.query == nil { await browser.open() }
      guard !Task.isCancelled, var request = browser.query, request.text != text else { return }
      request.text = text
      await browser.reload(request, debounce: !text.isEmpty)
    }
    .onChange(of: browser.query?.library.id) { selected = nil }
    .navigationDestination(item: $selected) { item in
      switch item.kind {
      case .photo:
        PhotoGallery(browser: browser, artwork: artwork, initial: item)
      case .book:
        BookReader(item: item, service: browser.service, access: store.mediaStorage)
      case .audioBook, .movie, .video:
        MediaDetail(item: item, artwork: artwork, access: store.mediaStorage, store: store)
      }
    }
  }

  @ViewBuilder private func grid<C: View>(@ViewBuilder _ content: () -> C) -> some View {
    LazyVGrid(columns: columns, spacing: photos ? 3 : 22, content: content)
      .padding(.horizontal, photos ? 3 : 16)
  }

  @ViewBuilder private var empty: some View {
    if !text.isEmpty {
      ContentUnavailableView.search(text: text)
    } else if browser.query?.favorites == true {
      ContentUnavailableView {
        Label("No favorites", systemImage: "heart")
      } actions: {
        Button("Show all") { update { $0.favorites = false } }
      }
    } else {
      ContentUnavailableView(
        "No \(browser.section.rawValue.lowercased())", systemImage: browser.section.symbol,
        description: Text(
          browser.libraries.isEmpty
            ? "This account has no matching Jellyfin library."
            : "This library is empty. Pull down to refresh."))
    }
  }

  private func libraryPicker(query: MediaQuery) -> some View {
    Menu {
      Picker(
        "Library",
        selection: Binding(
          get: { query.library },
          set: { library in
            update {
              $0 = MediaQuery(
                library: library, text: text, sort: query.sort, favorites: query.favorites)
            }
          }
        )
      ) {
        ForEach(browser.libraries) { library in Text(library.title).tag(library) }
      }.pickerStyle(.inline)
    } label: {
      HStack(spacing: 8) {
        Text(query.library.title).font(.headline).multilineTextAlignment(.leading)
        Image(systemName: "chevron.up.chevron.down").font(.caption.bold()).foregroundStyle(
          .secondary)
      }.frame(minHeight: 44).contentShape(.rect)
    }
    .foregroundStyle(.primary).padding(.horizontal, 16)
    .accessibilityLabel("Change library").accessibilityValue(query.library.title)
    .accessibilityIdentifier("media-library")
  }

  @ToolbarContentBuilder private var controls: some ToolbarContent {
    if let query = browser.query {
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Picker(
            "Sort by",
            selection: Binding(
              get: { query.sort },
              set: { sort in
                update { $0.sort = sort }
              })
          ) {
            ForEach(MediaQuery.Sort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.inline)
          Toggle(
            "Favorites only", systemImage: "heart",
            isOn: Binding(
              get: { query.favorites }, set: { enabled in update { $0.favorites = enabled } }))
        } label: {
          Label(
            "Library options",
            systemImage: query.favorites ? "heart.fill" : "line.3.horizontal.decrease")
        }.accessibilityIdentifier("media-options")
      }
    }
  }

  private func update(_ change: (inout MediaQuery) -> Void) {
    guard var request = browser.query else { return }
    change(&request)
    Task { await browser.reload(request) }
  }
}

private struct MediaCard: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let aspect: CGFloat
  let photoGrid: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      MediaCover(item: item, artwork: artwork, aspect: aspect, radius: photoGrid ? 2 : 7)
        .overlay(alignment: .bottomLeading) {
          if item.kind == .audioBook || item.kind == .video {
            Image(systemName: item.kind.symbol).font(.caption.bold())
              .foregroundStyle(.white).padding(7).background(.black.opacity(0.65), in: .circle)
              .padding(6)
          }
        }
      if !photoGrid {
        VStack(alignment: .leading, spacing: 3) {
          Text(item.title).font(MusicType.control).lineLimit(2)
          if !item.subtitle.isEmpty {
            Text(item.subtitle).font(MusicType.secondary).foregroundStyle(.secondary).lineLimit(2)
          }
        }
      }
    }.contentShape(.rect)
  }
}
