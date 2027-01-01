import SwiftUI

struct MediaGroup: Hashable {
  let title: String
  let request: MediaQuery
}

struct ShortcutPlaceholders: View {
  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      ForEach(0..<3) { _ in Skeleton(radius: AppRadius.pill).frame(height: AppSize.target) }
    }.pagePadding()
  }
}

struct HomeShortcuts<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: AppSpacing.compact, content: content).pagePadding()
      ScrollView(.horizontal) {
        HStack(spacing: AppSpacing.compact, content: content).pagePadding()
      }.scrollIndicators(.hidden)
    }
    .buttonStyle(HomeShortcutStyle())
  }
}

private struct HomeShortcutStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(AppType.control)
      .fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, AppSpacing.compact)
      .frame(maxWidth: .infinity, minHeight: AppSize.target)
      .themePanel(radius: AppRadius.pill)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? AppMotion.peripheralOpacity : 1)
  }
}

extension BookTab {
  var facet: MediaIndexView.Facet? {
    switch self {
    case .years: .years
    case .genres: .genres
    case .all, .reading, .wanted, .finished, .audio, .bookmarks: nil
    }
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

  enum Facet: String {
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
    let fixed = request.bookTab.facet
    let active = fixed ?? selection.flatMap { options.contains($0) ? $0 : nil } ?? options.first
    LazyVStack(alignment: .leading, spacing: AppSpacing.block) {
      if search {
        if space.section == .photos {
          SearchIndexLoading(section: .photos)
          FolderLinks(space: space, artwork: artwork)
        } else if let index = space.index, !index.genres.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            ShelfTitle(title: "Search by genre", showsChevron: false)
            genres(index)
          }
        } else if space.index != nil {
          Text("Find a title in your library").foregroundStyle(AppColor.supporting)
        }
      } else {
        if fixed == nil, options.count > 1, let active {
          Picker("Browse by", selection: Binding(get: { active }, set: { selection = $0 })) {
            ForEach(options, id: \.self) { Text($0.rawValue).tag($0) }
          }.pickerStyle(.segmented)
        }
        if let index = space.index {
          if let fixed, !options.contains(fixed) {
            ContentUnavailableView(request.bookTab.emptyTitle,
              systemImage: fixed == .years ? "calendar" : "tag")
          } else if active == .genres {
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
                      .frame(maxWidth: .infinity, minHeight: AppSize.sheetTarget)
                      .background(AppColor.highlight, in: .rect(cornerRadius: AppRadius.panel))
                    Group {
                      if space.section == .books {
                        Button { apply(query) } label: { title }
                      } else {
                        NavigationLink(value: BrowseStep.group(title: String(year), request: space.acrossPhotos(query))) {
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
          let subject = fixed?.rawValue.lowercased() ?? (space.section == .photos ? "years" : "dates and genres")
          RetryNotice(message: "Couldn’t load \(subject).") {
            Task { await space.loadIndex() }
          }
        } else if space.index == nil {
          SearchIndexLoading(section: space.section, search: search)
        }
      }
    }
    .pagePadding().padding(.bottom, AppSpacing.block)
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
              LibraryGenreLabel(title: genre.name.genreTitle, search: true)
            }
          } else {
            NavigationLink(value: BrowseStep.group(title: genre.name.genreTitle, request: query)) {
              LibraryGenreLabel(title: genre.name.genreTitle)
            }
          }
        }.buttonStyle(.plain).accessibilityIdentifier("media-genre-" + genre.id)
      }
    }
  }
}

struct SearchIndexLoading: View {
  let section: MediaSection
  var search = true

  var body: some View {
    if search && section == .photos {
      Text("Search photos and folders across all libraries")
        .foregroundStyle(AppColor.supporting).frame(maxWidth: .infinity, alignment: .leading)
    } else {
      VStack(alignment: .leading, spacing: 0) {
        if search { ShelfTitle(title: "Search by genre", showsChevron: false).redacted(reason: .placeholder) }
        LibraryGenreGrid {
          ForEach(0..<6) { _ in Skeleton().frame(height: AppSize.sheetTarget) }
        }
      }.loadingPlaceholder("Loading filters")
    }
  }
}
