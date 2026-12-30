import SwiftUI

#if DEBUG
  #Preview("Books — Home, first book at large type") {
    BookHomePreview(reading: []).environment(\.dynamicTypeSize, .accessibility3)
  }

  #Preview("Books — Home, cold start at large type") {
    NavigationStack {
      MediaPlaceholders(section: .books, page: .home, layout: .grid)
    }.environment(\.dynamicTypeSize, .accessibility3)
  }

  #Preview("Books — Home, continue reading and listening") {
    BookHomePreview(reading: ["coast"])
  }

  #Preview("Books — Home, three books in progress") {
    BookHomePreview(reading: ["coast", "fieldwork", "signal"])
  }

  #Preview("Books — Home, multiple titles, large type and RTL") {
    BookHomePreview(reading: ["fieldwork", "coast"])
      .environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }

  private struct BookHomePreview: View {
    let reading: [String]
    @State private var space = MediaSpace(section: .books, service: FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true))
    var body: some View {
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
        guard let library = space.selected else { return }
        for id in reading.reversed() {
          let book = LibraryMedia(id: id, title: id, kind: .book, libraryID: library.id)
          space.setLocalPosition(1, for: book, pageCount: 3)
        }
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
  let showLibrary: () -> Void
  let resume: (LibraryMedia) -> Void
  let open: (LibraryMedia) -> Void
  @State private var placesLoaded = false

  var body: some View {
    let requests = space.bookRequests
    let failures = requests.filter {
      if case .failed = space.shelves[$0.shelf]?.phase { return true }
      return false
    }
    let remaining = requests.filter {
      space.progressRequests[$0.shelf]?.request == $0 && space.shelves[$0.shelf]?.phase == .ready
    }
    let page = space.bookHome(in: library)
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      if page.loading.contains(.reader) {
        BookHomeLoading.reader
      } else {
        BookResumePages(items: page.books, space: space, content: reading)
      }
      if page.loading.contains(.audio) {
        BookHomeLoading.audio
      } else {
        BookResumePages(items: page.audiobooks, space: space, content: listening)
      }
      if page.loading.contains(.shelves) {
        BookShelfLoading()
      } else {
        if !failures.isEmpty || space.finishedFailed {
          RetryNotice(message: "Couldn’t refresh all book shelves.") {
            Task {
              await space.loadFinished()
              await space.prepareBooks(failures)
            }
          }.pagePadding()
        }
        if !remaining.isEmpty {
          Button("Load more titles in progress") {
            Task { await space.prepareBooks(remaining) }
          }.font(AppType.control).frame(minHeight: AppSize.target).pagePadding()
        } else if failures.isEmpty, page.isEmpty {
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
    .revealAfterLoading(waiting: page.loading.contains(.reader), populated: !page.books.isEmpty)
    .task {
      await space.loadPlaces(space.access, sync: false)
      if !Task.isCancelled { placesLoaded = true }
      await space.loadFinished()
    }
    .task(id: placesLoaded ? requests : []) {
      guard placesLoaded else { return }
      await space.prepareBooks(requests)
    }
  }

  private func browse(_ query: MediaQuery) {
    space.configure(query, on: .library)
    showLibrary()
  }

  private func reading(_ item: LibraryMedia) -> some View {
    let progress = space.localPlace(for: item)?.bookProgress
    let wanted = space.bookLists.wanted == [item.id]
    return BookReadingCard { tone in
      MediaItemButton(item: item, space: space, source: space.library, open: open, bookProgress: progress) {
        MediaCover(item: item, artwork: artwork, aspect: MediaSection.books.aspect, radius: AppRadius.tile) {
          tone.wrappedValue = $0
        }
      }
    } details: {
      if progress != nil || wanted {
        let label = progress == nil ? BookTab.wanted.rawValue : "Continue reading"
        Button { browse(MediaQuery(library: library, bookTab: progress == nil ? .wanted : .reading)) } label: {
          HStack(spacing: AppSpacing.detail) {
            Text(label).lineLimit(1).minimumScaleFactor(0.85)
            Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).accessibilityHidden(true)
          }.frame(minHeight: AppSize.target, alignment: .center).contentShape(.rect)
        }.buttonStyle(.plain).font(AppType.notice).foregroundStyle(AppColor.supporting)
          .padding(.vertical, -AppSpacing.compact)
          .accessibilityLabel("See all \(label.lowercased())")
          .accessibilityIdentifier(progress == nil ? "media-all-wanted" : "media-all-local")
      } else {
        Text("Up next").font(AppType.notice).foregroundStyle(AppColor.supporting)
      }
      BookReadingTitle(title: item.title)
        .accessibilityAddTraits(.isHeader)
      if !item.authors.isEmpty {
        Text(item.authors.joined(separator: ", ")).font(AppType.primary).lineLimit(1).foregroundStyle(AppColor.supporting)
      }
      if let progress {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          if let fraction = progress.fraction {
            ProgressView(value: fraction).tint(AppColor.tint).accessibilityHidden(true)
          }
          BookPageLabel(progress: progress).font(AppType.secondary).foregroundStyle(AppColor.supporting)
        }
      }
      MediaStartButton(title: progress == nil ? "Read" : "Resume", reading: true, identifier: "book-continue") {
        resume(item)
      }
    }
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

private struct BookResumePages<Content: View>: View {
  let items: [LibraryMedia]
  let space: MediaSpace
  @ViewBuilder let content: (LibraryMedia) -> Content
  @State private var selected: String?

  var body: some View {
    if let first = items.first, let last = items.last {
      let index = items.firstIndex { $0.id == selected } ?? 0
      let nearEnd = items.count - index <= 2
      Group {
        if items.count == 1 {
          content(first)
        } else {
          FeaturePager(items: items, selection: $selected, content: content)
            .accessibilityIdentifier(first.kind == .book ? "book-reading-cards" : "book-listening-cards")
            .overlay(alignment: .bottom) {
              indicators(index: index)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(first.kind == .book ? "Reading" : "Listening")
                .accessibilityValue("\(index + 1) of \(items.count)")
                .accessibilityAdjustableAction { direction in
                  let next = index + (direction == .increment ? 1 : -1)
                  if items.indices.contains(next) { selected = items[next].id }
                }
            }
        }
      }
      .pagePadding()
      .task(id: nearEnd ? last.id : nil) {
        if nearEnd { await space.moreBookProgress(after: last) }
      }
    }
  }

  private func indicators(index: Int) -> some View {
    let start = max(0, min(index - 3, items.count - 7))
    let end = min(items.count, start + 7)
    return HStack(spacing: AppSpacing.detail) {
      ForEach(start..<end, id: \.self) { page in
        let edge = (page == start && start > 0) || (page == end - 1 && end < items.count)
        Capsule().fill(.primary.opacity(page == index ? 0.85 : 0.28))
          .frame(width: page == index ? AppSpacing.group : AppSpacing.detail, height: AppSpacing.detail)
          .scaleEffect(edge ? 0.65 : 1)
      }
    }
    .offset(y: (AppSpacing.block + AppSpacing.detail) / 2)
  }
}

private struct BookReadingCard<Cover: View, Details: View>: View {
  @ViewBuilder let cover: (Binding<ArtworkTone?>) -> Cover
  @ViewBuilder let details: () -> Details
  @State private var tone: ArtworkTone?

  var body: some View {
    MediaHighlightLayout(coverWidth: 124) {
      cover($tone).appShadow(.cover)
    } details: {
      VStack(alignment: .leading, spacing: AppSpacing.detail, content: details)
    }
    .background { ArtworkToneGradient(tone: tone).background(AppColor.panel) }
    .clipShape(.rect(cornerRadius: AppRadius.feature))
  }
}

private struct BookReadingTitle: View {
  @Environment(\.dynamicTypeSize) private var type
  let title: String?

  var body: some View {
    Text(title ?? (type.isAccessibilitySize ? "Featured\nbook" : "Featured book"))
      .font(AppType.identity).lineLimit(2, reservesSpace: type.isAccessibilitySize)
  }
}

private struct BookAudioLabel: View {
  static let side = AppSize.thumbnail
  let title: String
  let subtitle: String

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(title).font(AppType.section).lineLimit(1)
      Label(subtitle, systemImage: "headphones").font(AppType.notice).foregroundStyle(AppColor.supporting)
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
    BookReadingCard { _ in
      Skeleton(radius: AppRadius.tile).aspectRatio(MediaSection.books.aspect, contentMode: .fit)
    } details: {
      Text("Continue reading").font(AppType.notice)
      BookReadingTitle(title: nil)
      Text("Author").font(AppType.primary)
      MediaStartButton(title: "Read", reading: true) {}
        .hidden().overlay { Capsule().fill(AppColor.placeholder) }
    }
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
