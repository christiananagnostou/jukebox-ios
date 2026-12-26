import SwiftUI

#if DEBUG
  #Preview("Books — Home, continue reading and listening") {
    @Previewable @State var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true))
    NavigationStack {
      if let library = space.selected {
        MediaHome(
          space: space, library: library, artwork: MediaArtwork(service: space.service),
          access: nil, showLibrary: {}, resume: { _ in }, open: { _ in })
      } else {
        MediaPlaceholders(section: .books, page: .home, layout: .grid)
      }
    }.tint(AppColor.tint).task {
      await space.open()
      if let library = space.selected {
        let book = LibraryMedia(id: "coast", title: "On distant shores", kind: .book,
          format: "pdf", libraryID: library.id)
        space.setLocalPosition(1, for: book, pageCount: 3)
      }
    }
  }

  #Preview("Books — Home, cold start") {
    NavigationStack {
      MediaPlaceholders(section: .books, page: .home, layout: .grid)
    }
  }
#endif

struct BookHomeView: View {
  let space: MediaSpace
  let library: MediaLibrary
  let artwork: MediaArtwork
  let access: CatalogSnapshotAccess?
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  private enum Opening { case places, shelves, ready }
  @State private var opening = Opening.places
  @State private var tone: ArtworkTone?

  var body: some View {
    let requests = space.bookRequests
    let pending = requests.compactMap { request -> MediaShelf? in
      guard let feed = space.shelves[request.shelf] else { return nil }
      if feed.query != request.query { return request.shelf }
      return opening != .ready && feed.phase == .opening && feed.items.isEmpty ? request.shelf : nil
    }
    let failures = requests.filter {
      if case .failed = space.shelves[$0.shelf]?.phase { return true }
      return false
    }
    let page = space.bookHome(in: library, pending: Set(pending))
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      if page.loading.contains(.reader) {
        BookHomeLoading.reader
      } else if let item = page.book {
        reading(item).pagePadding()
      }
      if page.loading.contains(.audio) {
        BookHomeLoading.audio
      } else if let item = page.audio {
        listening(item).pagePadding()
      }
      if page.loading.contains(.shelves) {
        BookShelfLoading()
      } else {
        if !failures.isEmpty {
          RetryNotice(message: "Couldn’t refresh all book shelves.") {
            Task { await space.prepareBooks(failures) }
          }.pagePadding()
        } else if page.isEmpty {
          ContentUnavailableView("Library empty", systemImage: MediaSection.books.symbol,
            description: Text("Pull down to refresh."))
        }
        ForEach(page.shelves) { shelf in
          VStack(alignment: .leading, spacing: 0) {
            Button { browse(shelf.query) } label: {
              ShelfTitle(title: shelf.title)
            }.buttonStyle(.plain).pagePadding()
              .accessibilityLabel("See all \(shelf.title.lowercased())")
              .accessibilityIdentifier("media-all-\(shelf.id.rawValue)")
            MediaShelfCards(
              items: shelf.items[...], space: space, feed: space.library, artwork: artwork, open: open)
          }
        }
      }
    }
    .padding(.bottom, AppSpacing.block)
    .revealAfterLoading(waiting: page.loading.contains(.reader), populated: page.book != nil)
    .task {
      await space.loadPlaces(access)
      if !Task.isCancelled, opening == .places { opening = .shelves }
    }
    .task(id: opening == .places ? [] : requests) {
      guard opening != .places else { return }
      await space.prepareBooks(requests)
      if !Task.isCancelled { opening = .ready }
    }
  }

  private func browse(_ query: MediaQuery) {
    space.configure(query, on: .library)
    showLibrary()
  }

  private func reading(_ item: LibraryMedia) -> some View {
    let progress = space.localPlace(for: item)?.bookProgress
    let wanted = space.bookLists.wanted == [item.id]
    return BookReadingCard {
      MediaItemButton(item: item, space: space, source: space.library, open: open, bookProgress: progress) {
        MediaCover(item: item, artwork: artwork, aspect: MediaSection.books.aspect, radius: AppRadius.tile) {
          tone = $0
        }
      }
    } details: {
      if progress != nil || wanted {
        let label = progress == nil ? BookTab.wanted.rawValue : "Continue reading"
        Button { browse(MediaQuery(library: library, bookTab: progress == nil ? .wanted : .reading)) } label: {
          HStack(spacing: AppSpacing.detail) {
            Text(label)
            Image(systemName: "chevron.forward").font(AppType.secondary).accessibilityHidden(true)
          }.frame(minHeight: AppSize.target, alignment: .center).contentShape(.rect)
        }.buttonStyle(.plain).font(AppType.notice).foregroundStyle(AppColor.supporting)
          .padding(.vertical, -AppSpacing.compact)
          .accessibilityLabel("See all \(label.lowercased())")
          .accessibilityIdentifier(progress == nil ? "media-all-wanted" : "media-all-local")
      } else {
        Text("Up next").font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
      Text(item.title).font(AppType.identity).lineLimit(2).accessibilityAddTraits(.isHeader)
      if !item.authors.isEmpty {
        Text(item.authors.joined(separator: ", ")).font(AppType.primary).lineLimit(1).foregroundStyle(.secondary)
      }
      if let progress {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          if let fraction = progress.fraction {
            ProgressView(value: fraction).tint(AppColor.tint).accessibilityHidden(true)
          }
          Text(progress.pageLabel).font(AppType.secondary).foregroundStyle(AppColor.supporting)
        }
      }
      MediaStartButton(title: progress == nil ? "Read" : "Resume", reading: true, identifier: "book-continue") {
        resume(item)
      }
    }
    .background { ArtworkToneGradient(tone: tone).background(AppColor.panel) }
    .clipShape(.rect(cornerRadius: AppRadius.feature))
  }

  private func listening(_ item: LibraryMedia) -> some View {
    let position = space.listeningPoint(for: item).seconds
    let subtitle = audioDescription(item, at: position)
    return HStack(spacing: AppSpacing.group) {
      MediaItemButton(item: item, space: space, source: space.library, open: open) {
        HStack(spacing: AppSpacing.group) {
          MediaCover(item: item, artwork: artwork, aspect: 1, radius: AppRadius.tile)
            .frame(width: BookAudioLabel.side)
          BookAudioLabel(title: item.title, subtitle: subtitle)
        }.multilineTextAlignment(.leading)
      }.accessibilityValue(subtitle)
      Button { resume(item) } label: {
        Image(systemName: "play.fill").font(AppType.section)
          .frame(width: AppSize.target, height: AppSize.target)
          .background(AppColor.panel, in: .circle)
      }.buttonStyle(.plain)
        .accessibilityLabel("Resume \(item.title)")
        .accessibilityIdentifier("book-continue-audio")
    }
  }

  private func audioDescription(_ item: LibraryMedia, at position: Double) -> String {
    var parts: [String] = []
    if let chapter = item.chapters.lastIndex(where: { $0.start <= position }) {
      parts.append("Chapter \(chapter + 1)")
    }
    if let duration = item.duration, duration > position, let time = listeningTime(duration - position) {
      parts.append("\(time) left")
    }
    return parts.isEmpty ? "Continue listening" : parts.joined(separator: " · ")
  }
}

