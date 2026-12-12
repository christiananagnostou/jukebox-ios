import SwiftUI

struct MediaIndexView: View {
  let space: MediaSpace
  let request: MediaQuery
  let search: Bool
  let apply: (MediaQuery) -> Void
  @Environment(\.dynamicTypeSize) private var type

  private var columns: [GridItem] {
    [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 194 : 144), spacing: 10)]
  }

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 20) {
      LazyVGrid(columns: columns, spacing: 10) {
        if !search {
          shortcut("All items", symbol: "square.grid.2x2") { _ in }
        }
        shortcut("Favorites", symbol: "heart") { $0.favorites = true }
        switch space.section {
        case .movies:
          shortcut("Unwatched", symbol: "eye.slash") { $0.playback = .unplayed }
          shortcut("In progress", symbol: "play.circle") { $0.playback = .resume }
          shortcut("Watched", symbol: "checkmark.circle") { $0.playback = .played }
          shortcut("Top rated", symbol: "star") { $0.sort = .rating }
        case .books, .photos:
          ForEach(space.section.kinds, id: \.self) { kind in
            shortcut(kind.plural, symbol: kind.symbol) { $0.kind = kind }
          }
        case .games: EmptyView()
        }
      }
      if let index = space.index {
        if !index.genres.isEmpty {
          Text("Genres").font(.title3.bold()).accessibilityAddTraits(.isHeader)
          LazyVGrid(columns: columns, spacing: 8) {
            ForEach(index.genres) { genre in
              Button {
                select { $0.genre = genre }
              } label: {
                HStack {
                  Text(genre.name).font(.subheadline.weight(.medium)).multilineTextAlignment(
                    .leading)
                  Spacer()
                  Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).frame(minHeight: 46)
                .background(MusicUI.panel, in: .rect(cornerRadius: 12))
              }.buttonStyle(.plain).accessibilityIdentifier("media-genre-" + genre.id)
            }
          }
        }
        ForEach(index.decades, id: \.start) { decade in
          VStack(alignment: .leading, spacing: 10) {
            Text("\(String(decade.start))s").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            LazyVGrid(
              columns: [
                GridItem(
                  .adaptive(minimum: type.isAccessibilitySize ? 128 : 68),
                  spacing: 8)
              ], spacing: 8
            ) {
              ForEach(decade.years, id: \.self) { year in
                Button {
                  select { $0.year = year }
                } label: {
                  Text(String(year)).font(.subheadline.weight(.semibold).monospacedDigit())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(MusicUI.tint.opacity(0.13), in: .rect(cornerRadius: 12))
                }.buttonStyle(.plain).accessibilityIdentifier("media-year-\(year)")
              }
            }
          }
        }
        if index.years.isEmpty, index.genres.isEmpty, !search {
          Text("This library has no year or genre information. Choose All items to browse it.")
            .font(.subheadline).foregroundStyle(.secondary)
        }
      } else if space.indexFailed {
        RetryNotice(message: "Couldn’t load the library index.") {
          Task { await space.loadIndex() }
        }
      } else {
        MusicSkeleton().frame(width: 120, height: 20)
        LazyVGrid(columns: columns) {
          ForEach(0..<4) { _ in MusicSkeleton().frame(height: 46) }
        }.accessibilityHidden(true)
      }
    }
    .musicPagePadding().padding(.bottom, 20)
    .task { await space.loadIndex() }
  }

  private func shortcut(_ title: String, symbol: String, set: @escaping (inout MediaQuery) -> Void)
    -> some View
  {
    Button {
      select(set)
    } label: {
      VStack(alignment: .leading, spacing: 14) {
        Image(systemName: symbol).font(.title3).foregroundStyle(MusicUI.tint)
        Text(title).font(.headline).multilineTextAlignment(.leading)
      }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(
          LinearGradient(
            colors: [MusicUI.tint.opacity(0.15), MusicUI.panel],
            startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 16))
    }.buttonStyle(.plain)
  }

  private func select(_ change: (inout MediaQuery) -> Void) {
    var query = MediaQuery(library: request.library, sort: request.sort)
    change(&query)
    apply(query)
  }
}
