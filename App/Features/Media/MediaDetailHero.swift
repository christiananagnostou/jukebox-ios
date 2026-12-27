import SwiftUI

struct MediaDetailHero: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  @Binding var tone: ArtworkTone?
  var browse: ((BookCredit) -> Void)?
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    let hero =
      size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.group))
      : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.block))
    hero {
      MediaCover(
        item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3.0,
        radius: 12
      ) { tone = $0 }
      .frame(width: size.isAccessibilitySize ? 108 : 128)
      .shadow(color: .black.opacity(0.22), radius: 14, y: 8)
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        if item.isBook, let series = item.series {
          credit(.series, series, detail: item.volume.map { " · Book \($0)" } ?? "")
        }
        Text(item.title).font(AppType.identity).accessibilityAddTraits(.isHeader)
        if item.isBook {
          ForEach(item.authors, id: \.self) { credit(.author, $0) }
          Text(bookMetadata).font(AppType.notice).foregroundStyle(.secondary)
        } else if !item.subtitle.isEmpty {
          Text(item.subtitle).font(AppType.primary).foregroundStyle(.secondary)
        }
        if let rating = item.rating, rating > 0 {
          MediaRating(rating: rating)
        }
        if !item.genres.isEmpty {
          Text(item.genres.prefix(3).map(\.genreTitle).joined(separator: " · "))
            .font(AppType.primary).foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var bookMetadata: String {
    let format = item.kind == .audioBook ? "Audiobook" : item.format?.uppercased()
    let duration = item.duration.flatMap { listeningTime($0) }
    return [format, item.year.map(String.init), duration].compactMap { $0 }.joined(separator: " · ")
  }

  @ViewBuilder private func credit(_ role: BookCredit.Role, _ name: String, detail: String = "") -> some View {
    if let browse {
      Button { browse(BookCredit(role: role, name: name)) } label: {
        HStack(spacing: AppSpacing.detail) {
          Text(name + detail).font(AppType.control)
          Image(systemName: "chevron.forward").font(AppType.secondary).foregroundStyle(.secondary)
        }.contentShape(.rect)
      }.buttonStyle(.plain)
    } else {
      Text(name + detail).font(AppType.primary).foregroundStyle(.secondary)
    }
  }
}

struct ClearProgressButton: View {
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      Label("Clear progress", systemImage: "gobackward")
        .symbolRenderingMode(.palette).foregroundStyle(.red)
    }
    .tint(.red)
  }
}

struct MediaStartButton: View {
  let title: String
  var reading = false
  var identifier: String?
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label(title, systemImage: reading ? "book" : "play.fill")
        .frame(maxWidth: .infinity).font(AppType.section)
    }.buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(AppColor.onTint)
      .accessibilityIdentifier(identifier ?? (reading ? "book-read" : "media-play"))
  }
}
