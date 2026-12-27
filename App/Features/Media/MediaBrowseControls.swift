import SwiftUI

struct MediaSortSheet: View {
  let space: MediaSpace
  let request: MediaQuery
  let reset: (() -> Void)?

  var body: some View {
    LibrarySortSheet(
      title: request.bookTab == .finished ? "Filter" : "Sort & filter",
      identifier: "media-sort-sheet", closeID: "close-media-sheet", reset: reset, resetTitle: request.resetTitle
    ) {
      Section {
        if space.section.kinds.count > 1, request.bookTab != .audio {
          Picker(selection: selection(\.kind)) {
            Text("All types").tag(LibraryMedia.Kind?.none)
            ForEach(space.section.kinds, id: \.self) { kind in
              Label(kind.plural, systemImage: kind.symbol).tag(Optional(kind))
            }
          } label: {
            Label("Type", systemImage: "square.stack")
          }.pickerStyle(.navigationLink).accessibilityIdentifier("media-filter-type")
        }
        if space.section == .books, request.bookTab != .audio, request.kind != .audioBook {
          Picker(selection: selection(\.bookFormat)) {
            Text("All formats").tag(BookFormat?.none)
            ForEach(BookFormat.allCases, id: \.self) { format in
              Text(format.rawValue).tag(Optional(format))
            }
          } label: {
            Label("Format", systemImage: "doc.text")
          }.pickerStyle(.navigationLink).accessibilityIdentifier("book-format")
        }
        if request.bookTab != .finished, request.supportsPlaybackFilter || request.playback != .any {
          Picker(selection: selection(\.playback)) {
            ForEach(MediaQuery.Playback.allCases, id: \.self) { state in
              Text(state.rawValue).tag(state)
            }
          } label: {
            Label("Playback", systemImage: "play.circle")
          }.pickerStyle(.navigationLink).accessibilityIdentifier("media-filter-playback")
        }
        years
        if space.section != .photos { genres }
      }
      if request.bookTab != .finished {
        Section("Sort by") {
          ForEach(space.section.sortOptions, id: \.self) { sort in
            LibrarySortChoice(
              title: sort.title(for: space.section), symbol: sort.symbol, selected: request.sort == sort,
              identifier: "media-sort-\(sort)"
            ) { update { $0.sort = sort } }
          }
        }
      }
    }
  }

  private var years: some View {
    indexedFilter(
      space.section == .photos ? "Year taken" : "Release year", symbol: "calendar",
      value: request.year.map(String.init) ?? "All years", id: "year"
    ) { index in
      LibrarySortChoice(
        title: "All years", symbol: nil, selected: request.year == nil, identifier: "media-year-all"
      ) { update { $0.year = nil } }
      ForEach(index.decades, id: \.start) { decade in
        Section("\(String(decade.start))s") {
          ForEach(decade.years, id: \.self) { year in
            LibrarySortChoice(
              title: String(year), symbol: nil, selected: year == request.year,
              identifier: "media-filter-year-\(year)"
            ) { update { $0.year = year } }
          }
        }
      }
      if index.years.isEmpty { Text("No dated items").foregroundStyle(.secondary) }
    }
  }

  private var genres: some View {
    indexedFilter(
      "Genre", symbol: "tag", value: request.genre?.name.genreTitle ?? "All genres", id: "genre"
    ) { index in
      LibrarySortChoice(
        title: "All genres", symbol: nil, selected: request.genre == nil, identifier: "media-genre-all"
      ) { update { $0.genre = nil } }
      ForEach(index.genres) { genre in
        LibrarySortChoice(
          title: genre.name.genreTitle, symbol: nil, selected: genre.id == request.genre?.id,
          identifier: "media-filter-genre-" + genre.id
        ) { update { $0.genre = genre } }
      }
      if index.genres.isEmpty { Text("No genres available").foregroundStyle(.secondary) }
    }
  }

  private func indexedFilter<Choices: View>(
    _ title: String, symbol: String, value: String, id: String,
    @ViewBuilder choices: @escaping (MediaIndex) -> Choices
  ) -> some View {
    NavigationLink {
      List {
        if let index = space.index {
          choices(index)
        } else if space.indexFailed {
          RetryNotice(message: "Couldn’t load \(title.lowercased()) choices.") {
            Task { await space.loadIndex() }
          }
        } else {
          ForEach(0..<4) { _ in Skeleton().frame(height: AppSize.target) }
        }
      }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task { await space.loadIndex() }
    } label: {
      LabeledContent {
        Text(value).lineLimit(1)
      } label: {
        Label(title, systemImage: symbol)
      }.frame(minHeight: 36)
    }.accessibilityIdentifier("media-filter-" + id)
  }

  private func update(_ change: (inout MediaQuery) -> Void) {
    space.editFilters(in: request.library, on: .library, change)
  }

  private func selection<Value>(_ key: WritableKeyPath<MediaQuery, Value>) -> Binding<Value> {
    Binding(get: { request[keyPath: key] }, set: { value in update { $0[keyPath: key] = value } })
  }
}

private extension MediaSection {
  var sortOptions: [MediaQuery.Sort] {
    switch self {
    case .movies: [.title, .newest, .released, .rating, .time, .recent]
    case .photos: [.newest, .title, .released]
    case .books: [.title, .newest, .released, .rating]
    case .games: []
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
  var resetTitle: String { bookTab == .finished ? "Reset filters" : "Reset filters and sort" }

  var summary: String {
    [
      bookTab == .finished ? nil : sort.title(for: library.section), favorites ? "Favorites" : nil, kind?.plural,
      bookTab == .finished ? bookFormat?.rawValue : nil,
      playback == .any ? nil : playback.rawValue, year.map(String.init), genre?.name.genreTitle,
      bookFormat?.rawValue, credit.map { "\($0.role.rawValue) \($0.name)" },
    ].compactMap { $0 }.joined(separator: ", ")
  }
}
