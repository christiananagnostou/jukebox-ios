import XCTest

@testable import JukeboxCore

final class MusicTimelineLayoutTests: XCTestCase {
  func testOffCenterYearMovesOnlyTheCursorAndArtistEndpointsStayOnTheirYears() {
    let ruler = MusicTimelineRuler(width: 400, spacing: 40)
    for (focus, expected) in [(nil, 200), (6, 120), (10, 280)] as [(Int?, CGFloat)] {
      let marks = ruler.markers(focus: focus, artistSpan: 5...9, offset: 320)
      XCTAssertEqual(marks.cursor, expected)
      XCTAssertEqual(marks.artist, 80...240)
    }
    XCTAssertEqual(ruler.markers(focus: 6, artistSpan: 1...6, offset: 320).artist, 0...120)
    XCTAssertEqual(ruler.markers(focus: 6, artistSpan: 9...19, offset: 320).artist, 240...400)
    XCTAssertEqual(ruler.markers(focus: nil, artistSpan: 8...8, offset: 320).artist, 200...202)
    XCTAssertNil(ruler.markers(focus: 6, artistSpan: 0...1, offset: 320).artist)
    XCTAssertNil(ruler.markers(focus: 6, artistSpan: 14...19, offset: 320).artist)
    XCTAssertNil(ruler.markers(focus: 6, artistSpan: nil, offset: 320).artist)
  }

  func testPinchKeepsFractionalYearUnderMovingFinger() {
    let initial = MusicTimelineRuler(width: 375, spacing: 84)
    let index = 1200.25
    let offset = initial.x(for: index) - 90
    let anchor = initial.index(at: 90, offset: offset)
    XCTAssertEqual(anchor, index, accuracy: 0.00001)
    let zoom = MusicTimelineRuler(width: 375, spacing: MusicTimelinePosition.spacing(84 * 1.5))
    let moved = zoom.x(for: anchor) - 110
    XCTAssertEqual(zoom.x(for: index, offset: moved), 110, accuracy: 0.00001)
    XCTAssertEqual(MusicTimelinePosition.spacing(0), 12)
    XCTAssertEqual(MusicTimelinePosition.spacing(2000), 180)
  }

  func testVisibleYearsExcludeExactOutsideEdgesAndClampToAvailableStops() {
    let ruler = MusicTimelineRuler(width: 400, spacing: 40)
    func range(_ x: CGFloat, _ width: CGFloat, count: Int = 7790) -> Range<Int> {
      ruler.visibleIndices(in: CGRect(x: x, y: 0, width: width, height: 100), count: count)
    }
    XCTAssertTrue(range(0, 180).isEmpty)
    XCTAssertEqual(range(180, 40), 0..<1)
    XCTAssertEqual(range(219, 2), 0..<2)
    XCTAssertEqual(range(220, 80), 1..<3)
    XCTAssertTrue(range(300, 200, count: 3).isEmpty)
    XCTAssertTrue(range(200, 0).isEmpty)
    XCTAssertTrue(range(200, 250, count: 0).isEmpty)
  }

  func testSelectedAlbumSurvivesRepaginationAndSwipesChooseTheFirstAlbumOnTheNewPage() {
    let size = CGSize(width: 375, height: 300)
    let regular = MusicTimelinePageLayout(size: size, count: 13, largeText: false)
    let large = MusicTimelinePageLayout(size: size, count: 13, largeText: true)
    let album = 10
    XCTAssertEqual(regular.page(containing: album), 1)
    XCTAssertEqual(large.page(containing: album), 2)
    for layout in [regular, large] {
      let page = layout.page(containing: album)
      XCTAssertEqual(layout.anchor(on: page, keeping: album), album)
      XCTAssertEqual(layout.anchor(on: page, keeping: nil), layout.albums(on: page).first)
      XCTAssertEqual(layout.anchor(on: 0, keeping: album), 0)
      XCTAssertEqual(layout.anchor(on: layout.pages - 1, keeping: album), 12)
      XCTAssertNil(layout.anchor(on: -1, keeping: album))
      XCTAssertNil(layout.anchor(on: layout.pages, keeping: album))
    }
    let empty = MusicTimelinePageLayout(size: size, count: 0, largeText: false)
    XCTAssertNil(empty.anchor(on: 0, keeping: 0))
  }

