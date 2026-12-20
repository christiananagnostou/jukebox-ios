import SwiftUI

struct LibraryBrowseControls<Utilities: View>: View {
  let category: MusicCategory
  let artist: Bool
  let showingPlaylists: Bool
  let select: (MusicCategory?) -> Void
  @ViewBuilder let utilities: Utilities
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var choices: [MusicCategory?] {
    artist ? [.albums, .songs] : [.albums, .artists, .songs, nil]
  }

  var body: some View {
    HStack(spacing: 7) {
      LibraryCategoryTabs(
        choices: choices, selection: showingPlaylists ? nil : category, idPrefix: "music-category-",
        title: { $0?.rawValue ?? "Playlists" }, select: select
      ).accessibilityElement(children: .contain).accessibilityLabel("Browse music")
        .accessibilityIdentifier("music-category-tabs")
      LibraryControlGroup { utilities }
    }
    .padding(.horizontal, 12).padding(.vertical, 4)
    .background(reduceTransparency ? MusicUI.canvas : .clear)
    .accessibilityElement(children: .contain).accessibilityIdentifier("music-browse-controls")
  }
}
