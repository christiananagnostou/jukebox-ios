import XCTest

@testable import JukeboxCore

final class HomeOrderTests: XCTestCase {
  func testUnselectedResumeShelfFollowsMostRecentItemUntilAUserPicksAPage() {
    let initial = ["fieldwork"]
    let updated = ["signal", "fieldwork"]
    let automatic = HomePageSelection.retained(nil, from: [], to: initial)
    XCTAssertNil(automatic)
    XCTAssertNil(HomePageSelection.retained(automatic, from: initial, to: updated))
    XCTAssertEqual(HomePageSelection.retained("fieldwork", from: initial, to: updated), "fieldwork")
    XCTAssertNil(HomePageSelection.retained("signal", from: updated, to: []))
  }

  func testExplicitResumeSelectionKeepsIDOrNearestSurvivorAcrossInsertionsAndRemovals() {
    let old = ["a", "b", "c", "d", "e"]
    XCTAssertEqual(HomePageSelection.retained("c", from: old, to: ["e", "a", "c"]), "c")
    XCTAssertEqual(HomePageSelection.retained("c", from: old, to: ["a", "d", "b"]), "d")
    XCTAssertEqual(HomePageSelection.retained("c", from: old, to: ["a", "b", "e"]), "b")
    XCTAssertEqual(HomePageSelection.retained("c", from: old, to: ["new"]), "new")
    XCTAssertNil(HomePageSelection.retained("c", from: old, to: []))
  }

  func testEveryVisibilityMaskRoundTripsInDisplayOrder() throws {
    func check<ID: HomeShelfID>(_ type: ID.Type) throws {
      let order = Array(ID.allCases.reversed())
      let encoder = JSONEncoder()
      let decoder = JSONDecoder()
      var reversed = ShelfLayout<ID>()
      for index in order.indices { reversed.move(from: IndexSet(integer: index), to: 0) }
      for mask in 0..<(1 << order.count) {
        var layout = reversed
        let shown = order.indices.filter { mask & (1 << $0) != 0 }.map { order[$0] }
        for section in order {
          layout.setVisible(false, section: section)
          layout.setVisible(shown.contains(section), section: section)
        }
        XCTAssertEqual(layout.visible, shown)
        XCTAssertEqual(layout.hidden, Set(order).subtracting(shown))
        let data = try encoder.encode(layout)
        let saved = try decoder.decode([String: [String]].self, from: data)
        XCTAssertEqual(saved["order"], order.map(\.rawValue))
        XCTAssertEqual(saved["hidden"], order.filter { !shown.contains($0) }.map(\.rawValue))
        XCTAssertEqual(try decoder.decode(ShelfLayout<ID>.self, from: data), layout)
      }
    }

    try check(HomeSection.self)
    try check(MovieHome.Shelf.self)
    try check(PhotoHomeSection.self)
    try check(BookHome.Shelf.ID.self)
  }

  func testEveryMovePreservesSelectionOrderAndHiddenIDsAndRejectsInvalidBounds() {
    func check<ID: HomeShelfID>(_ type: ID.Type) {
      var original = ShelfLayout<ID>()
      let order = ID.allCases
      for index in order.indices where index.isMultiple(of: 2) {
        original.setVisible(false, section: order[index])
      }
      for mask in 0..<(1 << order.count) {
        let indices = IndexSet(order.indices.filter { mask & (1 << $0) != 0 })
        let moved = indices.map { order[$0] }
        let remaining = order.indices.filter { !indices.contains($0) }
        for target in -1...(order.count + 1) {
          var layout = original
          layout.move(from: indices, to: target)
          guard (0...order.count).contains(target) else {
            XCTAssertEqual(layout, original)
            continue
          }
          let before = remaining.filter { $0 < target }.map { order[$0] }
          let after = remaining.filter { $0 >= target }.map { order[$0] }
          XCTAssertEqual(layout.order, before + moved + after)
          XCTAssertEqual(layout.hidden, original.hidden)
        }
      }
      for invalid in [IndexSet(integer: order.count), IndexSet([0, order.count])] {
        var layout = original
        layout.move(from: invalid, to: 1)
        XCTAssertEqual(layout, original)
      }
    }

    check(HomeSection.self)
    check(MovieHome.Shelf.self)
    check(PhotoHomeSection.self)
    check(BookHome.Shelf.ID.self)
  }

