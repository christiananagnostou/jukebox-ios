import SwiftUI

#if DEBUG
  #Preview("Books — Home, cold and ready at large type, RTL") {
    ScrollView {
      BookHomeLoading.reader(continuing: true)
      HomeShelfHeading(title: "Continue reading", action: {})
      BookReadingCard(title: "Coastal Atlas", authors: ["Jules Park"],
        progress: .init(page: 138, pageCount: 324), resume: {}) {
        BookJacket(title: "Coastal Atlas", image: nil)
      }.pagePadding()
    }
    .frame(width: 320)
    .environment(\.dynamicTypeSize, .accessibility2)
    .environment(\.layoutDirection, .rightToLeft)
  }

  #Preview("Books — Home, numbered volumes and reading targets") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
    let space = MediaSpace(section: .books, service: catalog)
    let artwork = MediaArtwork(service: catalog)
    let atlas = LibraryMedia(id: "coast", title: "Coastal Atlas", kind: .book, format: "pdf",
      authors: ["A. Rowan"], series: "Tidewater", volume: 1)
    let next = LibraryMedia(id: "fieldwork", title: "Return to Sea", kind: .book, imageTag: "print",
      format: "epub", authors: ["A. Rowan"], series: "Tidewater", volume: 2)
    VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: "Continue reading")
      BookReadingCard(title: atlas.title, authors: atlas.authors, progress: .init(page: 86, pageCount: 214), resume: {}) {
        MediaItemButton(item: atlas, space: space, source: space.library, open: { _ in }) {
          MediaCover(item: atlas, artwork: artwork, aspect: MediaSection.books.aspect)
        }
      }.pagePadding()
      HomeShelfHeading(title: "Tidewater", subtitle: "Book series · 2 volumes")
      BookSeriesPair(items: [atlas, next], space: space, artwork: artwork, open: { _ in }).pagePadding()
    }.environment(\.bindHomeBooks, true)
  }
#endif

struct BookReadingCard<Cover: View>: View {
  let title: String
  let authors: [String]
  let progress: BookProgress?
  let resume: (() -> Void)?
  @ViewBuilder let cover: () -> Cover
  @Environment(\.dynamicTypeSize) private var type

  private var coverWidth: CGFloat { type.isAccessibilitySize ? 70 : 80 }

  var body: some View {
    ZStack(alignment: .leading) {
      if let resume {
        Button(action: resume) { details }
          .buttonStyle(.plain)
          .accessibilityLabel(progress == nil ? "Read" : "Resume")
          .accessibilityValue([title, progress?.accessibilityValue].compactMap { $0 }.joined(separator: ", "))
          .accessibilityIdentifier("book-continue")
      } else { details }
      cover().frame(width: coverWidth).compositingGroup()
        .appShadow(.subtle).padding(.leading, AppSpacing.block)
    }
    .overlay(alignment: .bottom) {
      if let fraction = progress?.fraction {
        GeometryReader { proxy in
          Capsule().fill(AppColor.tint).frame(width: proxy.size.width * fraction)
        }
        .frame(height: 3)
        .background(AppColor.border, in: .capsule)
        .padding(.horizontal, 11)
        .allowsHitTesting(false)
      }
    }
    .themePanel(radius: AppRadius.feature)
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(AppType.identity)
        .lineLimit(2, reservesSpace: type.isAccessibilitySize)
        .redacted(reason: resume == nil ? .placeholder : [])
      Text(authors.joined(separator: ", ")).font(AppType.primary)
        .lineLimit(1, reservesSpace: true).foregroundStyle(AppColor.supporting)
        .redacted(reason: resume == nil ? .placeholder : [])
        .padding(.top, 5)
      Spacer(minLength: AppSpacing.compact)
      HStack(spacing: AppSpacing.detail) {
        if let progress {
          BookPageLabel(progress: progress).font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        Spacer(minLength: 0)
        let read = HStack(spacing: AppSpacing.detail) {
          Image(systemName: "book").font(AppType.primary)
          Text("Read").font(AppType.primary.weight(.semibold))
        }.foregroundStyle(AppColor.tint).fixedSize()
        if resume == nil {
          read.hidden().overlay { Skeleton().padding(.vertical, AppSpacing.detail) }
        } else {
          read.layoutPriority(1)
        }
      }.frame(minHeight: AppSize.badge)
    }
    .padding(.top, AppSpacing.compact)
    .frame(maxWidth: .infinity, minHeight: 120, idealHeight: type.isAccessibilitySize ? nil : 120, alignment: .topLeading)
    .multilineTextAlignment(.leading)
    .padding(EdgeInsets(top: AppSpacing.group,
      leading: AppSpacing.block + coverWidth + (type.isAccessibilitySize ? 10 : 15), bottom: 13, trailing: 15))
    .contentShape(.rect)
  }
}

struct BookListeningRow<Details: View>: View {
  let title: String
  let resume: (() -> Void)?
  @ViewBuilder let details: () -> Details

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      details()
      if let resume {
        Button(action: resume) {
          Image(systemName: "play.fill").font(AppType.section)
            .frame(width: AppSize.target, height: AppSize.target)
            .background(AppColor.raised, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Resume \(title)")
        .accessibilityIdentifier("book-continue-audio")
      } else {
        Skeleton(radius: AppRadius.pill).frame(width: AppSize.target, height: AppSize.target)
      }
    }
    .padding(.horizontal, AppSpacing.group)
    .padding(.vertical, 9)
    .themePanel(radius: 13)
  }
}

struct BookAudioLabel: View {
  static let side: CGFloat = 57
  let title: String
  let subtitle: String
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(title).font(AppType.section).lineLimit(1)
      Text(subtitle).font(AppType.notice).foregroundStyle(AppColor.supporting)
        .lineLimit(type.isAccessibilitySize ? 2 : 1, reservesSpace: true)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct BookSeriesPair: View {
  let items: [LibraryMedia]
  let space: MediaSpace
  let artwork: MediaArtwork
  let open: (LibraryMedia) -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let vertical = type.isAccessibilitySize
    let layout = vertical
      ? AnyLayout(VStackLayout(spacing: AppSpacing.inset))
      : AnyLayout(HStackLayout(spacing: AppSpacing.inset))
    layout {
      ForEach(items) { item in
        if item.id != items.first?.id {
          Divider().padding(vertical ? .horizontal : .vertical, AppSpacing.group)
        }
        let progress = space.localPlace(for: item)?.bookProgress
        MediaItemButton(item: item, space: space, source: space.library, open: open, bookProgress: progress) {
          HStack(spacing: 10) {
            MediaCover(item: item, artwork: artwork, aspect: MediaSection.books.aspect)
              .frame(width: 47)
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              if let volume = item.volume {
                Text("\(volume) · \(item.id == items.first?.id ? "Reading" : "Next")")
                  .font(AppType.notice).foregroundStyle(AppColor.supporting)
              }
              Text(item.title).font(AppType.control).lineLimit(3)
            }
          }
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
          .padding(.leading, AppSpacing.inset)
        }
        .accessibilityHint(item.id == items.first?.id
          ? "Current volume. Opens book details." : "Next volume. Opens book details.")
      }
    }
    .padding(AppSpacing.inset)
    .themePanel(radius: AppRadius.panel)
  }
}
