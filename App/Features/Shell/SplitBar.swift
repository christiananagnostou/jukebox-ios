import SwiftUI
import UIKit

struct ReadingInShell: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

enum BarAnchor: Equatable { case media, libraries(UUID), player }
enum BarChoice: Hashable {
  case collection(MediaMode), library(String), restore, nowPlaying, next, hide
}
typealias BarMenu = PressMenu<BarAnchor, BarChoice>

private struct HomeGlyph: Shape {
  func path(in rect: CGRect) -> Path {
    let left = CGPoint(x: 0, y: 6)
    let peak = CGPoint(x: 10, y: -0.5)
    let right = CGPoint(x: 20, y: 6)
    var path = Path()
    path.move(to: CGPoint(x: 7, y: 20))
    path.addArc(tangent1End: CGPoint(x: 0, y: 20), tangent2End: left, radius: 2.5)
    path.addArc(tangent1End: left, tangent2End: peak, radius: 2.5)
    path.addArc(tangent1End: peak, tangent2End: right, radius: 2.5)
    path.addArc(tangent1End: right, tangent2End: CGPoint(x: 20, y: 20), radius: 2.5)
    path.addArc(tangent1End: CGPoint(x: 20, y: 20), tangent2End: CGPoint(x: 13, y: 20), radius: 2.5)
    path.addLine(to: CGPoint(x: 13, y: 20))
    path.addRelativeArc(center: CGPoint(x: 10, y: 15), radius: 3, startAngle: .zero, delta: .degrees(-180))
    path.closeSubpath()
    return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
      .scaledBy(x: rect.width / 20, y: rect.height / 20))
  }
}

private struct NavigationIcon: View {
  let symbol: String
  var selected = false
  @Environment(\.legibilityWeight) private var weight

  var body: some View {
    if symbol == AppSymbol.home {
      let stroke = weight == .bold ? AppSymbol.navigationStrokeBold : AppSymbol.navigationStroke
      let size = AppSymbol.navigationSize
      if selected {
        HomeGlyph().fill(AppColor.tint)
          .frame(width: size, height: size)
      } else {
        HomeGlyph().stroke(AppColor.foreground, style: StrokeStyle(lineWidth: stroke, lineJoin: .round))
          .frame(width: size - stroke, height: size - stroke)
      }
    } else {
      Image(systemName: symbol)
        .symbolVariant(selected ? .fill : .none)
        .font(weight == .bold ? AppSymbol.navigationBold : AppSymbol.navigation)
        .foregroundStyle(AppColor.foreground)
    }
  }
}

