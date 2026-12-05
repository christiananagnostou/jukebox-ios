import SwiftUI

private enum LibraryLayoutChoice: Hashable {
  case catalog(CatalogLayout)
  case timeline

  static let choices = CatalogLayout.allCases.map(Self.catalog) + [.timeline]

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
  @Bindable var browser: MusicBrowser

  var body: some View {
    let current: LibraryLayoutChoice =
      browser.libraryPresentation == .timeline ? .timeline : .catalog(store.catalogLayout)
    Menu {
      Section("Library view") {
        ForEach(LibraryLayoutChoice.choices, id: \.self) { choice in
          Button {
            switch choice {
            case .catalog(let layout):
              store.setCatalogLayout(layout)
              browser.libraryPresentation = .catalog
            case .timeline:
              browser.libraryPresentation = .timeline
            }
          } label: {
            Label(choice.title, systemImage: choice == current ? "checkmark" : choice.symbol)
          }
        }
      }
      if current == .timeline {
        Section { Toggle("Favorites only", isOn: $browser.timelineFavoritesOnly) }
      }
    } label: {
      MusicUtilityLabel(title: "Library view", symbol: current.symbol)
    }.accessibilityLabel("Library view").accessibilityValue(current.title)
      .accessibilityIdentifier("music-layout")
  }
}

struct CatalogLayoutButton: View {
  let store: PlayerStore
  var library = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    let choice = LibraryLayoutChoice.catalog(store.catalogLayout)
    Button {
      store.toggleCatalogLayout()
    } label: {
      MusicUtilityLabel(title: choice.title, symbol: choice.symbol)
        .contentTransition(library && !reduceMotion ? .symbolEffect(.replace) : .identity)
        .animation(
          library && !reduceMotion ? .easeOut(duration: 0.16) : nil, value: store.catalogLayout)
    }.accessibilityLabel("Layout").accessibilityValue(choice.title)
      .accessibilityHint("Switch between grid and list").accessibilityIdentifier("music-layout")
  }
}
