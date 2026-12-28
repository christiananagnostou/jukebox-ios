import SwiftUI

struct MediaDetailColumn<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block, content: content)
      .pagePadding().frame(maxWidth: AppSize.detailWidth).frame(maxWidth: .infinity)
  }
}

struct MediaDetailHero<Actions: View>: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  var browse: ((BookCredit) -> Void)?
  var progress: Double?
  var bookProgress: BookProgress?
  @ViewBuilder let actions: () -> Actions
  @Environment(\.dynamicTypeSize) private var size

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      identity
      if let progress = bookProgress?.fraction ?? progress, progress > 0 {
        ProgressView(value: progress).tint(AppColor.tint)
          .accessibilityLabel("Progress")
          .accessibilityValue(progress.formatted(.percent.precision(.fractionLength(0))))
          .accessibilityHidden(bookProgress != nil)
      }
      if let bookProgress {
        BookPageLabel(progress: bookProgress).font(AppType.notice).foregroundStyle(AppColor.supporting)
          .accessibilityLabel(bookProgress.accessibilityValue)
      }
      actions()
      if let overview = item.overview, !overview.isEmpty {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          Text("About").font(AppType.section).accessibilityAddTraits(.isHeader)
          Text(overview).font(AppType.body).lineSpacing(3).textSelection(.enabled)
        }
      }
    }
  }

  private var identity: some View {
    let hero =
      size.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.group))
      : AnyLayout(HStackLayout(alignment: .center, spacing: AppSpacing.block))
    return hero {
      MediaCover(
        item: item, artwork: artwork, aspect: item.kind == .audioBook ? 1 : 2.0 / 3.0,
        radius: AppRadius.panel
      )
      .frame(width: size.isAccessibilitySize ? 108 : 128)
      .appShadow(.largeCover)
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        if item.isBook, let series = item.series {
          BookCreditLabel(credit: BookCredit(role: .series, name: series),
            detail: item.volume.map { " · Book \($0)" } ?? "", browse: browse)
        }
        Text(item.title).font(AppType.identity).accessibilityAddTraits(.isHeader)
        if item.isBook {
          if !item.authors.isEmpty {
            VStack(alignment: .leading, spacing: browse == nil ? AppSpacing.detail : 0) {
              ForEach(item.authors, id: \.self) { author in
                BookCreditLabel(credit: BookCredit(role: .author, name: author), browse: browse)
              }
            }
          }
          if !bookMetadata.isEmpty {
            Text(bookMetadata).font(AppType.notice).foregroundStyle(AppColor.supporting)
          }
        } else if !item.subtitle.isEmpty {
          Text(item.subtitle).font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        if let rating = item.rating, rating > 0 {
          MediaRating(rating: rating)
        }
        if !item.genres.isEmpty {
          Text(item.genres.prefix(3).map(\.genreTitle).joined(separator: " · "))
            .font(AppType.primary).foregroundStyle(AppColor.supporting)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var bookMetadata: String {
    let format = item.kind == .audioBook ? "Audiobook" : item.format?.uppercased()
    let duration = item.duration.flatMap { listeningTime($0) }
    return [format, item.year.map(String.init), duration].compactMap { $0 }.joined(separator: " · ")
  }
}

struct BookCreditLabel: View {
  let credit: BookCredit
  var detail = ""
  let browse: ((BookCredit) -> Void)?

  private var title: String {
    credit.role == .narrator ? "Narrated by " + credit.name : credit.name + detail
  }

  var body: some View {
    if let browse {
      Button { browse(credit) } label: {
        HStack(spacing: AppSpacing.detail) {
          if credit.role == .narrator { Image(systemName: "headphones") }
          Text(title).multilineTextAlignment(.leading)
          Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
        }
        .font(AppType.control)
        .frame(minWidth: AppSize.sheetTarget, minHeight: AppSize.sheetTarget, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain).accessibilityLabel(title)
      .accessibilityHint(credit.heading)
    } else {
      Text(title).font(AppType.primary).foregroundStyle(AppColor.supporting)
    }
  }
}

struct MediaDetailActions<Content: View>: View {
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.compact))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    layout { content() }.controlSize(.large).buttonStyle(.glass)
  }
}

struct MediaRestartButton: View {
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    Button(action: action) {
      if type.isAccessibilitySize {
        Label("Start over", systemImage: "arrow.counterclockwise")
      } else {
        Image(systemName: "arrow.counterclockwise")
      }
    }.accessibilityLabel("Start over").accessibilityIdentifier("media-restart")
  }
}

struct ClearProgressButton: View {
  let action: () -> Void

  var body: some View {
    Button(role: .destructive, action: action) {
      Label("Clear progress", systemImage: "gobackward")
        .symbolRenderingMode(.palette).foregroundStyle(AppColor.danger)
    }
    .tint(AppColor.danger)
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
