import SwiftUI
import XCTest
@testable import Jukebox

final class DiscoveryAlbumStackTests: XCTestCase {
  @MainActor private func render(
    artist: String, title: String = "Tide", queued: Bool = false, type: DynamicTypeSize = .large, rtl: Bool = false
  ) throws -> UIImage {
    let album = MusicItem(
      id: "tide", title: title, artist: artist, album: title, duration: 200,
      number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    let stack = DiscoveryAlbumStack(feature: .pair(album, .fixtureAlbum, title: "Focus"), queued: queued) { item in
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

  @MainActor func testFirstArtistAppearsWithoutChangingTheStackHeight() throws {
    let titleOnly = try render(artist: "")
    let credited = try render(artist: "Mira Sol")
    XCTAssertEqual(credited.size, titleOnly.size)
    XCTAssertEqual(credited.size.height, 88)
    XCTAssertNotEqual(credited.pngData(), titleOnly.pngData())
    let queued = try render(artist: "Mira Sol", queued: true)
    XCTAssertEqual(queued.size, titleOnly.size)
    XCTAssertNotEqual(queued.pngData(), credited.pngData())
    #if !JUKEBOX_CI
      for (name, image) in [("pair-order", credited), ("pair-queued", queued)] {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
      }
    #endif
    let longTitle = "A field guide to distant weather"
    for type in [DynamicTypeSize.large, .accessibility2] {
      let baseline = try render(artist: "", title: longTitle, type: type, rtl: true)
      let fallback = try render(artist: "Mira Sol", title: longTitle, type: type, rtl: true)
      XCTAssertEqual(baseline.size, fallback.size)
      XCTAssertNotEqual(fallback.pngData(), baseline.pngData())
    }
  }

  @MainActor func testFirstCoverOwnsTheOverlap() throws {
    let pair = AlbumFeature.pair(CatalogFixtures.album(0), CatalogFixtures.album(1), title: "Focus")
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      let stack = DiscoveryAlbumStack(feature: pair) { album in
        album?.id == pair.albums.first?.id ? Color.red : Color.blue
      }.frame(width: 320).environment(\.layoutDirection, direction).environment(\.colorScheme, .dark)
      let image = try XCTUnwrap(ImageRenderer(content: stack).cgImage)
      let context = try XCTUnwrap(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: 4 * image.width, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
      func offset(_ leading: Int, _ y: Int) -> Int {
        let x = direction == .leftToRight ? leading : image.width - 1 - leading
        return (y * image.width + x) * 4
      }
      func redMinusBlue(_ y: Int) -> Int {
        let i = offset(42, y)
        return Int(bytes[i]) - Int(bytes[i + 2])
      }
      XCTAssertGreaterThan(redMinusBlue(32), 0)
      XCTAssertGreaterThan(redMinusBlue(50), 0, "The first cover owns the overlap")
      XCTAssertLessThan(redMinusBlue(68), 0)
      let background = bytes[offset(14, 66)]
      XCTAssertGreaterThan(bytes[offset(17, 61)], background)
      XCTAssertGreaterThan(bytes[offset(22, 68)], background)
      XCTAssertLessThan(bytes[offset(22, 64)], bytes[offset(22, 68)])
    }
  }
}
