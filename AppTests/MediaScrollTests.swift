import SwiftUI
import XCTest
@testable import Jukebox

final class MediaScrollTests: XCTestCase {
  @MainActor func testRefreshStartsBelowHeaderAndClearsPlayer() async throws {
    let header: CGFloat = 108
    let player: CGFloat = 84
    let layout = expectation(description: "Media scroll reports its header and player margins")
    let root = GeometryReader { canvas in
      MediaScrollView {
        Color.clear.frame(height: 1_200)
      }
      .refreshable {}
      .onScrollGeometryChange(for: EdgeInsets.self) { $0.contentInsets } action: { _, insets in
        if abs(insets.top - header) < 1, abs(insets.bottom - player) < 1 { layout.fulfill() }
      }
      .environment(\.mediaCanvas, canvas.frame(in: .global))
      .padding(.top, header).padding(.bottom, player)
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