  func testCollageFitsOnePageOnBothSidesOfAnUnobstructedRuler() {
    for count in [2, 3, 5, 6] {
      let layout = MusicTimelinePageLayout(
        size: CGSize(width: 375, height: 300), count: count, largeText: false)
      XCTAssertEqual(layout.pages, 1)
      let frames = (0..<count).map(layout.frame(for:))
      let screen = CGRect(origin: .zero, size: layout.size)
      XCTAssertTrue(frames.contains { $0.maxY <= layout.ruler.lowerBound })
      XCTAssertTrue(frames.contains { $0.minY >= layout.ruler.upperBound })
      XCTAssertGreaterThanOrEqual(layout.ruler.upperBound - layout.ruler.lowerBound, 44)
      for (i, frame) in frames.enumerated() {
        XCTAssertTrue(screen.contains(frame))
        XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        XCTAssertTrue(
          frame.maxY <= layout.ruler.lowerBound || frame.minY >= layout.ruler.upperBound)
        XCTAssertTrue(frames.dropFirst(i + 1).allSatisfy { !$0.intersects(frame) })
      }
    }
  }

  func testAlbumPagesRemainHorizontalAndOnlyVisiblePagesRequestLayout() {
    for (size, largeType) in [
      (CGSize(width: 375, height: 300), false), (CGSize(width: 393, height: 320), true),
      (CGSize(width: 667, height: 140), false), (CGSize(width: 834, height: 550), false),
    ] {
      let layout = MusicTimelinePageLayout(size: size, count: 7790, largeText: largeType)
      let last = layout.pages - 1
      XCTAssertEqual(layout.albums(on: last).last, 7789)
      XCTAssertEqual(layout.albums(on: last + 1).count, 0)
      for page in [0, 1, last] {
        let viewport = CGRect(
          x: CGFloat(page) * size.width, y: 0, width: size.width, height: size.height)
        XCTAssertEqual(layout.visibleAlbums(in: viewport), layout.albums(on: page))
        for i in layout.albums(on: page) {
          let frame = layout.frame(for: i)
          XCTAssertTrue(viewport.contains(frame))
          XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
      }
      let swipe = CGRect(x: size.width * 1.5, y: 0, width: size.width, height: size.height)
      XCTAssertEqual(layout.visibleAlbums(in: swipe).count, 2 * layout.capacity)
    }
  }

  func testHapticLandsExactlyAtTheRulerMarkFromEitherSide() {
    var haptics = MusicTimelineHaptics()
    haptics.begin(at: 1989.1)
    XCTAssertNil(haptics.cross(1989.55, at: 1))
    XCTAssertNil(haptics.cross(1989.99, at: 2))
    XCTAssertEqual(haptics.cross(1990, at: 3), .decade)
    XCTAssertNil(haptics.cross(1990.04, at: 4))
    XCTAssertEqual(haptics.cross(1989.98, at: 5), .decade)
    XCTAssertNil(haptics.cross(1989.05, at: 6))
    XCTAssertEqual(haptics.cross(1988.99, at: 7), .year)
  }

  func testTimelineHapticsPrioritizeDecadesInBothDirectionsAndCoalesceFastSwipes() {
    var haptics = MusicTimelineHaptics()
    haptics.begin(at: 1987)
    XCTAssertNil(haptics.cross(1987, at: 1))
    XCTAssertEqual(haptics.cross(1988, at: 1.01), .year)
    XCTAssertNil(haptics.cross(1989, at: 1.02))
    XCTAssertEqual(haptics.cross(1990, at: 1.03), .decade)
    XCTAssertNil(haptics.cross(1991, at: 1.04))
    XCTAssertEqual(haptics.cross(2003, at: 1.20), .decade)
    XCTAssertEqual(haptics.cross(2000, at: 1.40), .decade)
    XCTAssertEqual(haptics.cross(1999, at: 1.60), .year)
    XCTAssertEqual(haptics.cross(1997, at: 1.80), .year)
    XCTAssertEqual(haptics.cross(1989, at: 2), .decade)
    XCTAssertNil(haptics.cross(1970, at: 2.01))
    XCTAssertNil(haptics.cross(nil, at: 2.20))
    XCTAssertNil(haptics.cross(1987, at: 2.40))
    haptics.begin(at: 2020)
    XCTAssertNil(haptics.cross(2020, at: 2.6))
  }
}
