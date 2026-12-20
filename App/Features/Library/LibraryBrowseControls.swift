import SwiftUI

struct LibraryBrowseControls<Utilities: View>: View {
  let browser: MusicBrowser
  let artist: Bool
  @ViewBuilder let utilities: Utilities
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private enum Choice: Hashable {
    case category(MusicCategory)
    case collection(MusicBrowser.LibraryCollection)

    var title: String {
      switch self {
      case .category(let category): category.rawValue
      case .collection(let collection): collection.rawValue
      }
    }
  }

  private var choices: [Choice] {
    if artist { return [.category(.albums), .category(.songs)] }
    return MusicCategory.allCases.map(Choice.category)
      + MusicBrowser.LibraryCollection.allCases.map(Choice.collection)
  }

  private var selection: Choice {
    browser.libraryCollection.map(Choice.collection) ?? .category(browser.category)
  }

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      LibraryCategoryTabs(
        choices: choices, selection: selection, idPrefix: "music-category-", title: \.title
      ) { choice in
        switch choice {
        case .category(let category): browser.selectCategory(category)
        case .collection(let collection): browser.selectCollection(collection)
        }
      }.accessibilityElement(children: .contain).accessibilityLabel("Browse music")
        .accessibilityIdentifier("music-category-tabs")
      LibraryControlGroup { utilities }
    }
    .pagePadding().padding(.top, AppSpacing.detail)
    .background(reduceTransparency ? AppColor.canvas : .clear)
    .accessibilityElement(children: .contain).accessibilityIdentifier("music-browse-controls")
  }
}
