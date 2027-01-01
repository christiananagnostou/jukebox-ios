import SwiftUI
import XCTest
@testable import Jukebox

final class MediaScrollTests: XCTestCase {
  @MainActor private static func refresh() async {}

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
    header: CGFloat, footer: CGFloat, @ViewBuilder page: @escaping (CGRect) -> Content
  ) async throws {
    let layout = expectation(description: "Scroll view reserves \(header) above, \(footer) below")
    let root = GeometryReader { canvas in
      page(canvas.frame(in: .global))
        .onScrollGeometryChange(for: Bool.self) { scroll in
          abs(scroll.contentInsets.top - header) < 1 && abs(scroll.contentInsets.bottom - footer) < 1
        } action: { _, matched in
          if matched { layout.fulfill() }
        }
        .padding(.top, header).padding(.bottom, 84)
    }
    let host = UIHostingController(rootView: root)
    host.safeAreaRegions = []
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
    let parent = try XCTUnwrap(scene?.keyWindow?.rootViewController)
    host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    parent.addChild(host)
    parent.view.addSubview(host.view)
    host.didMove(toParent: parent)
    defer {
      host.willMove(toParent: nil)
      host.view.removeFromSuperview()
      host.removeFromParent()
    }
    await fulfillment(of: [layout], timeout: 3)
  }
}
