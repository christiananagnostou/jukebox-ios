import SwiftUI

#if DEBUG
  #Preview("Movies — Reset with Unplayed selected") {
    @Previewable @State var space = MediaSpace(
      section: .movies, service: FixtureCatalog.preview(singleLibrary: true))
    @Previewable @State var showing = false
    MediaLibraryPreview(space: space)
      .task {
        await space.open()
        if let library = space.selected {
          space.editFilters(in: library, on: .library) { $0.playback = .unplayed }
        }
        if let query = space.libraryOptions {
          await space.library.prepare(query)
          showing = true
        }
      }
      .sheet(isPresented: $showing) {
        if let request = space.libraryOptions {
          MediaSortSheet(space: space, request: request) {
            space.editFilters(in: request.library, on: .library) { $0 = $0.resettingFilters(on: .library) }
          }
        }
      }
      .tint(AppColor.tint).preferredColorScheme(.dark)
  }
#endif

struct MediaSortSheet: View {
  let space: MediaSpace
  let request: MediaQuery
  let reset: () -> Void

  private func canReset() -> Bool {
    guard let current = space.libraryOptions, current.library == request.library else { return false }
    return current.filtered || current.hasLibrarySortOverride
  }

  var body: some View {
    LibrarySortSheet(
      title: request.bookTab == .finished ? "Filter" : "Sort & filter",
      identifier: "media-sort-sheet", closeID: "close-media-sheet",
      canReset: canReset, reset: reset, resetTitle: request.resetTitle
    ) {
      Section {
        if space.section.kinds.count > 1, request.bookTab != .audio {
          filter("Type", symbol: "square.stack", id: "media-filter-type", key: \.kind,
            choices: [nil] + space.section.kinds.map(Optional.some),
            name: { $0?.plural ?? "All types" }, icon: { $0?.symbol })
        }
        if space.section == .books, request.bookTab != .audio, request.kind != .audioBook {
          filter("Format", symbol: "doc.text", id: "book-format", key: \.bookFormat,
            choices: [nil] + BookFormat.allCases.map(Optional.some), name: { $0?.rawValue ?? "All formats" })
        }
        if request.bookTab != .finished, request.supportsPlaybackFilter || request.playback != .any {
          filter("Playback", symbol: "play.circle", id: "media-filter-playback", key: \.playback,
            choices: MediaQuery.Playback.allCases, name: \.rawValue)
        }
        years
        if space.section != .photos { genres }
      } header: {
        if request.bookTab != .finished { Text("Filter by").foregroundStyle(AppColor.supporting) }
      }
      if request.bookTab != .finished {
        Section(header: Text("Sort by").foregroundStyle(AppColor.supporting)) {
          ForEach(space.section.sortOptions, id: \.self) { sort in
            LibraryChoice(
              title: sort.title(for: space.section), symbol: sort.symbol, selected: request.sort == sort,
              identifier: "media-sort-\(sort)"
            ) { update { $0.sort = sort } }
          }
        }
      }
    }
  }

  private func filter<Value: Hashable>(
    _ title: String, symbol: String, id: String, key: WritableKeyPath<MediaQuery, Value>,
    choices: [Value], name: @escaping (Value) -> String, icon: @escaping (Value) -> String? = { _ in nil }
  ) -> some View {
    let selected = request[keyPath: key]
    return LibraryFilterLink(title: title, symbol: symbol, value: name(selected), identifier: id) {
      LibraryChoiceList {
        ForEach(choices, id: \.self) { value in
          LibraryChoice(title: name(value), symbol: icon(value), selected: value == selected,
            identifier: id + "-" + name(value)) { update { $0[keyPath: key] = value } }
        }
      }
    }
  }

  private var years: some View {
    indexedFilter(
      space.section == .photos ? "Year taken" : "Release year", symbol: "calendar",
      value: request.year.map(String.init) ?? "All years", id: "year"
    ) { index in
      LibraryChoice(
        title: "All years", symbol: nil, selected: request.year == nil, identifier: "media-year-all"
      ) { update { $0.year = nil } }
      ForEach(index.decades, id: \.start) { decade in
        Section(header: Text("\(String(decade.start))s").foregroundStyle(AppColor.supporting)) {
          ForEach(decade.years, id: \.self) { year in
            LibraryChoice(
              title: String(year), symbol: nil, selected: year == request.year,
              identifier: "media-filter-year-\(year)"
            ) { update { $0.year = year } }
          }
        }
      }
      if index.years.isEmpty { Text("No dated items").foregroundStyle(AppColor.supporting) }
    }
  }

  private var genres: some View {
    indexedFilter(
      "Genre", symbol: "tag", value: request.genre?.name.genreTitle ?? "All genres", id: "genre"
    ) { index in
      LibraryChoice(
        title: "All genres", symbol: nil, selected: request.genre == nil, identifier: "media-genre-all"
      ) { update { $0.genre = nil } }
      ForEach(index.genres) { genre in
        LibraryChoice(
          title: genre.name.genreTitle, symbol: nil, selected: genre.id == request.genre?.id,
          identifier: "media-filter-genre-" + genre.id
        ) { update { $0.genre = genre } }
      }
      if index.genres.isEmpty { Text("No genres available").foregroundStyle(AppColor.supporting) }
    }
  }

  private func indexedFilter<Choices: View>(
    _ title: String, symbol: String, value: String, id: String,
    @ViewBuilder choices: @escaping (MediaIndex) -> Choices
  ) -> some View {
    LibraryFilterLink(title: title, symbol: symbol, value: value, identifier: "media-filter-" + id) {
      LibraryChoiceList {
        if let index = space.index {
          choices(index)
        } else if space.indexFailed {
          RetryNotice(message: "Couldn’t load \(title.lowercased()) choices.") {
            Task { await space.loadIndex() }
          }
        } else {
          ForEach(0..<4) { _ in Skeleton().frame(height: AppSize.target) }
        }
      }
      .task { await space.loadIndex() }
    }
  }

  private func update(_ change: (inout MediaQuery) -> Void) {
    space.editFilters(in: request.library, on: .library, change)
  }
}

private extension MediaSection {
  var sortOptions: [MediaQuery.Sort] {
    switch self {
    case .movies: [.title, .newest, .released, .rating, .time, .recent]
    case .photos: [.newest, .title, .released]
    case .books: [.title, .newest, .released, .rating]
    }
  }
}

extension MediaQuery.Sort {
  func title(for section: MediaSection) -> String {
    switch self {
    case .title: "Title A–Z"
    case .released where section == .photos: "Date taken"
    default: rawValue
    }
  }

  fileprivate var symbol: String {
    switch self {
    case .title: "arrow.down"
    case .newest: "clock"
    case .released: "calendar"
    case .rating: "star"
    case .time: "timer"
    case .recent: "clock.arrow.circlepath"
    case .random: "shuffle"
    }
  }
}

extension MediaQuery {
  var hasLibrarySortOverride: Bool {
    bookTab != .finished && sort != library.section.defaultSort(on: .library)
  }

  var resetTitle: String { bookTab == .finished ? "Reset filters" : "Reset filters and sort" }

  var summary: String {
    [
      bookTab == .finished ? nil : sort.title(for: library.section), favorites ? "Favorites" : nil, kind?.plural,
      playback == .any ? nil : playback.rawValue, year.map(String.init), genre?.name.genreTitle,
      bookFormat?.rawValue, credit.map { "\($0.role.rawValue) \($0.name)" },
    ].compactMap { $0 }.joined(separator: ", ")
  }
}
