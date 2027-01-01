import SwiftUI
import XCTest
@testable import Jukebox

final class MediaScrollTests: XCTestCase {
  @MainActor private static func refresh() async {}

  @MainActor func testShortHomeAndResultsUseOneNativeRefreshControl() async throws {
    for page in [MediaTab.home, .library, .search] {
      let finished = expectation(description: "SwiftUI refresh for \(page)")
      let refresh: @MainActor @Sendable () async -> Void = { finished.fulfill() }
      try await checkInsets(header: 116, footer: page == .search ? 0 : 84, inspect: { scroll in
        XCTAssertTrue(scroll.alwaysBounceVertical)
        let control = try XCTUnwrap(scroll.refreshControl)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        await self.fulfillment(of: [finished], timeout: 3)
      }) { canvas in
        if page == .home {
          HomeViewport(canvas: canvas, refresh: refresh) { Color.clear.frame(height: 44) }
        } else {
          MediaScrollView(page: page, refresh: refresh) { Color.clear.frame(height: 44) }
            .environment(\.mediaCanvas, canvas)
        }
      }
    }
  }

  @MainActor func testHomeKeepsTheSameTopEdgeBeforeAndAfterLoading() async throws {
    for loading in [true, false] {
      try await checkInsets(header: 116, footer: 84) { canvas in
        HomeViewport(canvas: canvas, refresh: loading ? nil : Self.refresh) {
          Color.clear.frame(height: 1_200)
        }
      }
    }
  }

  @MainActor func testResultsClearTheSearchHeaderAndLibraryControlRow() async throws {
    for page in [MediaTab.library, .search] {
      try await checkInsets(header: 174, footer: page == .search ? 0 : 84) { canvas in
        MediaScrollView(page: page, refresh: Self.refresh) {
          Color.clear.frame(height: 1_200)
        }
        .environment(\.mediaCanvas, canvas)
      }
    }
  }

  @MainActor private func checkInsets<Content: View>(
    header: CGFloat, footer: CGFloat, inspect: (@MainActor (UIScrollView) async throws -> Void)? = nil,
    @ViewBuilder page: @escaping (CGRect) -> Content
  ) async throws {
    let layout = expectation(description: "Scroll view reserves \(header) above, \(footer) below")
    var waitingForInsets = true
    let root = GeometryReader { canvas in
      page(canvas.frame(in: .global))
        .onScrollGeometryChange(for: Bool.self) { scroll in
          abs(scroll.contentInsets.top - header) < 1 && abs(scroll.contentInsets.bottom - footer) < 1
        } action: { _, matched in
          guard matched, waitingForInsets else { return }
          waitingForInsets = false
          layout.fulfill()
        }
        .padding(.top, header).padding(.bottom, 84)
    }
    let host = UIHostingController(rootView: root)
    host.safeAreaRegions = []
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    let window = UIWindow(windowScene: try XCTUnwrap(scene))
    window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    await fulfillment(of: [layout], timeout: 3)
    if let inspect {
      func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for child in view.subviews {
          if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
      }
      try await inspect(XCTUnwrap(scrollView(in: host.view)))
    }
  }
}
