import SwiftUI

private enum LibraryLayoutChoice: Hashable {
  case catalog(CatalogLayout)
  case timeline

  static let formats = CatalogLayout.allCases.map(Self.catalog)

  var title: String {
    switch self {
    case .catalog(.grid): "Grid"
    case .catalog(.list): "List"
    case .timeline: "Timeline"
    }
  }

  var symbol: String {
    switch self {
    case .catalog(.grid): "square.grid.2x2"
    case .catalog(.list): "list.bullet"
    case .timeline: "chart.xyaxis.line"
    }
  }
}

struct LibraryLayoutMenu: View {
  let store: PlayerStore
  let browser: MusicBrowser
  let supportsTimeline: Bool

  var body: some View {
    let current: LibraryLayoutChoice =
      supportsTimeline && browser.libraryPresentation == .timeline ? .timeline : .catalog(store.catalogLayout)
    let choices = LibraryLayoutChoice.formats + (supportsTimeline ? [.timeline] : [])
    LibraryLayoutPicker(selection: current, choices: choices, title: \.title, symbol: \.symbol) { choice in
      switch choice {
      case .catalog(let layout):
        store.setCatalogLayout(layout)
        if supportsTimeline { browser.libraryPresentation = .catalog }
      case .timeline:
        browser.libraryPresentation = .timeline
      }
    }.accessibilityIdentifier("music-layout")
  }
}
