import SwiftUI

#if DEBUG
  #Preview("Movies — Continue watching, backdrop and poster") {
    MovieHomePreview()
  }

  #Preview("Movies — Continue watching, large type and RTL") {
    MovieHomePreview()
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }

  #Preview("Movies — Home, cold start") {
    MediaPlaceholders(section: .movies, page: .home, layout: .grid)
  }

  #Preview("Movies — only Recently added visible") {
    let layout: ShelfLayout<MovieHome.Shelf> = {
      var layout = ShelfLayout<MovieHome.Shelf>()
      for shelf in MovieHome.Shelf.allCases where shelf != .newest {
        layout.setVisible(false, section: shelf)
      }
      return layout
    }()
    MovieHomePreview().environment(\.movieHomeLayout, layout)
  }

  private struct MovieHomePreview: View {
    @State private var space = MediaSpace(section: .movies, service: FixtureCatalog.preview(singleLibrary: true))

    var body: some View {
      NavigationStack {
        if let library = space.selected {
          MediaHome(
            space: space, library: library, artwork: MediaArtwork(service: space.service),
            access: nil, showLibrary: {}, resume: { _ in }, open: { _ in })
        } else {
          MediaPlaceholders(section: .movies, page: .home, layout: .grid)
        }
      }.tint(AppColor.tint).task {
        await space.open()
      }
    }
  }
#endif

struct MovieHomeView: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.movieHomeLayout) private var layout
  @State private var selected: String?
  @State private var genre: String?
  @State private var budget = MovieHome.Budget.any

  var body: some View {
    let visible = layout.visible
    let requests = space.movieRequests(visible: visible)
    let failed = requests.filter { request in
      guard let feed = space.shelves[request.shelf], feed.query == request.query,
        case .failed = feed.phase else { return false }
      return true
    }
    let page = space.movieHome(budget: budget, visible: visible)
    VStack(alignment: .leading, spacing: 0) {
      if visible.isEmpty {
        HomeGuide(.hidden, mode: .collection(.movies))
      } else if let page {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          if !failed.isEmpty {
            RetryNotice(message: "Couldn’t refresh all movie shelves.") {
              Task { await space.prepareMovies(failed) }
            }.pagePadding()
          }
          if page.libraryEmpty, failed.isEmpty {
            HomeGuide(.empty, mode: .collection(.movies)) { Task { await space.open(refresh: true) } }
          } else if page.shelves.isEmpty, failed.isEmpty {
            HomeGuide(.sparse, mode: .collection(.movies), action: showLibrary)
          } else {
            ForEach(page.shelves) { shelf in
              section(shelf, on: page)
            }
          }
        }
        .padding(.bottom, AppSpacing.block)
      } else {
        MovieHomeLoading()
      }
    }
    .revealAfterLoading(waiting: page == nil, populated: page != nil)
    .background {
      // Restoring local positions must not restart unrelated cold reads.
      ForEach(requests, id: \.shelf) { request in
        Color.clear.frame(width: 0, height: 0)
          .task(id: request) { await space.prepareMovieShelf(request) }
      }
    }
    .task(id: genre) {
      guard let genre else { return }
      await space.loadIndex()
      guard !Task.isCancelled, space.selected == library, self.genre == genre else { return }
      self.genre = nil
      if let match = space.index?.genres.first(where: { $0.name.genreTitle == genre.genreTitle }) {
        browse(MediaQuery(library: library, genre: match))
      } else {
        browseIndex()
      }
    }
  }

  @ViewBuilder private func section(_ shelf: MovieHome.Shelf, on page: MovieHome) -> some View {
    let items = page.movies[shelf] ?? []
    switch shelf {
    case .watching:
      VStack(alignment: .leading, spacing: 0) {
        HomeShelfHeading(title: shelf.title, action: space.places.isEmpty ? {
          browse(MediaQuery(library: library, playback: .resume))
        } : nil) {
          HomePageDots(items: items, selection: $selected, label: "Watching")
        }
        FeaturePager(items: items, selection: $selected) { item in
          MovieResumeCard(
            item: item, active: item.id == (selected ?? items.first?.id),
            space: space, artwork: artwork, resume: resume, open: open)
        }
        .accessibilityIdentifier("movie-watching-cards")
        .pagePadding()
        .onChange(of: items.map(\.id), initial: true) { before, ids in
          if let selected, ids.contains(selected) { return }
          let old = before.firstIndex { $0 == selected } ?? 0
          selected = ids.isEmpty ? nil : ids[min(old, ids.count - 1)]
        }
      }
    case .links:
      HomeShortcuts {
        Button("Top rated", systemImage: "star") { browse(MediaQuery(library: library, sort: .rating)) }
        if page.fresh {
          Button("Years", systemImage: "calendar", action: browseIndex)
        } else {
          Button("Watched", systemImage: "checkmark.circle") { browse(MediaQuery(library: library, playback: .played)) }
        }
        Button("All movies", systemImage: "square.grid.2x2") {
          browse(MediaQuery(library: library, sort: .newest))
        }.accessibilityIdentifier("media-all-newest")
      }
    case .genres:
      VStack(alignment: .leading, spacing: 0) {
        HomeShelfHeading(title: shelf.title, action: browseIndex)
        CardShelf(snapsToCards: true) {
          ForEach(page.genres) { scene in
            Button { genre = scene.name } label: {
              MovieGenreScene(genre: scene, artwork: artwork)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("movie-genre-" + scene.id)
          }
        }
      }
    case .favorites, .unwatched, .newest, .shortFilms:
      VStack(alignment: .leading, spacing: 0) {
        if shelf == .shortFilms {
          let query = MediaQuery(library: library, sort: .time, ids: items.map(\.id))
          NavigationLink(value: BrowseStep.group(title: shelf.title, request: query)) {
            HomeShelfHeading(title: shelf.title)
          }.buttonStyle(.plain)
        } else {
          HomeShelfHeading(title: shelf.title, identifier: "movie-all-" + shelf.rawValue, action: {
            browse(MediaQuery(library: library, sort: shelf == .unwatched ? .rating : .newest,
              favorites: shelf == .favorites, playback: shelf == .unwatched ? .unplayed : .any))
          }) {
            if shelf == .unwatched { MovieBudgetMenu(budget: $budget) }
          }
        }
        if items.isEmpty {
          HStack {
            Text("No films on this shelf fit that time.").font(AppType.primary)
            Spacer()
            Button("Any length") { budget = .any }.font(AppType.control).frame(minHeight: AppSize.target)
          }.padding(AppSpacing.group).themePanel().pagePadding()
        } else {
          MediaShelfCards(items: items[...], space: space, feed: space.library, artwork: artwork, open: open)
        }
      }
    }
  }

  private func browse(_ query: MediaQuery) {
    guard space.selected == library else { return }
    space.configure(query, on: .library)
    showLibrary()
  }

  private func browseIndex() {
    guard space.selected == library else { return }
    space.configure(MediaQuery(library: library), on: .library)
    space.layout = .index
    showLibrary()
  }
}

