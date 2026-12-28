import SwiftUI

struct FinishedTimeline: View {
  let space: MediaSpace
  let browser: MediaBrowser
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @Environment(\.calendar) private var calendar

  private struct Row: Identifiable {
    let book: LibraryMedia
    let date: Date?
    let year: Int?
    let startsYear: Bool
    var endsYear = true
    var id: String { book.id }
  }

  private var rows: [Row] {
    var result: [Row] = []
    for book in browser.items {
      let date = space.finishedDate(for: book)
      let year = date.map { calendar.component(.year, from: $0) }
      let startsYear = result.isEmpty || result.last?.year != year
      if !startsYear { result[result.count - 1].endsYear = false }
      result.append(Row(book: book, date: date, year: year, startsYear: startsYear))
    }
    return result
  }

  var body: some View {
    FinishedTimelineStack { dateWidth in
      let action = browser.pageAction
      if case .retryFirst(let message) = action { retry(message) }
      ForEach(rows) { row in
        VStack(alignment: .leading, spacing: 0) {
          if row.startsYear {
            Group {
              if let date = row.date {
                Text(date, format: .dateTime.year())
              } else {
                Text("Date Unknown")
              }
            }
            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("finished-year-" + (row.year.map(String.init) ?? "unknown"))
            .padding(.top, AppSpacing.block)
            .padding(.bottom, AppSpacing.detail)
          }
          bookRow(row, dateWidth: dateWidth)
        }
        .id(row.id)
      }
      if case .loadMore(let next) = action {
        MediaNextPage(browser: browser, offset: next)
      }
      if case .retryMore(let message) = action { retry(message) }
    }
  }

  private func retry(_ message: String) -> some View {
    RetryNotice(message: message) { Task { await browser.retry() } }
  }

  private func activityDate(_ date: Date) -> some View {
    Text(date, format: .dateTime.month(.abbreviated).day())
      .font(AppType.notice).foregroundStyle(AppColor.supporting)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func bookRow(_ row: Row, dateWidth: CGFloat?) -> some View {
    let book = row.book
    return MediaItemButton(item: book, space: space, source: browser, open: open) {
      HStack(spacing: AppSpacing.group) {
        if let date = row.date {
          if let dateWidth {
            activityDate(date).multilineTextAlignment(.trailing)
              .frame(width: dateWidth, alignment: .trailing)
          }
          Circle().fill(AppColor.supporting).frame(width: 8, height: 8)
            .accessibilityHidden(true)
        }
        MediaTile(item: book, space: space, layout: .wall, artwork: artwork)
          .dynamicTypeSize(...DynamicTypeSize.large)
          .frame(width: 64)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          if let date = row.date, dateWidth == nil { activityDate(date) }
          Text(book.title).font(AppType.section)
          if !book.authors.isEmpty {
            Text(book.authors.joined(separator: ", ")).font(AppType.primary).foregroundStyle(AppColor.supporting)
          }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, AppSpacing.group)
      .background(alignment: .leading) {
        if row.date != nil {
          VStack(spacing: 0) {
            Rectangle().opacity(row.startsYear ? 0 : 1)
            Color.clear.frame(height: 8)
            Rectangle().opacity(row.endsYear ? 0 : 1)
          }
          .foregroundStyle(.quaternary)
          .frame(width: 1).frame(width: 8)
          .padding(.leading, dateWidth.map { $0 + AppSpacing.group } ?? 0)
          .accessibilityHidden(true)
        }
      }
    }
  }
}

private struct FinishedTimelineStack<Content: View>: View {
  @ViewBuilder let content: (CGFloat?) -> Content
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .footnote) private var dateWidth: CGFloat = 54
  @State private var narrow = false

  var body: some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      content(narrow || type > .xLarge ? nil : dateWidth)
    }
    .scrollTargetLayout()
    .onGeometryChange(for: Bool.self) { $0.size.width < 330 } action: { narrow = $0 }
    .frame(maxWidth: 660)
    .pagePadding()
  }
}

struct FinishedTimelinePlaceholder: View {
  var body: some View {
    FinishedTimelineStack { dateWidth in
      Text("2026").font(.title2.bold()).redacted(reason: .placeholder)
        .padding(.top, AppSpacing.block).padding(.bottom, AppSpacing.detail)
      ForEach(0..<4, id: \.self) { _ in
        HStack(spacing: AppSpacing.group) {
          if let dateWidth { Skeleton().frame(width: dateWidth, height: 12) }
          Skeleton().frame(width: 8, height: 8)
          Skeleton(radius: AppRadius.thumbnail).aspectRatio(MediaSection.books.aspect, contentMode: .fit)
            .frame(width: 64)
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            if dateWidth == nil { Text("Jun 18").font(AppType.notice) }
            Text("On distant shores").font(AppType.section)
            Text("A. Rowan").font(AppType.primary)
          }.redacted(reason: .placeholder)
        }.padding(.vertical, AppSpacing.group)
      }
    }
    .accessibilityElement(children: .ignore).accessibilityLabel("Loading finished books")
  }
}
