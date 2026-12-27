import SwiftUI
import XCTest
@testable import Jukebox

final class LibraryFilterTests: XCTestCase {
  @MainActor func testBookFormatSummaryIsSpokenOnceWithOrWithoutTimelineSort() {
    let shelf = MediaLibrary(id: "shelf", title: "Books", section: .books)
    var query = MediaQuery(library: shelf, bookTab: .finished, bookFormat: .pdf)
    XCTAssertEqual(query.summary, "PDF")
    query.bookTab = .all
    XCTAssertEqual(query.summary, "Title A–Z, PDF")
  }

  @MainActor private func library() async throws -> MusicBrowser {
    XCTAssertTrue(CommandLine.arguments.contains("--fixture"))
    XCTAssertTrue(CommandLine.arguments.contains("--muted"))
    let tone = try XCTUnwrap(Bundle.main.url(forResource: "tone", withExtension: "wav", subdirectory: "Fixtures"))
    let browser = MusicBrowser(service: FixtureCatalog(source: tone, singleLibrary: true))
    await browser.start()
    browser.selectCategory(.albums)
    XCTAssertTrue(browser.metadataIsCurrent)
    return browser
  }

  @MainActor private func filterHeight(_ browser: MusicBrowser, timeline: Bool = false) -> CGFloat {
    let filters = ActiveMusicFilters(browser: browser, timeline: timeline, show: { _ in })
    let host = UIHostingController(rootView: filters)
    return host.sizeThatFits(in: CGSize(width: 320, height: 500)).height
  }

  @MainActor func testYearChipFollowsAlbumsAndSongsButLeavesNoSpaceOnArtists() async throws {
    let browser = try await library()
    XCTAssertEqual(filterHeight(browser), 0)
    browser.setReleaseYears(try XCTUnwrap(CatalogYearRange(lower: 1998, upper: 1998)))
    XCTAssertGreaterThanOrEqual(filterHeight(browser), AppSize.target)
    browser.selectCategory(.artists)
    XCTAssertEqual(filterHeight(browser), 0)
    browser.selectCategory(.songs)
    XCTAssertEqual(browser.options.years.label, "1998")
    XCTAssertGreaterThanOrEqual(filterHeight(browser), AppSize.target)
    browser.resetBrowseOptions()
    XCTAssertEqual(filterHeight(browser), 0)
  }

  @MainActor func testTimelineShowsAnActiveYearButHidesTheSortSummary() async throws {
    let browser = try await library()
    browser.selectOptions(CatalogBrowseOptions(sort: .recentlyAdded))
    XCTAssertGreaterThanOrEqual(filterHeight(browser), AppSize.target)
    XCTAssertEqual(filterHeight(browser, timeline: true), 0)
    browser.setReleaseYears(try XCTUnwrap(CatalogYearRange(lower: 1990, upper: 1999)))
    XCTAssertGreaterThanOrEqual(filterHeight(browser, timeline: true), AppSize.target)
    browser.setReleaseYears(.all)
    XCTAssertEqual(filterHeight(browser, timeline: true), 0)
    XCTAssertGreaterThanOrEqual(filterHeight(browser), AppSize.target)
  }
}
