import SwiftUI
import UIKit

extension View {
  func pageBar<Bar: View>(_ edge: VerticalEdge, @ViewBuilder content: () -> Bar) -> some View {
    safeAreaBar(edge: edge, spacing: 0) {
      if edge == .top {
        VStack(spacing: 0, content: content)
          .frame(maxWidth: .infinity)
          .padding(.bottom, AppSpacing.compact)
          .contentShape(.rect)
          .background { PageFade(edge: .top).ignoresSafeArea(.container, edges: .top) }
      } else {
        content()
      }
    }
  }

  func pageMargins(_ margins: EdgeInsets) -> some View {
    contentMargins(.top, margins.top).contentMargins(.bottom, margins.bottom)
  }

  func pageScrollEdges() -> some View {
    scrollEdgeEffectStyle(.soft, for: .vertical)
  }
}

extension UIScrollView {
  func applyPageScrollEdges() {
    topEdgeEffect.style = .soft
    bottomEdgeEffect.style = .soft
  }
}

enum PageNavigation: ViewModifier {
  case scrolling, opaque

  func body(content: Content) -> some View {
    switch self {
    case .scrolling:
      content.toolbarBackgroundVisibility(.automatic, for: .navigationBar)
    case .opaque:
      content
        .toolbarBackground(AppColor.canvas, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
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
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var lastVisible: PageLayout?

  var body: some View {
    GeometryReader { slot in
      GeometryReader { canvas in
        let current = PageLayout(slot.frame(in: .global), in: canvas.frame(in: .global))
        let layout = displayed(current)
        content(layout.margins)
          .frame(width: layout.size.width, height: layout.size.height)
          .overlay(alignment: .top) { fade(.top, depth: layout.margins.top) }
          .overlay(alignment: .bottom) { fade(.bottom, depth: layout.margins.bottom) }
          .onChange(of: current, initial: true) { if !hidden { lastVisible = current } }
      }
      .ignoresSafeArea(.container, edges: .vertical)
    }
    .pageBar(.bottom) { if !hidden { footer() } }
    .scrollEdgeEffectHidden(true, for: .vertical)
    .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
    .toolbarVisibility(hidden ? .hidden : .visible, for: .navigationBar)
    .statusBarHidden(hidden)
  }

  private func displayed(_ current: PageLayout) -> PageLayout {
    guard hidden, let lastVisible, lastVisible.size == current.size else { return current }
    return lastVisible
  }

  private func fade(_ edge: VerticalEdge, depth: CGFloat) -> some View {
    PageFade(edge: edge)
      .frame(height: depth)
      .opacity(hidden ? 0 : 1)
      .animation(reduced ? nil : AppMotion.feedback, value: hidden)
  }
}

private struct PageFade: View {
  let edge: VerticalEdge
  @Environment(\.accessibilityReduceTransparency) private var solid

  var body: some View {
    Group {
      if solid {
        AppColor.canvas
      } else {
        Rectangle()
          .fill(.regularMaterial)
          .overlay(AppColor.canvas.opacity(0.55))
          .mask {
            VStack(spacing: 0) {
              if edge == .top { Color.black }
              LinearGradient(
                colors: [.black, .black, .black.opacity(0.86), .black.opacity(0.2), .clear],
                startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top
              ).frame(height: 2 * AppSpacing.section)
              if edge == .bottom { Color.black }
            }
          }
          .padding(edge == .top ? .bottom : .top, -AppSpacing.block)
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}
