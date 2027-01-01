import SwiftUI
import UIKit

struct PageBarBottom: PreferenceKey {
  static var defaultValue: Anchor<CGPoint>? { nil }

  static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
    value = nextValue() ?? value
  }
}

extension View {
  func pageHeader(_ style: PageNavigation = .scrolling) -> some View {
    navigationBarTitleDisplayMode(.inline).modifier(style)
  }

  func pageControlLabel() -> some View {
    padding(.horizontal, AppSpacing.group)
      .frame(minHeight: AppSize.target)
      .controlGlass(in: .capsule)
  }

  @ViewBuilder func pageBar<Bar: View>(_ edge: VerticalEdge, @ViewBuilder content: () -> Bar) -> some View {
    if edge == .top {
      safeAreaBar(edge: .top, spacing: 0) {
        VStack(spacing: 0, content: content)
          .frame(maxWidth: .infinity)
          .padding(.bottom, AppSpacing.compact)
          .contentShape(.rect)
          .anchorPreference(key: PageBarBottom.self, value: .bottom) { $0 }
      }
    } else {
      safeAreaBar(edge: .bottom, spacing: 0) { content() }
    }
  }

  func pageMargins(_ margins: EdgeInsets) -> some View {
    contentMargins(.top, margins.top).contentMargins(.bottom, margins.bottom)
  }

  func pageScrollEdges() -> some View {
    scrollEdgeEffectStyle(.soft, for: .vertical)
  }

  func fittedDrawer() -> some View {
    FittedDrawer { height in self.measuringDrawerRoot(height) }
  }

  fileprivate func measuringDrawerRoot(_ height: Binding<CGFloat?>) -> some View {
    onScrollGeometryChange(for: CGFloat.self) { scroll in
      guard scroll.contentSize.height > 0 else { return 0 }
      return (scroll.contentSize.height + scroll.contentInsets.top).rounded(.up)
    } action: { _, measured in
      if measured > 0, measured != height.wrappedValue { height.wrappedValue = measured }
    }
  }
}

private struct FittedDrawer<Content: View>: View {
  @ViewBuilder let content: (Binding<CGFloat?>) -> Content
  @Environment(\.horizontalSizeClass) private var width
  @State private var height: CGFloat?
  @State private var expanded = false

  var body: some View {
    let fitted = height.map { PresentationDetent.height($0) } ?? .large
    let selection = Binding<PresentationDetent>(
      get: { expanded ? .large : fitted },
      set: { if fitted != .large { expanded = $0 == .large } })
    content($height)
      .frame(idealHeight: height)
      .presentationSizing(.automatic.fitted(horizontal: false, vertical: width == .regular && height != nil))
      .presentationDetents([fitted, .large], selection: selection)
      .presentationDragIndicator(.visible)
  }
}

enum PageDrawerSizing {
  case automatic, fitted
}

struct PageDrawer<Content: View>: View {
  var sizing: PageDrawerSizing = .automatic
  @ViewBuilder let content: Content

  var body: some View {
    switch sizing {
    case .automatic:
      NavigationStack { content.pageScrollEdges() }
        .presentationDragIndicator(.visible)
    case .fitted:
      FittedDrawer { height in
        NavigationStack { content.pageScrollEdges().measuringDrawerRoot(height) }
      }
    }
  }
}

extension UIScrollView {
  func applyPageScrollEdges() {
    topEdgeEffect.style = .soft
    bottomEdgeEffect.style = .soft
  }
}

enum PageNavigation: ViewModifier {
  case scrolling, immersive

  func body(content: Content) -> some View {
    switch self {
    case .scrolling:
      content.toolbarBackgroundVisibility(.automatic, for: .navigationBar)
        .scrollEdgeEffectStyle(.soft, for: .top)
    case .immersive:
      content.toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    }
  }
}

extension EnvironmentValues {
  @Entry var pageFooterTop: CGFloat? = nil
}

private struct PageLayout: Equatable {
  let size: CGSize
  let margins: EdgeInsets
  let readableHeight: CGFloat

  init(_ frame: CGRect, in canvas: CGRect, above footer: CGFloat? = nil) {
    let bottom = min(frame.maxY, footer ?? frame.maxY)
    size = CGSize(width: frame.width, height: canvas.height)
    margins = EdgeInsets(
      top: max(0, frame.minY - canvas.minY), leading: 0,
      bottom: max(0, canvas.maxY - bottom), trailing: 0)
    readableHeight = max(0, bottom - frame.minY)
  }
}

