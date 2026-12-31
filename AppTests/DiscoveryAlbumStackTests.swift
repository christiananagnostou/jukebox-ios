import SwiftUI
import XCTest
@testable import Jukebox

final class DiscoveryAlbumStackTests: XCTestCase {
  @MainActor private func pair(_ artist: String, _ next: String, title: String = "Tide") -> AlbumFeature {
    func album(_ title: String, _ artist: String) -> MusicItem {
      MusicItem(
        id: title, title: title, artist: artist, album: title, duration: 200,
        number: 0, kind: "MusicAlbum", imageID: nil, imageTag: nil)
    }
    return .pair(album(title, artist), album("The quiet hours", next), title: "Focus")
  }

  @MainActor private func render(
    _ feature: AlbumFeature?, type: DynamicTypeSize = .large, narrowRTL: Bool = false
  ) throws -> UIImage {
    let stack = DiscoveryAlbumStack(feature: feature) { item in
      if let item {
        CoverArt(data: nil, demo: true, fallbackTitle: item.title, cornerRadius: AppRadius.artwork)
      } else {
        Skeleton(radius: AppRadius.artwork)
      }
    }
    .frame(width: narrowRTL ? 288 : 370)
    .background(AppColor.canvas)
    .environment(\.colorScheme, .dark)
    .environment(\.dynamicTypeSize, type)
    .environment(\.layoutDirection, narrowRTL ? .rightToLeft : .leftToRight)
    let renderer = ImageRenderer(content: stack)
    renderer.scale = 3
    return try XCTUnwrap(renderer.uiImage)
  }

  @MainActor func testBothArtistsAppearWithoutChangingTheReservedHeight() throws {
    let credited = try render(pair("Mira Sol", "North Window"))
    XCTAssertEqual(credited.size, CGSize(width: 370, height: 112))
    XCTAssertEqual(try render(nil).size, credited.size)
    for partial in [pair("", "North Window"), pair("Mira Sol", "")] {
      let image = try render(partial)
      XCTAssertEqual(image.size, credited.size)
      XCTAssertNotEqual(image.pngData(), credited.pngData())
    }
    #if !JUKEBOX_CI
      let attachment = XCTAttachment(image: credited)
      attachment.name = "pair-order"
      attachment.lifetime = .keepAlways
      add(attachment)
    #endif
    let longTitle = "A field guide to distant weather"
    for type in [DynamicTypeSize.large, .xxLarge, .accessibility2] {
      let baseline = try render(pair("", "North Window", title: longTitle), type: type, narrowRTL: true)
      let fallback = try render(
        pair("Mira Sol and the Satellites", "North Window", title: longTitle), type: type, narrowRTL: true)
      XCTAssertEqual(baseline.size, fallback.size)
      XCTAssertEqual(try render(nil, type: type, narrowRTL: true).size, fallback.size)
      if type > .large { XCTAssertGreaterThan(fallback.size.height, credited.size.height) }
      XCTAssertNotEqual(fallback.pngData(), baseline.pngData())
    }
  }

  @MainActor func testBothCoversAlignInPlaybackOrderWithAnEightPointGap() throws {
    let pair = AlbumFeature.pair(CatalogFixtures.album(0), CatalogFixtures.album(1), title: "Focus")
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      let stack = DiscoveryAlbumStack(feature: pair) { album in
        album?.id == pair.albums.first?.id ? Color.red : Color.blue
      }.frame(width: 288).environment(\.layoutDirection, direction).environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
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
      func redMinusBlue(_ leading: Int, _ y: Int) -> Int {
        let i = offset(leading, y)
        return Int(bytes[i]) - Int(bytes[i + 2])
      }
      let ys = 0..<image.height
      XCTAssertEqual(ys.filter { redMinusBlue(60, $0) > 100 }, Array(8..<52))
      XCTAssertEqual(ys.filter { redMinusBlue(60, $0) < -100 }, Array(60..<104))
      for center in [30, 82] {
        let xs = (0..<image.width).filter { abs(redMinusBlue($0, center)) > 100 }
        XCTAssertEqual(xs, Array(38..<82))
        let numeral = (12..<28).contains { x in
          ((center - 6)...(center + 6)).contains { y in bytes[offset(x, y)] > 100 }
        }
        XCTAssertTrue(numeral, "Each album should have a visible number before its cover")
      }
    }
  }
}
