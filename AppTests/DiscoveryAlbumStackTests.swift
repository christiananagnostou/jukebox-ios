import SwiftUI
import XCTest
@testable import Jukebox

final class DiscoveryAlbumStackTests: XCTestCase {
  @MainActor private func render(
    artist: String, title: String = "Tide", type: DynamicTypeSize = .large, rtl: Bool = false
  ) throws -> UIImage {
    let album = MusicItem(
      id: "tide", title: title, artist: artist, album: title, duration: 200,
      number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    let stack = DiscoveryAlbumStack(feature: .pair(album, .fixtureAlbum, title: "Focus")) { item in
      CoverArt(data: nil, demo: true, fallbackTitle: item?.title, cornerRadius: AppRadius.tile)
    }
    .frame(width: 320)
    .background(AppColor.canvas)
    .environment(\.colorScheme, .dark)
    .environment(\.dynamicTypeSize, type)
    .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
    let renderer = ImageRenderer(content: stack)
    renderer.scale = 3
    return try XCTUnwrap(renderer.uiImage)
  }

  @MainActor func testArtistsUseOnlySpareWidth() throws {
    let titleOnly = try render(artist: "")
    let credited = try render(artist: "Mira Sol")
    XCTAssertEqual(credited.size, titleOnly.size)
    XCTAssertEqual(credited.size.height, 76)
    XCTAssertNotEqual(credited.pngData(), titleOnly.pngData())
    #if !JUKEBOX_CI
      for (name, image) in [("pair-title-only", titleOnly), ("pair-artist", credited)] {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
      }
    #endif
    let longArtist = try render(artist: String(repeating: "Mira Sol ", count: 10))
    XCTAssertEqual(longArtist.pngData(), titleOnly.pngData())
    let longTitle = "A field guide to distant weather"
    for type in [DynamicTypeSize.large, .accessibility2] {
      let baseline = try render(artist: "", title: longTitle, type: type, rtl: true)
      let fallback = try render(artist: "Mira Sol", title: longTitle, type: type, rtl: true)
      XCTAssertEqual(fallback.pngData(), baseline.pngData())
    }
  }
}