struct MediaPicker: View {
  let mode: MediaMode
  let menu: BarMenu
  let isCurrent: () -> Bool
  let select: (MediaMode) -> Void
  let browser: MusicBrowser?
  let playerIsHidden: () -> Bool
  let restorePlayer: () -> Void
  let diameter: CGFloat
  let clearance: CGFloat
  let size: CGSize
  @AccessibilityFocusState private var focus: BarChoice?
  private var anchor: BarAnchor {
    if case .libraries = menu.active, let browser = libraryBrowser { return .libraries(browser.scope) }
    return .media
  }
  private var presented: Bool { menu.active == anchor }

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      PressMenuPanel(menu: menu, anchor: .media, title: "Choose media",
        size: size, clearance: clearance, edge: .trailing) {
        ForEach(MediaMode.allCases, id: \.self) { choice in
          row(.collection(choice), choice.title, choice.symbol, selected: choice == mode)
            .accessibilityIdentifier("collection-" + choice.title.lowercased())
        }
        if playerIsHidden() {
          Divider().padding(.horizontal, AppSpacing.group)
          row(.restore, "Show player", "play.circle")
        }
      }
      if let browser = libraryBrowser {
        let owner = BarAnchor.libraries(browser.scope)
        PressMenuPanel(menu: menu, anchor: owner, title: "Music libraries",
          size: size, clearance: clearance, edge: .trailing) {
          ForEach(browser.libraries) { library in
            row(.library(library.id), library.title, "folder", in: owner, selected: browser.libraryID == library.id)
          }
        }
      }
      MenuPress(menu: menu, anchor: anchor, perform: choose) {
        menu.show(presented ? nil : .media)
      } label: {
        NavigationIcon(symbol: mode.symbol)
          .frame(width: diameter, height: diameter)
          .background(presented ? AppColor.selected : .clear, in: .circle)
          .contentShape(.circle)
      }
      .controlGlass(in: .circle, interactive: true)
      .accessibilityIdentifier("media-picker")
      .accessibilityLabel("Media type")
      .accessibilityValue(selectedTitle)
      .accessibilityHint(presented ? "Close media menu" : "Show media types, or hold and slide to choose")
      .accessibilityAddTraits(presented ? .isSelected : [])
      .accessibilityAction(.escape, menu.dismiss)
    }
    .onChange(of: menu.active, initial: true) {
      switch menu.active {
      case .media: focus = .collection(mode)
      case .libraries: focus = libraryBrowser?.libraryID.map(BarChoice.library)
      default: focus = nil
      }
    }
    .onChange(of: libraryBrowser?.scope) {
      if case .libraries = menu.active, !presented { menu.dismiss() }
    }
  }

  private func choose(_ action: BarChoice) {
    guard isCurrent(), presented else { return }
    switch (anchor, action) {
    case (.media, .collection(let choice)):
      if choice == .music, let browser = libraryBrowser { menu.show(.libraries(browser.scope)) }
      else { select(choice) }
    case (.libraries(let owner), .library(let id)):
      menu.dismiss()
      libraryBrowser?.selectLibrary(id, from: owner)
    case (.media, .restore) where playerIsHidden():
      menu.dismiss()
      restorePlayer()
    default: break
    }
  }

  private func row(
    _ choice: BarChoice, _ title: String, _ symbol: String, in panel: BarAnchor = .media, selected: Bool = false
  ) -> some View {
    Button { choose(choice) } label: {
      PressMenuLabel(menu: menu, anchor: panel, choice: choice, title: title, symbol: symbol, selected: selected)
    }
    .accessibilityLabel(choice == .collection(.music) && libraryBrowser != nil ? "Music library" : title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityFocused($focus, equals: choice)
  }

  private var libraryBrowser: MusicBrowser? {
    guard mode == .music, let browser, browser.metadataIsCurrent, browser.libraries.count > 1 else { return nil }
    return browser
  }

  private var selectedTitle: String {
    guard let browser = libraryBrowser else { return mode.title }
    return browser.libraries.first { $0.id == browser.libraryID }?.title ?? mode.title
  }

}

struct PlayerLift {
  static let travel = AppBar.height + AppBar.spacing
  let collapse: CGFloat
  private let position: CGFloat

  init(compact: Bool, drag: CGFloat) {
    position = (compact ? Self.travel : 0) + drag
    collapse = min(1, max(0, position / Self.travel))
  }

  var translation: CGFloat { min(Self.travel, max(0, position)) }

  static func limit(compact: Bool) -> CGFloat {
    compact ? AppBar.bottomInset + AppBar.inset : AppBar.height * 0.4
  }

  var resistance: CGFloat {
    let excess = position - translation
    guard excess != 0 else { return 0 }
    let limit = Self.limit(compact: excess > 0)
    return excess / (1 + abs(excess) / limit)
  }

  var span: CGFloat { 1 - collapse }
  var bottom: CGFloat { Self.travel * span }
  var detailOpacity: CGFloat { min(1, max(0, (span - 0.5) * 4)) }
}

private struct PlayerEdgeOffset: ViewModifier {
  @Binding var offset: CGFloat

  func body(content: Content) -> some View {
    content.offset(y: offset)
  }
}

struct PlayerLiftReader<Content: View>: View {
  let compact: Bool
  @Binding var drag: CGFloat
  @ViewBuilder let content: (PlayerLift) -> Content

  var body: some View {
    content(PlayerLift(compact: compact, drag: drag))
  }
}

extension MediaTab {
  var symbol: String {
    switch self {
    case .home: AppSymbol.home
    case .search: AppSymbol.search
    case .library: AppSymbol.library
    }
  }

  var title: String {
    switch self {
    case .home: "Home"
    case .search: "Search"
    case .library: "Library"
    }
  }
}