private struct MovieBudgetMenu: View {
  @Binding var budget: MovieHome.Budget

  var body: some View {
    Menu {
      Picker("Available time", selection: $budget) {
        ForEach(MovieHome.Budget.allCases, id: \.self) { length in
          Text(length == .any ? "Any length" : "Up to \(length.rawValue) minutes").tag(length)
        }
      }
    } label: {
      HStack(spacing: AppSpacing.detail) {
        Image(systemName: "clock")
        Text(budget == .any ? "Any length" : "≤ \(budget.rawValue) min")
        Image(systemName: "chevron.down").font(AppSymbol.disclosure)
      }
      .font(AppType.control).foregroundStyle(AppColor.supporting)
      .frame(minHeight: AppSize.target)
    }.accessibilityLabel("Available time")
      .accessibilityValue(budget == .any ? "Any length" : "Up to \(budget.rawValue) minutes")
      .accessibilityIdentifier("movie-budget")
  }
}

struct MovieGenreScene: View {
  let genre: MovieHome.Genre
  let artwork: MediaArtwork
  var body: some View {
    MediaCover(item: genre.item, artwork: artwork, aspect: GenreFrame.aspect, radius: 0)
      .modifier(GenreFrame())
      .overlay(LinearGradient(colors: [.clear, AppColor.artworkFade], startPoint: .center, endPoint: .bottom))
      .overlay(alignment: .bottomLeading) {
        Text(genre.id).font(.title2.weight(.semibold)).foregroundStyle(AppColor.onArtwork)
          .lineLimit(2).multilineTextAlignment(.leading).padding(AppSpacing.group)
      }
      .clipShape(.rect(cornerRadius: AppRadius.album))
  }
}

private struct GenreFrame: ViewModifier {
  static let aspect = 210.0 / 122
  @ScaledMetric(relativeTo: .title2) private var width: CGFloat = 210

  func body(content: Content) -> some View { content.frame(width: width, height: width / Self.aspect) }
}

struct MovieHomeLoading: View {
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.movieHomeLayout) private var layout

  var body: some View {
    if layout.visible.isEmpty {
      HomeGuide(.hidden, mode: .collection(.movies))
    } else {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        ForEach(layout.visible) { shelf in
          switch shelf {
          case .watching:
            VStack(alignment: .leading, spacing: 0) {
              HomeShelfHeading(title: shelf.title)
              Skeleton(radius: AppRadius.feature).frame(height: MovieResumeCard.height(type)).pagePadding()
            }
          case .links:
            ShortcutPlaceholders()
          case .genres:
            VStack(alignment: .leading, spacing: 0) {
              HomeShelfHeading(title: shelf.title)
              CardShelf {
                ForEach(0..<3) { _ in Skeleton(radius: AppRadius.album).modifier(GenreFrame()) }
              }
            }
          default:
            VStack(alignment: .leading, spacing: 0) {
              HomeShelfHeading(title: shelf.title)
              MediaCardPlaceholders(
                width: MediaSection.movies.shelfWidth(type), aspect: MediaSection.movies.aspect,
                radius: MediaSection.movies.coverRadius(in: .grid))
            }
          }
        }
      }
      .padding(.bottom, AppSpacing.block)
      .loadingPlaceholder("Loading movies")
    }
  }
}
