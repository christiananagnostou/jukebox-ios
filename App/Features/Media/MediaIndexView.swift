import SwiftUI

struct MediaGroup: Hashable {
  let title: String
  let request: MediaQuery
}

struct MediaShortcuts: View {
  let space: MediaSpace
  let library: MediaLibrary

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 8) {
        shortcut("Favorites", "heart") { $0.favorites = true }
        switch space.section {
        case .movies:
          shortcut("Unwatched", "eye.slash") { $0.playback = .unplayed }
          shortcut("Top rated", "star") { $0.sort = .rating }
          shortcut("Watched", "checkmark.circle") { $0.playback = .played }
        case .books:
          ForEach(space.section.kinds, id: \.self) { kind in
            shortcut(kind.plural, kind.symbol) { $0.kind = kind }
          }
        case .photos, .games: EmptyView()
        }
      }.musicPagePadding()
    }.scrollIndicators(.hidden)
  }

  private func shortcut(_ title: String, _ symbol: String, _ change: (inout MediaQuery) -> Void)
    -> some View
  {
    var query = MediaQuery(library: library)
    change(&query)
    return NavigationLink(value: MediaGroup(title: title, request: query)) {
      Label(title, systemImage: symbol).font(.subheadline.weight(.medium))
        .padding(.horizontal, 14).frame(minHeight: 44).background(MusicUI.panel, in: .capsule)
    }.buttonStyle(.plain)
  }
}

struct MediaIndexView: View {
  let space: MediaSpace
  let request: MediaQuery
  let artwork: MediaArtwork
  let search: Bool
  let apply: (MediaQuery) -> Void
  @State private var selection: Facet?
  @Environment(\.dynamicTypeSize) private var type

  private enum Facet: String {
    case years = "Years"
    case genres = "Genres"
  }

  private var facets: [Facet] {
    var result: [Facet] = []
    if space.index?.years.isEmpty == false { result.append(.years) }
    if space.index?.genres.isEmpty == false { result.append(.genres) }
    return result
  }

  var body: some View {
    let options = facets
    let active = selection.flatMap { options.contains($0) ? $0 : nil } ?? options.first
    LazyVStack(alignment: .leading, spacing: 16) {
      if search {
        if space.section == .photos {
          Text("Search photos and folders across all libraries").foregroundStyle(.secondary)
          FolderLinks(space: space, artwork: artwork)
        } else if let index = space.index, !index.genres.isEmpty {
          Text("Search by genre").font(.headline)
          genres(index)
        } else if space.index != nil {
          Text("Find a title in your library").foregroundStyle(.secondary)
        }
      } else {
        if options.count > 1, let active {
          Picker("Browse by", selection: Binding(get: { active }, set: { selection = $0 })) {
            ForEach(options, id: \.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.segmented)
        }
        if let index = space.index {
          if active == .genres {
            genres(index)
          } else if active == .years {
            ForEach(index.decades, id: \.start) { decade in
              VStack(alignment: .leading, spacing: 8) {
                Text("\(String(decade.start))s").font(.headline).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [
                  GridItem(.adaptive(minimum: type.isAccessibilitySize ? 128 : 72))
                ]) {
                  ForEach(decade.years, id: \.self) { year in
                    let query = MediaQuery(library: request.library, sort: .released, year: year)
                    NavigationLink(value: MediaGroup(title: String(year), request: space.acrossPhotos(query))) {
                      Text(String(year)).font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(MusicUI.tint.opacity(0.12), in: .rect(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityIdentifier("media-year-\(year)")
                  }
                }
              }
            }
          } else if space.section == .photos {
            ContentUnavailableView("No years available", systemImage: "calendar",
              description: Text("Jellyfin hasn’t indexed any years for these photos."))
          } else {
            ContentUnavailableView(
              "No dates or genres", systemImage: "calendar",
              description: Text("Use the layout menu to browse all titles."))
          }
        }
      }
      if !search || space.section != .photos {
        if space.indexFailed {
          RetryNotice(message: space.section == .photos ? "Couldn’t load years." : "Couldn’t load dates and genres.") {
            Task { await space.loadIndex() }
          }
        } else if space.index == nil {
          MusicSkeleton().frame(height: 46)
        }
      }
    }
    .musicPagePadding().padding(.bottom, 20)
    .task { if !search || space.section != .photos { await space.loadIndex() } }
  }

  private func genres(_ index: MediaIndex) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 194 : 144))]) {
      ForEach(index.genres) { genre in
        let query = MediaQuery(library: request.library, genre: genre)
        Group {
          if search {
            Button {
              apply(query)
            } label: {
              row(genre.name)
            }
          } else {
            NavigationLink(value: MediaGroup(title: genre.name, request: query)) { row(genre.name) }
          }
        }.buttonStyle(.plain).accessibilityIdentifier("media-genre-" + genre.id)
      }
    }
  }

  private func row(_ title: String) -> some View {
    HStack {
      Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
      Spacer()
      Image(systemName: search ? "magnifyingglass" : "chevron.forward").font(.caption)
        .foregroundStyle(.secondary)
    }.padding(.horizontal, 12).frame(minHeight: 48).background(
      MusicUI.panel, in: .rect(cornerRadius: 12))
  }
}