struct BrowseRefreshScroll<Content: View>: View {
  let refresh: (@MainActor @Sendable () async -> Void)?
  @ViewBuilder let content: Content
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.selectionHapticsEnabled) private var haptics
  @State private var pull = ShelfPull.idle

  private var refreshing: Bool { pull == .refreshing }
  private let space: CGFloat = 60

  private func distance(_ geometry: ScrollGeometry) -> ShelfPull.Distance {
    .page(offset: geometry.contentOffset.y, topInset: geometry.contentInsets.top)
  }

  var body: some View {
    ScrollView {
      content
        .overlay(alignment: .top) {
          if pull == .pulling || pull == .armed || refreshing {
            Group {
              if refreshing {
                ProgressView().accessibilityLabel("Refreshing")
              } else {
                Image(systemName: "arrow.clockwise").font(AppType.section)
                  .foregroundStyle(AppColor.supporting)
                  .rotationEffect(.degrees(pull == .armed || reduceMotion ? 0 : -75))
                  .opacity(pull == .armed ? 1 : 0.5)
                  .animation(reduceMotion ? nil : AppMotion.feedback, value: pull)
                  .accessibilityHidden(true)
              }
            }
            .frame(height: space).offset(y: -space).allowsHitTesting(false)
          }
        }
        .animation(reduceMotion ? nil : AppMotion.reveal) { view in
          view.padding(.top, refreshing ? space : 0)
        }
    }
    .scrollBounceBehavior(.always, axes: .vertical)
    .onScrollPhaseChange { old, new, change in
      guard refresh != nil else { return }
      if new == .interacting {
        pull.begin()
        pull.drag(distance(change.geometry))
      } else if old == .interacting {
        pull.drag(distance(change.geometry))
        pull.release()
        pull.settle()
      }
    }
    .onScrollGeometryChange(for: ShelfPull.Distance.self, of: distance) { _, value in
      pull.drag(value)
    }
    .sensoryFeedback(.selection, trigger: pull) { old, next in
      haptics && next == .armed && old != .armed
    }
    .accessibilityActions {
      if refresh != nil, !refreshing {
        Button("Refresh") { pull = .refreshing }
      }
    }
    .task(id: refreshing) {
      guard refreshing else { return }
      await refresh?()
      if !Task.isCancelled { pull = .idle }
    }
    .onDisappear { pull = .idle }
  }
}

struct BrowseScrollViewport<Content: View>: View {
  var canvas: CGRect?
  @ViewBuilder let content: (EdgeInsets, CGFloat) -> Content
  @Environment(\.pageFooterTop) private var footerTop

  var body: some View {
    GeometryReader { viewport in
      let frame = viewport.frame(in: .global)
      let layout = PageLayout(frame, in: canvas ?? frame, above: footerTop)
      content(layout.margins, layout.readableHeight)
        .pageScrollEdges()
        .frame(width: layout.size.width, height: layout.size.height)
        .offset(y: -layout.margins.top)
    }
  }
}

struct PagedViewport<Content: View, Footer: View>: View {
  let hidden: Bool
  @ViewBuilder let content: (EdgeInsets) -> Content
  @ViewBuilder let footer: () -> Footer
  @State private var lastVisible: PageLayout?

  var body: some View {
    GeometryReader { slot in
      GeometryReader { canvas in
        let current = PageLayout(slot.frame(in: .global), in: canvas.frame(in: .global))
        let layout = displayed(current)
        content(layout.margins)
          .frame(width: layout.size.width, height: layout.size.height)
          .onChange(of: current, initial: true) { if !hidden { lastVisible = current } }
      }
      .ignoresSafeArea(.container, edges: .vertical)
    }
    .pageBar(.bottom) { if !hidden { footer() } }
    .scrollEdgeEffectHidden(true, for: .vertical)
    .toolbarVisibility(hidden ? .hidden : .visible, for: .navigationBar)
    .statusBarHidden(hidden)
  }

  private func displayed(_ current: PageLayout) -> PageLayout {
    guard hidden, let lastVisible, lastVisible.size == current.size else { return current }
    return lastVisible
  }
}
