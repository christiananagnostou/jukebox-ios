import SwiftUI
import XCTest
@testable import Jukebox

final class PhotoHomeLayoutTests: XCTestCase {
  @MainActor private func sample(count: Int) -> PhotoSample {
    let items = (0..<count).map { LibraryMedia(id: "\($0)", title: "Print", kind: .photo, year: 2025) }
    return PhotoSample(items + [LibraryMedia(id: "archive", title: "Earlier", kind: .photo, year: 1998)])
  }

  @MainActor func testEveryCompositionKeepsFullHitTargetsAndThreePointGutters() throws {
    for width in [288, 343, 370, 398, 696] {
      let bounds = CGRect(x: 0, y: 0, width: CGFloat(width), height: 196)
      for count in 1...4 {
        let photos = sample(count: count)
        for day in 0..<4 {
          let collage = try XCTUnwrap(photos.collage(year: nil, day: day))
          let frames = PhotoMosaic.frames(for: collage, in: bounds.size)
          XCTAssertEqual(frames.count, count)
          let coverage = frames.reduce(CGRect.null) { $0.union($1) }
          XCTAssertEqual(coverage.width, bounds.width, accuracy: 0.001)
          XCTAssertEqual(coverage.height, bounds.height, accuracy: 0.001)
          for (index, frame) in frames.enumerated() {
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), AppSize.target)
            XCTAssertTrue(bounds.insetBy(dx: -0.001, dy: -0.001).contains(frame))
            for other in frames.prefix(index) {
              XCTAssertFalse(frame.insetBy(dx: -2.999, dy: -2.999).intersects(other))
            }
          }
        }
      }
    }
    let leading = try XCTUnwrap(sample(count: 4).collage(year: 2025, day: 3))
    let frames = PhotoMosaic.frames(for: leading, in: CGSize(width: 370, height: 196))
    XCTAssertEqual(frames[0].width, 203.84, accuracy: 0.01)
    XCTAssertEqual(frames[1].width, 163.16, accuracy: 0.01)
    XCTAssertEqual(frames[3].minY, 99.5, accuracy: 0.01)
  }

  @MainActor func testTimelineAndPlaceholderReserveIdenticalHeights() throws {
    for size in [DynamicTypeSize.large, .accessibility2] {
      let width: CGFloat = size == .large ? 370 : 288
      let direction: LayoutDirection = size == .large ? .leftToRight : .rightToLeft
      let loading = PhotoShelfLoading(section: .timeline)
        .frame(width: width + 32).environment(\.dynamicTypeSize, size)
        .environment(\.layoutDirection, direction)
      let expected = try XCTUnwrap(ImageRenderer(content: loading).uiImage)
      for count in 1...4 {
        let view = PhotoTimeline(sample: sample(count: count), day: 3) { item, _, _ in
          item.id == "0" ? Color.red : Color.blue
        }.frame(width: width).environment(\.dynamicTypeSize, size)
          .environment(\.layoutDirection, direction)
        let image = try XCTUnwrap(ImageRenderer(content: view).uiImage)
        XCTAssertEqual(image.size.height, expected.size.height, accuracy: 1)
        if size == .large { XCTAssertEqual(image.size.height + AppSpacing.detail, 262, accuracy: 1) }
        #if !JUKEBOX_CI
          if count == 4 {
            let capture = XCTAttachment(image: image)
            capture.name = size == .large ? "photo-year-collage" : "photo-year-collage-large-rtl"
            capture.lifetime = .keepAlways
            add(capture)
          }
        #endif
      }
    }
  }

  @MainActor func testFolderFacesAreQuieterInBothAppearancesOfEveryTheme() {
    var environment = EnvironmentValues()
    func luminance(_ color: Color) -> Double {
      let value = color.resolve(in: environment)
      return 0.2126 * Double(value.linearRed) + 0.7152 * Double(value.linearGreen) + 0.0722 * Double(value.linearBlue)
    }
    for preset in ThemePreset.allCases {
      environment.appTheme = ThemeChoice(preset: preset)
      for scheme in [ColorScheme.dark, .light] {
        environment.colorScheme = scheme
        let canvas = luminance(AppColor.canvas)
        for id in ["trips", "shore", "paper", "scan-coast"] {
          let palette = PhotoFolderTint(id: id, preset: preset, scheme: scheme)
          let previous = palette.panel.mix(with: palette.tone, by: 0.74)
          XCTAssertLessThan(abs(luminance(palette.face) - canvas), abs(luminance(previous) - canvas),
            "\(preset) \(scheme) \(id)")
        }
      }
    }
  }
}
