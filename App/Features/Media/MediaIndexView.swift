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
      HStack(spacing: AppSpacing.compact) {
        shortcut("Favorites", "heart") { $0.favorites = true }
        switch space.section {
        case .movies:
          shortcut("Unwatched", "eye.slash") { $0.playback = .unplayed }
          shortcut("Top rated", "star") { $0.sort = .rating }
          shortcut("Watched", "checkmark.circle") { $0.playback = .played }
        case .books, .photos, .games: EmptyView()
        }
      }.pagePadding()
    }.scrollIndicators(.hidden)
  }

  private func shortcut(_ title: String, _ symbol: String, _ change: (inout MediaQuery) -> Void)
    -> some View
  {
    var query = MediaQuery(library: library)
    change(&query)
    return NavigationLink(value: MediaGroup(title: title, request: query)) {
      Label(title, systemImage: symbol).font(AppType.control)
        .padding(.horizontal, AppSpacing.group).frame(minHeight: AppSize.target).background(AppColor.panel, in: .capsule)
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
    LazyVStack(alignment: .leading, spacing: AppSpacing.block) {
      if search {
        if space.section == .photos {
          Text("Search photos and folders across all libraries").foregroundStyle(.secondary)
          FolderLinks(space: space, artwork: artwork)
        } else if let index = space.index, !index.genres.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ShelfTitle(title: "Search by genre", showsChevron: false)
            genres(index)
          }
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
              VStack(alignment: .leading, spacing: 0) {
                ShelfTitle(title: "\(String(decade.start))s", showsChevron: false)
                LazyVGrid(columns: [
                  GridItem(.adaptive(minimum: type.isAccessibilitySize ? 128 : 72), spacing: AppSpacing.compact)
                ], spacing: AppSpacing.compact) {
                  ForEach(decade.years, id: \.self) { year in
                    let query = MediaQuery(library: request.library, sort: .released, year: year)
                    let title = Text(String(year)).font(AppType.control.monospacedDigit())
                      .frame(maxWidth: .infinity, minHeight: 48)
                      .background(AppColor.tint.opacity(0.12), in: .rect(cornerRadius: AppRadius.panel))
                    Group {
                      if space.section == .books {
                        Button { apply(query) } label: { title }
                      } else {
                        NavigationLink(value: MediaGroup(title: String(year), request: space.acrossPhotos(query))) {
                          title
                        }
                      }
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
          Skeleton().frame(height: AppSize.target)
        }
      }
    }
    .pagePadding().padding(.bottom, AppSpacing.block)
    .task { if !search || space.section != .photos { await space.loadIndex() } }
  }

  private func genres(_ index: MediaIndex) -> some View {
    LibraryGenreGrid {
      ForEach(index.genres) { genre in
        let query = MediaQuery(library: request.library, genre: genre)
        Group {
          if search || space.section == .books {
            Button {
              apply(query)
            } label: {
              LibraryGenreLabel(title: genre.name, search: true)
            }
          } else {
            NavigationLink(value: MediaGroup(title: genre.name, request: query)) {
              LibraryGenreLabel(title: genre.name)
            }
          }
        }.buttonStyle(.plain).accessibilityIdentifier("media-genre-" + genre.id)
      }
    }
  }
}
