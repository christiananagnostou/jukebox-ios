import SwiftUI

#if DEBUG
  #Preview("Movies — Search, Tide") {
    MediaSearchPreview(.movies, term: "Tide")
  }

  #Preview("Movies — Search, Drama genre without a title hit") {
    MediaSearchPreview(.movies, term: "Drama")
  }

  #Preview("Photos — Search, images and folders") {
    MediaSearchPreview(.photos, term: "r")
  }

  #Preview("Books — Search, books and audiobooks, large RTL") {
    MediaSearchPreview(.books, term: "a")
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }

  private struct MediaSearchPreview: View {
    @State private var space: MediaSpace
    @FocusState private var focused: Bool
    let artwork: MediaArtwork
    let term: String

    init(_ section: MediaSection, term: String) {
      let catalog = FixtureCatalog.preview(singleLibrary: true, longAlbum: true)
      let space = MediaSpace(section: section, service: catalog)
      self.term = term
      _space = State(initialValue: space)
      artwork = MediaArtwork(service: catalog)
    }

    var body: some View {
      @Bindable var space = space
      NavigationStack {
        if let request = space.request(for: .search) {
          MediaResultsView(
            space: space, browser: space.search, page: .search, request: request,
            artwork: artwork, layout: $space.searchLayout, anchor: $space.searchAnchor,
            focused: $focused, open: { _ in })
            .themeCanvas().pageHeader()
        }
      }.task {
        await space.open()
        space.searchText = term
      }
    }
  }
#endif

struct MediaSearchLinks: View {
  let paths: MediaSearchPaths
  var directory: BookDirectory?

  var body: some View {
    let library = paths.key.library
    LazyVStack(alignment: .leading, spacing: 0) {
      if !paths.genres.isEmpty {
        HomeSectionTitle(title: "Genres")
        ForEach(paths.genres) { genre in
          link(genre.name.genreTitle, symbol: library.section.symbol,
            request: MediaQuery(library: library, genre: genre))
            .accessibilityIdentifier("media-genre-" + genre.id)
        }
      }
      if !paths.years.isEmpty {
        HomeSectionTitle(title: "Years")
        ForEach(paths.years, id: \.self) { year in
          link(String(year), symbol: "calendar",
            request: MediaQuery(library: library, sort: .released, year: year))
            .accessibilityIdentifier("media-year-\(year)")
        }
      }
      if let directory {
        ForEach(BookCredit.Role.allCases, id: \.self) { role in
          if let credits = paths.credits[role], !credits.isEmpty {
            HomeSectionTitle(title: role.rawValue)
            ForEach(credits) { credit in
              link(credit.name, symbol: symbol(role), count: directory.ids(for: credit).count,
                request: MediaQuery(library: library, credit: credit))
                .accessibilityIdentifier("media-credit-" + role.rawValue + "-" + credit.name)
            }
          }
        }
      }
    }.pagePadding()
  }

  private func symbol(_ role: BookCredit.Role) -> String {
    switch role {
    case .author: "person"
    case .narrator: "mic"
    case .series: "books.vertical"
    }
  }

  private func link(_ title: String, symbol: String, count: Int? = nil, request: MediaQuery) -> some View {
    NavigationLink(value: BrowseStep.group(title: title, request: request)) {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: symbol)
          .font(AppSymbol.primaryAction).foregroundStyle(AppColor.tint)
          .frame(width: AppSize.sheetTarget, height: AppSize.sheetTarget)
          .background(AppColor.panel, in: .circle)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(title).font(AppType.body.weight(.medium))
          if let count {
            Text(count == 1 ? "1 title" : "\(count.formatted()) titles")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
          }
        }.multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
      }
      .padding(.vertical, AppSpacing.detail)
      .frame(minHeight: AppSize.primaryAction).contentShape(.rect)
    }.buttonStyle(.plain)
  }
}