private struct BrowseTabs: View {
  let selection: MediaTab
  let select: (MediaTab) -> Void
  @Namespace private var indicator
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    HStack(spacing: 0) {
      ForEach([MediaTab.home, .search, .library], id: \.self) { tab in
        Button { select(tab) } label: {
          NavigationIcon(symbol: tab.symbol, selected: selection == tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
              if selection == tab {
                Capsule().fill(AppColor.selected)
                  .matchedGeometryEffect(id: "selection", in: indicator)
              }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selection == tab ? .isSelected : [])
      }
    }
    .padding(AppSpacing.detail)
    .controlGlass(in: .capsule)
    .animation(reduced ? nil : AppMotion.tab, value: selection)
    .accessibilityElement(children: .contain)
    .contentShape(.accessibility, Capsule())
    .accessibilityAddTraits(.isTabBar)
    .accessibilityIdentifier("browse-tabs")
  }
}

struct SplitBarLayout {
  let width: CGFloat

  var diameter: CGFloat { min(AppBar.height, max(AppBar.minDiameter, (width - AppBar.cornerThreshold) * AppBar.cornerScale)) }
  var gap: CGFloat { AppBar.spacing }
  var corner: CGFloat { diameter + gap }
  var available: CGFloat {
    let inset = min(AppBar.spacing, max(0, (width - corner - gap - 2 * AppSize.target - AppBar.minTabs) / 2))
    return max(0, min(AppBar.maxWidth, width - 2 * inset))
  }
}

struct SplitBar: View {
  let layout: SplitBarLayout
  let tab: MediaTab
  let player: MiniPlayer?
  let selectTab: (MediaTab) -> Void
  var playerHidden = false
  @Namespace private var coverSpace
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var drag: CGFloat = 0
  @State private var edgeOffset: CGFloat = 0
  @ScaledMetric(relativeTo: .body) private var textHeight = AppBar.textHeight

  var body: some View {
    let available = layout.available
    let gap = layout.gap
    let corner = layout.corner
    let cell = min(AppBar.dockWidth, max(2 * AppSize.target, available - corner - gap - AppBar.minTabs))
    let docked = !playerHidden && player?.compact == true
    let following = playerHidden ? nil : player?.following(
      $drag, edgeOffset: $edgeOffset, width: available, cell: cell, coverSpace: reduced ? nil : coverSpace)
    let tabs = BrowseTabs(selection: tab, select: selectTab)
    PlayerLiftReader(compact: docked, drag: $drag) { lift in
      let playerWidth = cell + (available - cell) * lift.span
      let tabInset = (cell + gap) * lift.collapse
      let tabWidth = available - corner - tabInset
      ZStack(alignment: .bottomLeading) {
        if let following {
          following
            .frame(width: playerWidth)
            .frame(height: docked ? AppBar.height : 2 * AppBar.inset + max(AppSize.target, textHeight), alignment: .bottom)
            .padding(.bottom, docked ? 0 : PlayerLift.travel)
            .offset(y: (docked ? 0 : PlayerLift.travel) - lift.bottom)
            .modifier(PlayerEdgeOffset(offset: $edgeOffset))
            .transition(.opacity)
        } else if let player, !reduced {
          MiniCover(store: player.store).equatable().clipShape(.circle)
            .matchedGeometryEffect(id: "mini-cover", in: coverSpace)
            .frame(width: AppBar.artworkDestination, height: AppBar.artworkDestination)
            .frame(width: layout.diameter, height: layout.diameter)
            .frame(width: available, alignment: .trailing)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
        tabs
          .frame(width: tabWidth, height: AppBar.height)
          .padding(.leading, tabInset)
          .padding(.trailing, corner)
      }
    }
    .frame(width: available)
    .animation(reduced ? AppMotion.reduced : AppMotion.tuck, value: playerHidden)
    .padding(.bottom, AppBar.bottomInset)
  }
}

#if DEBUG
  extension SplitBar {
    init(preview store: PlayerStore, layout: SplitBarLayout, collapse: CGFloat) {
      self.init(layout: layout, tab: .home,
        player: MiniPlayer(store: store, compact: .constant(false), hide: {}), selectTab: { _ in })
      let lift = PlayerLift(compact: false, drag: PlayerLift.travel * collapse)
      _drag = State(initialValue: lift.translation)
      _edgeOffset = State(initialValue: lift.resistance)
    }
  }
#endif
