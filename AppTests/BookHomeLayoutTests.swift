import SwiftUI
import XCTest
@testable import Jukebox

final class BookHomeLayoutTests: XCTestCase {
  @MainActor private func render(
    _ content: some View, width: CGFloat, size: DynamicTypeSize, direction: LayoutDirection
  ) throws -> UIImage {
    let view = content.frame(width: width)
      .environment(\.colorScheme, .dark)
      .environment(\.horizontalSizeClass, .compact)
      .environment(\.dynamicTypeSize, size)
      .environment(\.layoutDirection, direction)
      .environment(\.displayScale, 3)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 3
    return try XCTUnwrap(renderer.uiImage)
  }

  @MainActor private func reading(_ image: UIImage?) -> some View {
    BookReadingCard(
      title: "Coastal Atlas", authors: ["Jules Park"], progress: BookProgress(page: 138, pageCount: 324),
      resume: {}
    ) {
      Button {} label: { BookJacket(title: "Coastal Atlas", image: image) }.buttonStyle(.plain)
    }
  }

  @MainActor private var listening: some View {
    BookListeningRow(title: "A field recording", resume: {}) {
      Button {} label: {
        HStack(spacing: AppSpacing.group) {
          Color.red.frame(width: BookAudioLabel.side, height: BookAudioLabel.side)
          BookAudioLabel(title: "A field recording", subtitle: "Chapter 4 · 32 min left")
        }
      }.buttonStyle(.plain)
    }
  }

  @MainActor func testColdAndLoadedReadingAndListeningReserveTheSameSpace() throws {
    let book = VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: "Continue reading", action: {})
      reading(nil).pagePadding()
    }
    let audio = VStack(alignment: .leading, spacing: 0) {
      HomeShelfHeading(title: "Continue listening", action: {})
      listening.pagePadding()
    }
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      for size in [DynamicTypeSize.large, .accessibility2] {
        let width: CGFloat = size.isAccessibilitySize ? 320 : 402
        let coldBook = try render(BookHomeLoading.reader(continuing: true), width: width, size: size, direction: direction)
        let loadedBook = try render(book, width: width, size: size, direction: direction)
        let coldAudio = try render(BookHomeLoading.audio, width: width, size: size, direction: direction)
        let loadedAudio = try render(audio, width: width, size: size, direction: direction)
        if abs(coldBook.size.height - loadedBook.size.height) > 1 / 3 {
          add(XCTAttachment(image: coldBook))
          add(XCTAttachment(image: loadedBook))
        }
        XCTAssertEqual(coldBook.size.height, loadedBook.size.height, accuracy: 1 / 3, "Reading \(size) \(direction)")
        XCTAssertEqual(coldAudio.size.height, loadedAudio.size.height, accuracy: 1 / 3, "Listening \(size) \(direction)")
        if size.isAccessibilitySize {
          XCTAssertGreaterThan(loadedBook.size.height, 189)
          XCTAssertGreaterThan(loadedAudio.size.height, 119)
        } else {
          XCTAssertEqual(loadedBook.size.height, 44 + 145, accuracy: 1 / 3)
          XCTAssertEqual(loadedAudio.size.height, 44 + 75, accuracy: 1 / 3)
        }
      }
    }
  }

  @MainActor private func centerline(_ image: UIImage, direction: LayoutDirection) throws -> [Int] {
    let bitmap = try XCTUnwrap(image.cgImage)
    let context = try XCTUnwrap(CGContext(
      data: nil, width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bytesPerRow: bitmap.width * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(bitmap, in: CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
    let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
    let offset = bitmap.width * (bitmap.height / 2)
    return (0..<Int(image.size.width)).map { point in
      let pixel = point * 3 + 1
      let x = direction == .leftToRight ? pixel : bitmap.width - pixel - 1
      return Int(bytes[(offset + x) * 4])
    }
  }

  @MainActor func testResumeDotsStayAtTheCardEdgeInBothDirections() throws {
    let rows: [(String, [MediaSection], MediaSection?)] = [
      ("Continue watching", MediaSection.allCases, nil),
      ("Continue reading", MediaSection.allCases, .photos),
      ("Continue listening", MediaSection.allCases, .books),
      ("Continue reading", [.movies, .books], .movies),
      ("Continue listening", [.movies, .books], .books),
    ]
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      for size in [DynamicTypeSize.large, .accessibility2] {
        for (title, items, selection) in rows {
          let heading = HomeShelfHeading(title: title, action: {}) {
            HomePageDots(items: items, selection: .constant(selection), label: title)
          }
          let image = try render(heading, width: 320, size: size, direction: direction)
          let pixels = try centerline(image, direction: direction)
          let marks = pixels.suffix(64).split { $0 < 16 }
          let context = "\(title) \(size) \(direction)"
          let active = selection ?? items[0]
          XCTAssertEqual(marks.last?.endIndex, pixels.count - 16, context)
          XCTAssertEqual(marks.map(\.count), items.map { $0 == active ? 17 : 6 }, context)
          for (left, right) in zip(marks, marks.dropFirst()) {
            XCTAssertEqual(right.startIndex - left.endIndex, 6, context)
          }
          if size == .large { XCTAssertEqual(image.size.height, 44, accuracy: 1 / 3, context) }
        }
      }
    }
  }

  @MainActor func testSpineSitsOutsideArtworkAndPlaybackHasASeparateFullWidthTarget() throws {
    let cover = try XCTUnwrap(ImageRenderer(content: Color.red.frame(width: 80, height: 120)).uiImage)
    for direction in [LayoutDirection.leftToRight, .rightToLeft] {
      let card = try render(reading(cover), width: 370, size: .large, direction: direction)
      let pixels = try centerline(card, direction: direction)
      XCTAssertEqual(pixels.count, 370)
      guard pixels.count == 370 else { continue }
      XCTAssertTrue(pixels[16..<96].allSatisfy { $0 > 230 }, "All 80 points of the cover must remain visible")
      XCTAssertTrue(pixels[13..<16].allSatisfy { $0 > 100 && $0 < 230 }, "Three-point external spine")
      XCTAssertLessThan(pixels[12], 80)
      XCTAssertLessThan(pixels[96], 80)
      let row = try render(listening, width: 370, size: .large, direction: direction)
      let audio = try centerline(row, direction: direction)
      XCTAssertEqual(audio.count, 370)
      guard audio.count == 370 else { continue }
      XCTAssertTrue(audio[12..<69].allSatisfy { $0 > 230 })
      let panel = audio[365]
      let control = (310..<370).filter { abs(audio[$0] - panel) > 8 }
      XCTAssertEqual(control.first, 314)
      XCTAssertEqual(control.last, 357)
    }
  }
}
