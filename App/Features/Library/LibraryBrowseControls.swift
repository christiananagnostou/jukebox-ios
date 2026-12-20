import SwiftUI

struct LibraryBrowseControls<Utilities: View>: View {
  let category: MusicCategory
  let artist: Bool
  let showingPlaylists: Bool
  let select: (MusicCategory?) -> Void
  @ViewBuilder let utilities: Utilities
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Namespace private var indicator
  @ScaledMetric(relativeTo: .subheadline) private var tabSize = 14.0

  var body: some View {
    HStack(spacing: 7) {
      ViewThatFits(in: .horizontal) {
        tabs.fixedSize(horizontal: true, vertical: false)
        ScrollViewReader { proxy in
          ScrollView(.horizontal) { tabs }
            .scrollIndicators(.hidden)
            .onChange(of: selectedTitle, initial: true) { _, title in
              proxy.scrollTo(title, anchor: .center)
            }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 0) { utilities }
        .buttonStyle(MusicButtonStyle(radius: 22))
        .fixedSize(horizontal: true, vertical: false)
        .modifier(BrowseControlGlass())
    }
    .padding(.horizontal, 12).padding(.vertical, 4)
    .background(reduceTransparency ? MusicUI.canvas : .clear)
    .accessibilityElement(children: .contain).accessibilityIdentifier("music-browse-controls")
  }

  private var selectedTitle: String { showingPlaylists ? "Playlists" : category.rawValue }

  private var tabs: some View {
    HStack(spacing: 4) {
      ForEach(MusicCategory.allCases) { item in
        if !artist || item != .artists { tab(item.rawValue, category: item) }
      }
      if !artist { tab("Playlists", category: nil) }
    }
    .animation(reduceMotion ? nil : AppMotion.feedback, value: selectedTitle)
    .accessibilityElement(children: .contain).accessibilityLabel("Browse music")
    .accessibilityIdentifier("music-category-tabs")
  }

  private func tab(_ title: String, category: MusicCategory?) -> some View {
    let selected = title == selectedTitle
    return Button {
      select(category)
    } label: {
      Text(title)
        .font(.system(size: tabSize, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? .primary : .secondary)
        .fixedSize()
        .padding(.horizontal, 2).padding(.vertical, 7)
        .frame(minWidth: MusicUI.target, minHeight: MusicUI.target)
        .overlay(alignment: .bottom) {
          if selected {
            Capsule().frame(height: 2).padding(.horizontal, 4).padding(.bottom, 3)
              .matchedGeometryEffect(id: "selected", in: indicator)
          }
        }
        .contentShape(.rect)
    }.buttonStyle(MusicButtonStyle(radius: 12))
      .accessibilityAddTraits(selected ? [.isSelected] : [])
      .accessibilityIdentifier("music-category-" + title).id(title)
  }
}
