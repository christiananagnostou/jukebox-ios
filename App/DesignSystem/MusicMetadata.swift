import SwiftUI

struct MusicFact: Identifiable {
  let title: String
  let value: String
  var id: String { title }
}
struct MusicMetadataContent: View {
  let details: MusicDetails?
  var kind = "MusicAlbum"
  var facts: [MusicFact] = []
  var isCurrent: () -> Bool = { true }
  @State private var expandedAbout = false
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.openURL) private var openURL
  private var fields: [MusicFact] {
    var result = facts
    if let year = details?.releaseYear(for: kind) {
      result.insert(MusicFact(title: "Release year", value: String(year)), at: 0)
    }
    return result
  }
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.section) {
      if !fields.isEmpty {
        LazyVGrid(
          columns: Array(
            repeating: GridItem(.flexible(), alignment: .topLeading),
            count: typeSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: AppSpacing.group
        ) {
          ForEach(fields) { fact in
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              Text(fact.title).font(AppType.secondary).foregroundStyle(AppColor.supporting)
              Text(fact.value).font(AppType.primary).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      if let overview = details?.overview {
        let collapsible = overview.count > 240
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          sectionTitle("About")
          Text(overview).font(AppType.primary).lineSpacing(3)
            .lineLimit(collapsible && !expandedAbout ? 5 : nil)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled).accessibilityIdentifier("music-overview")
          if collapsible {
            Button(expandedAbout ? "Show less" : "Read more") { expandedAbout.toggle() }
              .font(AppType.control).frame(minHeight: AppSize.target)
              .buttonStyle(MusicButtonStyle())
          }
        }
      }
      if let genres = details?.genres, !genres.isEmpty {
        textSection("Genres", value: genres.map(\.genreTitle).joined(separator: ", "))
      }
      if let labels = details?.labels, !labels.isEmpty {
        textSection(labels.count == 1 ? "Label" : "Labels", value: labels.joined(separator: ", "))
      }
      if let credits = details?.credits, !credits.isEmpty {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          sectionTitle("Credits")
          ForEach(uniqueCredits(credits), id: \.self) { credit in
            HStack(alignment: .firstTextBaseline, spacing: AppSpacing.group) {
              Text(credit.name).font(AppType.primary).frame(
                maxWidth: .infinity, alignment: .leading)
              Text(credit.role).font(AppType.secondary).foregroundStyle(AppColor.supporting)
            }.textSelection(.enabled)
          }
        }
      }
      if let links = details?.links, !links.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          sectionTitle("Links")
          ForEach(links) { link in
            Button {
              guard isCurrent() else { return }
              openURL(link.url)
            } label: {
              HStack {
                Text(link.title).font(AppType.primary)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").font(AppType.support)
              }.frame(minHeight: AppSize.target).contentShape(.rect)
            }.buttonStyle(MusicButtonStyle()).accessibilityHint("Opens a public website")
          }
        }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func uniqueCredits(_ credits: [MusicRoleCredit]) -> [MusicRoleCredit] {
    var seen = Set<MusicRoleCredit>()
    return credits.filter { seen.insert($0).inserted }
  }
  private func sectionTitle(_ title: String) -> some View {
    Text(title).font(AppType.control).foregroundStyle(AppColor.supporting)
  }
  private func textSection(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      sectionTitle(title)
      Text(value).font(AppType.primary).textSelection(.enabled)
    }
  }
}
struct MusicDetailsDisclosure: View {
  let title: String
  let details: MusicDetails?
  var kind = "MusicAlbum"
  var facts: [MusicFact] = []
  var isCurrent: () -> Bool = { true }
  var body: some View {
    if !facts.isEmpty || details?.hasContent(for: kind) == true {
      DisclosureGroup {
        MusicMetadataContent(details: details, kind: kind, facts: facts, isCurrent: isCurrent)
      } label: {
        Text(title).font(AppType.control)
      }.disclosureGroupStyle(MusicDisclosureStyle())
    }
  }
}
struct MusicInformationSheet<Content: View>: View {
  let title: String
  let closeID: String
  var sizing: PageDrawerSizing = .automatic
  @ViewBuilder let content: Content
  var body: some View {
    PageDrawer(sizing: sizing) {
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.section) { content }
          .pagePadding().padding(.vertical, AppSpacing.section).frame(
            maxWidth: 700, alignment: .leading
          )
          .frame(maxWidth: .infinity)
      }
      .themeCanvas().navigationTitle(title).pageHeader()
      .toolbar {
        PageIconItem(placement: .cancellationAction) {
          MusicSheetClose(
            title: "Close " + title.lowercased(), symbol: AppSymbol.close, identifier: closeID)
        }
      }
    }
  }
}
private struct MusicDisclosureStyle: DisclosureGroupStyle {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func makeBody(configuration: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        withAnimation(reduceMotion ? nil : AppMotion.feedback) {
          configuration.isExpanded.toggle()
        }
      } label: {
        HStack {
          configuration.label
          Spacer(minLength: 12)
          Image(systemName: configuration.isExpanded ? "chevron.up" : "chevron.down")
            .font(AppType.support).foregroundStyle(AppColor.supporting)
        }.foregroundStyle(AppColor.foreground).frame(minHeight: AppSize.target).contentShape(.rect)
      }.buttonStyle(MusicButtonStyle()).accessibilityValue(
        configuration.isExpanded ? "Expanded" : "Collapsed")
      if configuration.isExpanded { configuration.content.padding(.top, AppSpacing.detail).padding(.bottom, AppSpacing.group) }
    }
  }
}

func musicTechnicalFacts(_ value: MusicTechnicalInfo) -> [MusicFact] {
  [
    value.codec.map { MusicFact(title: "Format", value: $0) },
    value.sampleRate.map {
      MusicFact(title: "Sample rate", value: String(Double($0) / 1000) + " kHz")
    },
    value.bitDepth.map { MusicFact(title: "Bit depth", value: "\($0) bit") },
    value.channels.map { MusicFact(title: "Channels", value: String($0)) },
    value.bitRate.map { MusicFact(title: "Bit rate", value: "\($0 / 1000) kbps") },
  ].compactMap { $0 }
}
struct MusicFavoriteAction: View {
  let content: AlbumContent
  let identifier: String
  var fillsWidth = false
  var isCurrent: () -> Bool = { true }
  var body: some View {
    FavoriteButton(selected: content.favoriteValue == true, fillsWidth: fillsWidth) {
      guard isCurrent() else { return }
      content.toggleFavorite()
    }.labelStyle(.iconOnly)
      .buttonStyle(MusicButtonStyle()).disabled(content.favoriteValue == nil)
      .foregroundStyle(content.favoriteValue == true ? AppColor.tint : AppColor.foreground)
      .opacity(content.favoritePending ? 0.6 : 1)
      .accessibilityValue(
        content.favoritePending ? "Saving" : (content.favoriteValue == nil ? "Unavailable" : "")
      )
      .accessibilityIdentifier(identifier)
  }
}
