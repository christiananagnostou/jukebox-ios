import XCTest

@testable import JukeboxCore

@MainActor final class MediaSearchTests: XCTestCase {
  private let fixture = FixtureCatalog(source: URL(fileURLWithPath: "/fixture"), singleLibrary: true, longAlbum: true)

  private func key(_ text: String, in space: MediaSpace) throws -> MediaSearchPaths.Key {
    space.searchText = text
    let query = try XCTUnwrap(space.request(for: .search))
    return try XCTUnwrap(MediaSearchPaths.Key(for: query, in: space))
  }

  func testMoviePathsReuseIndexAcrossTermsAndRejectSupersededQueries() async throws {
    let views = ["Items": [
      ["Type": "CollectionFolder", "Name": "Movies", "CollectionType": "movies", "Id": "films"],
      ["Type": "CollectionFolder", "Name": "Shorts", "CollectionType": "movies", "Id": "shorts"],
    ]]
    let index: [String: Any] = [
      "Genres": [["Id": "drama", "Name": "Drama"], ["Id": "drama", "Name": "Drama"]],
      "Years": [1996, 1998, 2001],
    ]
    let http = ScriptedHTTP([(200, views), (200, index), (200, index)])
    let service = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"), userID: "viewer", username: "Sample"),
      token: "test", deviceID: "fixture", transport: http)
    let space = MediaSpace(section: .movies, service: service)
    await space.open()
    await space.loadIndex()
    let drama = try key("  DrÁm  ", in: space)
    let byGenre = try await MediaSearchPaths.matching(drama, in: space)
    XCTAssertEqual(byGenre.genres.map(\.id), ["drama"])
    XCTAssertEqual(byGenre.count, 1)
    let years = try key("199", in: space)
    let byYear = try await MediaSearchPaths.matching(years, in: space)
    XCTAssertEqual(byYear.years, [1998, 1996])
    XCTAssertEqual(byYear.count, 2)
    do {
      _ = try await MediaSearchPaths.matching(drama, in: space)
      XCTFail("Results for an old term must be discarded")
    } catch is CancellationError {}
    let requests = await http.requests
    XCTAssertEqual(requests.map { $0.url?.path }, ["/base/UserViews", "/base/Items/Filters2"])
    let other = try XCTUnwrap(space.libraries.first { $0 != space.selected })
    space.select(other)
    await space.loadIndex()
    XCTAssertNotEqual(try key("199", in: space), years)
    do {
      _ = try await MediaSearchPaths.matching(years, in: space)
      XCTFail("A previous library must never supply current paths")
    } catch is CancellationError {}
  }

  func testCreditMatchesRetainTheirKindsAndScopedBooksStillPage() async throws {
    let space = MediaSpace(section: .books, service: fixture)
    await space.open()
    await space.loadBookDirectory()
    let paths = try await MediaSearchPaths.matching(key("a", in: space), in: space)
    XCTAssertEqual(paths.credits[.author]?.map(\.name), ["A. Rowan", "R. Park"])
    XCTAssertEqual(paths.credits[.narrator]?.map(\.name), ["K. Avery"])
    XCTAssertEqual(paths.credits[.series]?.map(\.name), ["Coastlines"])
    XCTAssertEqual(paths.count, 4)
    let author = try XCTUnwrap(paths.credits[.author]?.first)
    var request = try XCTUnwrap(space.request(for: .search))
    request.limit = 1
    await space.search.prepare(request)
    XCTAssertNotNil(space.search.nextOffset)
    await space.search.more()
    await space.search.more()
    XCTAssertNil(space.search.nextOffset)
    let groups = MediaSearchGroup.groups(for: space.search.items, in: .books)
    XCTAssertEqual(groups.map(\.id), [.book, .audioBook])
    XCTAssertEqual(groups.map { $0.hits.map(\.id) }, [["coast", "signal"], ["sound"]])
    request.credit = author
    XCTAssertNil(MediaSearchPaths.Key(for: request, in: space))
    let directory = try XCTUnwrap(space.bookDirectory)
    let selection = MediaQuery(library: request.library, credit: author, selection: directory.ids(for: author))
    let feed = space.groupBrowser(for: request.library)
    await feed.prepare(selection)
    XCTAssertEqual(Set(feed.items.map(\.id)), ["coast", "fieldwork"])
    XCTAssertEqual(space.searchText, "a")
    XCTAssertEqual(space.search.query?.text, "a")
  }

  func testPhotosKeepAllFoldersAcrossRootsAndInvalidateOnRefresh() async throws {
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    await space.loadFolders()
    let previous = try key("coast", in: space)
    let paths = try await MediaSearchPaths.matching(previous, in: space)
    XCTAssertEqual(Set(paths.folders.map(\.id)), ["shore", "scan-coast"])
    let rolls = try await MediaSearchPaths.matching(key("roll", in: space), in: space)
    XCTAssertEqual(rolls.count, 13)
    XCTAssertTrue(rolls.folders.contains { $0.id == "roll-12" })
    await space.open(refresh: true)
    await space.loadFolders()
    XCTAssertNotEqual(try key("coast", in: space), previous)
    let none = try await MediaSearchPaths.matching(key("absent", in: space), in: space)
    XCTAssertEqual(none.count, 0)
  }

  func testPhotoAndVideoGroupsPartitionEveryEightItemOrderingWithoutDuplicates() {
    for mask in 0..<256 {
      let items = (0..<8).map { offset in
        LibraryMedia(id: String(offset), title: "Coast", kind: mask & (1 << offset) == 0 ? .photo : .video)
      }
      let groups = MediaSearchGroup.groups(for: items, in: .photos)
      XCTAssertEqual(groups.flatMap(\.hits).map(\.offset).sorted(), Array(items.indices))
      XCTAssertEqual(groups.map(\.id), MediaSection.photos.kinds.filter { kind in items.contains { $0.kind == kind } })
      for group in groups {
        XCTAssertEqual(group.hits.map(\.id), items.filter { $0.kind == group.id }.map(\.id))
      }
    }
  }
}