private struct BookReadingCard<Cover: View, Details: View>: View {
  @ViewBuilder let cover: () -> Cover
  @ViewBuilder let details: () -> Details

  var body: some View {
    MediaHighlightLayout(coverWidth: 124) {
      cover().shadow(color: .black.opacity(0.2), radius: 9, y: 5)
    } details: {
      details()
    }
  }
}

private struct BookAudioLabel: View {
  static let side: CGFloat = 56
  let title: String
  let subtitle: String

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(title).font(AppType.section).lineLimit(1)
      Label(subtitle, systemImage: "headphones").font(AppType.notice).foregroundStyle(.secondary)
        .lineLimit(2)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct BookHomeLoading: View {
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      Self.reader
      Self.audio
      BookShelfLoading()
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading books")
    .accessibilityIdentifier("book-home-loading")
  }

  static var reader: some View {
    BookReadingCard {
      Skeleton(radius: AppRadius.tile).aspectRatio(MediaSection.books.aspect, contentMode: .fit)
    } details: {
      Text("Continue reading").font(AppType.notice)
      Text("Featured book").font(AppType.identity)
      Text("Author").font(AppType.primary)
      Skeleton(radius: AppSize.target / 2).frame(height: AppSize.target)
    }
    .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.feature))
    .pagePadding()
    .redacted(reason: .placeholder)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading book")
    .accessibilityIdentifier("book-feature-loading")
  }

  static var audio: some View {
    HStack(spacing: AppSpacing.group) {
      Skeleton(radius: AppRadius.tile).frame(width: BookAudioLabel.side, height: BookAudioLabel.side)
      BookAudioLabel(title: "Continue listening", subtitle: "Chapter and time left")
      Skeleton(radius: AppSize.target / 2).frame(width: AppSize.target, height: AppSize.target)
    }
    .pagePadding()
    .redacted(reason: .placeholder)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading audiobook")
    .accessibilityIdentifier("book-audio-loading")
  }
}

private struct BookShelfLoading: View {
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ShelfTitle(title: BookTab.wanted.rawValue).pagePadding()
      MediaCardPlaceholders(width: MediaSection.books.shelfWidth(type),
        aspect: MediaSection.books.aspect, radius: AppRadius.tile)
    }
    .redacted(reason: .placeholder)
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading books")
    .accessibilityIdentifier("book-home-loading")
  }
}
