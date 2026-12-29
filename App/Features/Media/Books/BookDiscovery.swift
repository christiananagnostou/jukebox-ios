import SwiftUI

extension BookTab {
  var emptyTitle: String {
    switch self {
    case .reading: "Nothing in progress"
    case .wanted: "Save a book for later"
    case .bookmarks: "No bookmarks yet"
    case .finished: "No finished books yet"
    case .audio: "No audiobooks"
    case .years: "No years available"
    case .genres: "No genres available"
    case .all: "Library empty"
    }
  }

  var hint: String {
    switch self {
    case .reading: "Start reading or listening to pick up where you left off."
    case .wanted: "Choose Want to read on a book to keep it here."
    case .bookmarks: "Bookmark a page while reading to find it here."
    case .finished: "Choose Mark finished on a book when you’re done."
    case .audio: "Audiobooks from this Jellyfin library appear here."
    case .all, .years, .genres: "Pull down to refresh."
    }
  }
}

struct BookListAction: View {
  let item: LibraryMedia
  let space: MediaSpace
  let list: ReadingList
  var compact = false

  var body: some View {
    let active = space.bookLists.contains(item.id, in: list)
    let action = list == .finished
      ? (active ? "Undo finished" : "Mark finished")
      : (active ? "Remove from Want to read" : "Want to read")
    let title = compact && active ? (list == .finished ? "Finished" : "Want to read") : action
    Button {
      Task { await space.toggleBook(item, in: list) }
    } label: {
      Label(title, systemImage: active ? "checkmark" : list == .wanted ? "plus" : "checkmark.circle")
    }
    .disabled(space.savingBook)
    .accessibilityLabel(action)
    .accessibilityIdentifier("book-list-" + list.rawValue)
    .accessibilityAddTraits(active ? .isSelected : [])
    .selectionHaptic(trigger: active)
  }
}

struct BookCreditLinks: View {
  let space: MediaSpace
  let text: String
  let choose: (BookCredit) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      if let directory = space.bookDirectory {
        ForEach(BookCredit.Role.allCases, id: \.self) { role in
          if let all = directory.groups[role] {
            if text.isEmpty {
              DisclosureGroup(role.rawValue) {
                LazyVStack(spacing: 0) { rows(all) }
              }.font(AppType.section).padding(.vertical, AppSpacing.compact)
            } else {
              let matches = all.lazy.filter { $0.name.localizedStandardContains(text) }.prefix(5)
              if !matches.isEmpty {
                Text(role.rawValue).font(AppType.section).accessibilityAddTraits(.isHeader)
                rows(Array(matches))
              }
            }
          }
        }
      } else if space.directoryFailed {
        RetryNotice(message: "Couldn’t load authors, narrators and series.") {
          Task { await space.loadBookDirectory() }
        }
      } else if text.isEmpty {
        ForEach(BookCredit.Role.allCases, id: \.self) { _ in
          Skeleton().frame(height: AppSize.target)
        }
      }
    }
    .pagePadding()
    .task { await space.loadBookDirectory() }
  }

  private func rows(_ credits: [BookCredit]) -> some View {
    ForEach(credits) { credit in
      Button { choose(credit) } label: {
        HStack {
          Text(credit.name)
          Spacer()
          Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(.secondary)
        }.font(AppType.primary).frame(minHeight: AppSize.target).contentShape(.rect)
      }.buttonStyle(.plain)
    }
  }
}

struct RelatedBooks: View {
  let item: LibraryMedia
  let space: MediaSpace
  let artwork: MediaArtwork
  let browse: (BookCredit) -> Void
  let open: (LibraryMedia) -> Void
  @Environment(\.dynamicTypeSize) private var type
  @State private var feed: MediaBrowser?

  private struct Section: Identifiable {
    let id: BookCredit
    let ids: [String]
  }

  private func sections(_ directory: BookDirectory) -> [Section] {
    var seen = Set([item.id])
    return item.bookCredits.reversed().compactMap { credit in
      let unique = Array(directory.ids(for: credit).lazy.filter { !seen.contains($0) }.prefix(6))
      guard !unique.isEmpty else { return nil }
      seen.formUnion(unique)
      return Section(id: credit, ids: unique)
    }
  }

  var body: some View {
    if let root = space.selected, let directory = space.bookDirectory {
      let groups = sections(directory)
      let ids = Array(groups.flatMap(\.ids).prefix(MediaPage.size))
      let request = MediaQuery(library: root, ids: ids, limit: ids.count)
      VStack(spacing: AppSpacing.section) {
        if let feed, feed.query == request {
          ForEach(groups) { group in
            let rows = group.ids.compactMap { id in feed.items.first { $0.id == id } }
            if !rows.isEmpty {
              VStack(alignment: .leading, spacing: 0) {
                Button { browse(group.id) } label: {
                  ShelfTitle(title: group.id.heading)
                }.buttonStyle(.plain).pagePadding()
                CardShelf(snapsToCards: true) {
                  ForEach(rows) { other in
                    MediaItemButton(item: other, space: space, source: feed, open: open) {
                      MediaTile(item: other, space: space, layout: .grid, artwork: artwork)
                    }.frame(width: MediaSection.books.shelfWidth(type))
                  }
                }
              }
            }
          }
        }
      }.task(id: MediaLoad(request: request, refresh: feed?.refreshToken ?? 0)) {
        guard !ids.isEmpty else { feed = nil; return }
        if let feed, feed.query?.library == root {
          await feed.prepare(request)
        } else {
          let source = space.groupBrowser(for: root)
          feed = source
          await source.prepare(request)
        }
      }
    }
  }
}