  func testLegacyMusicPreferencesAndUnknownOrRepeatedShelfIDsNormalizeIndependently() throws {
    let legacy = """
      {
        "favoritesOnly": true, "years": {"lower": 1992, "upper": 1998}, "sorts": [],
        "selectionHaptics": false,
        "home": {"order": ["recent","favorites","playlists","discover","artists","genres"], "hidden": ["discover"]}
      }
      """
    let decoder = JSONDecoder()
    let old = try decoder.decode(CatalogBrowsePreferences.self, from: Data(legacy.utf8))
    XCTAssertNil(old.movies)
    XCTAssertNil(old.photos)
    XCTAssertNil(old.books)
    XCTAssertTrue(old.favoritesOnly)
    XCTAssertEqual(old.years, CatalogYearRange(lower: 1992, upper: 1998))
    XCTAssertEqual(old.selectionHaptics, false)
    XCTAssertEqual(old.home?.order, HomeSection.allCases)
    XCTAssertEqual(old.home?.hidden, [.discover, .forYou, .gems, .rediscover, .standalone])

    func restore<ID: HomeShelfID>(_ type: ID.Type, expected: [ID]) throws {
      let first = try XCTUnwrap(ID.allCases.first)
      let last = try XCTUnwrap(ID.allCases.last)
      let saved = [
        "order": ["future", last.rawValue, first.rawValue, last.rawValue, "future"],
        "hidden": [first.rawValue, "future", first.rawValue],
      ]
      let layout = try decoder.decode(ShelfLayout<ID>.self, from: JSONEncoder().encode(saved))
      XCTAssertEqual(layout.order, expected)
      XCTAssertEqual(layout.hidden, [first])
      XCTAssertEqual(layout.visible, expected.filter { $0 != first })
      XCTAssertEqual(try decoder.decode(ShelfLayout<ID>.self, from: JSONEncoder().encode(layout)), layout)
    }

    try restore(HomeSection.self, expected: [.standalone, .listening, .recent, .forYou, .gems, .rediscover,
      .favorites, .playlists, .discover, .artists, .genres])
    try restore(MovieHome.Shelf.self, expected: [
      .newest, .watching, .genres, .links, .favorites, .unwatched, .shortFilms,
    ])
    try restore(PhotoHomeSection.self, expected: [.videos, .timeline, .links, .folders, .local, .favorites])
    try restore(BookHome.Shelf.ID.self, expected: [.finished, .reader, .audio, .series, .wanted, .recordings,
      .favorites, .explore, .newest])
  }

  @MainActor func testOptionalShelvesAreReservedUntilRealResultsArriveAndNeverInventHistory() async throws {
    let browser = MusicBrowser(service: FixtureCatalog(source: URL(fileURLWithPath: "/fixture")))
    defer { browser.retire() }
    await browser.start()
    let optional: [HomeSection] = [.gems, .rediscover, .standalone]
    var layout = HomeLayout()
    for section in HomeSection.allCases where !optional.contains(section) && section != .recent {
      layout.setVisible(false, section: section)
    }
    browser.setHomeLayout(layout, scope: browser.scope)
    await browser.loadRecentAlbums([], scope: browser.scope)
    XCTAssertEqual(browser.dashboardSections(recommendations: nil), optional)
    XCTAssertTrue(browser.dashboardSections(recommendations: .empty).isEmpty)
    XCTAssertEqual(browser.homeLayout.visible, [.recent] + optional)
    await browser.loadRecentAlbums(nil, scope: browser.scope)
    XCTAssertEqual(browser.dashboardSections(recommendations: .empty), [.recent])
  }

  @MainActor func testEditorRejectsPreviousLibraryAndPersistsOnlyTheChangedLayout() async throws {
    let service = FixtureCatalog(source: URL(fileURLWithPath: "/fixture"))
    let browser = MusicBrowser(service: service, preferences: CatalogBrowsePreferences(
      favoritesOnly: true, sorts: [.albums: .year], selectionHaptics: false))
    defer { browser.retire() }
    await browser.start()
    let stale = browser.scope
    let next = try XCTUnwrap(browser.libraries.first { $0.id != browser.libraryID })
    browser.selectLibrary(next.id)
    XCTAssertNotEqual(stale, browser.scope)
    var writes: [CatalogBrowsePreferences] = []
    browser.preferencesChanged = { writes.append($0) }
    var expected = browser.browsePreferences
    let original = expected

    @MainActor func save<ID: HomeShelfID>(
      _ value: ShelfLayout<ID>, as field: WritableKeyPath<CatalogBrowsePreferences, ShelfLayout<ID>?>
    ) throws {
      let previous = writes.count
      browser.setHomeLayout(value, scope: stale)
      XCTAssertEqual(browser.browsePreferences, expected)
      XCTAssertEqual(writes.count, previous)
      browser.setHomeLayout(value, scope: browser.scope)
      browser.setHomeLayout(value, scope: browser.scope)
      expected[keyPath: field] = value == ShelfLayout<ID>() ? nil : value
      XCTAssertEqual(writes.count, previous + 1)
      XCTAssertEqual(browser.browsePreferences, expected)
      XCTAssertEqual(try XCTUnwrap(writes.last), expected)
      let data = try JSONEncoder().encode(expected)
      XCTAssertEqual(try JSONDecoder().decode(CatalogBrowsePreferences.self, from: data), expected)
    }

    func customized<ID: HomeShelfID>(_ section: ID) -> ShelfLayout<ID> {
      var layout = ShelfLayout<ID>()
      layout.setVisible(false, section: section)
      return layout
    }

    try save(customized(HomeSection.favorites), as: \.home)
    try save(customized(MovieHome.Shelf.favorites), as: \.movies)
    try save(customized(PhotoHomeSection.favorites), as: \.photos)
    try save(customized(BookHome.Shelf.ID.favorites), as: \.books)
    try save(ShelfLayout<MovieHome.Shelf>(), as: \.movies)
    try save(ShelfLayout<BookHome.Shelf.ID>(), as: \.books)
    try save(HomeLayout(), as: \.home)
    try save(ShelfLayout<PhotoHomeSection>(), as: \.photos)
    XCTAssertEqual(browser.browsePreferences, original)
    let encoded = try JSONEncoder().encode(try XCTUnwrap(writes.last))
    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    for key in ["home", "movies", "photos", "books"] { XCTAssertNil(fields[key]) }
  }
}
