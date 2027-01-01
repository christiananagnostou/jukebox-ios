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
    let route = MediaQuery(library: request.library, credit: author)
    let feed = space.groupBrowser(for: request.library)
    await space.prepareGroup(route, in: feed)
    XCTAssertEqual(Set(feed.items.map(\.id)), ["coast", "fieldwork"])
    XCTAssertEqual(space.searchText, "a")
    XCTAssertEqual(space.search.query?.text, "a")
  }

  private func titles(_ ids: [String], by author: String = "A. Rowan") -> [String: Any] {
    let rows: [[String: Any]] = ids.map { id in
      ["Id": id.replacingOccurrences(of: " ", with: "-"), "Type": "Book", "Name": id, "People": [["Type": "Author", "Name": author]]]
    }
    return ["Items": rows, "TotalRecordCount": ids.count]
  }

  func testBookTitleRankingPrefersPhrasesAndRequiresEveryTerm() async throws {
    let items = ["Fog Wind", "Looking for Wind", "Windigo", "Wínd", "Wind River", "Wide", "Tide 2"]
      .map { LibraryMedia(id: $0, title: $0, kind: .book) }
    let ranked = try await BookTitleIndex.matches("wind", in: items)
    XCTAssertEqual(ranked, ["Wínd", "Windigo", "Wind River", "Fog Wind", "Looking for Wind"])
    let mixed = try await BookTitleIndex.matches("river, wínd", in: items)
    XCTAssertEqual(mixed, ["Wind River"])
    for text in ["Wnid", "WindS", "WIndd", "wund"] {
      let result = try await BookTitleIndex.matches(text, in: [items[3]])
      XCTAssertEqual(result, ["Wínd"])
    }
    for text in ["", "--", "wind moon", "wond rvier", "tide 3", "wzzd", "wid"] {
      let result = try await BookTitleIndex.matches(text, in: [items[3], items[4], items[6]])
      XCTAssertTrue(result.isEmpty, text)
    }
  }

  private func bookSearch(_ replies: [(Int, [String: Any])], directoryStatus: Int = 200) async throws
    -> (MediaSpace, ScriptedHTTP)
  {
    let views = ["Items": ["shelf", "other"].map {
      ["Type": "CollectionFolder", "Name": $0, "CollectionType": "books", "Id": $0]
    }]
    let rows = ["The Origin and Principles of the Blue Coast", "Origin of the Sea", "Origins of Winter"]
    let initial: [(Int, [String: Any])] = [(200, views), (directoryStatus, titles(rows))]
    let responses = try (initial + replies).map { status, body in
      HTTPReply(data: try JSONSerialization.data(withJSONObject: body), status: status)
    }
    let http = ScriptedHTTP(replies: responses)
    let service = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"), userID: "viewer", username: "Sample"),
      token: "test", deviceID: "fixture", transport: http)
    let space = MediaSpace(section: .books, service: service)
    await space.open()
    await space.loadBookDirectory()
    return (space, http)
  }

  func testBookSearchRecoversOnePluralAndAuthorWithoutResendingTextForIDs() async throws {
    let title = "The Origin and Principles of the Blue Coast"
    let (space, http) = try await bookSearch([
      (200, titles([])), (200, titles([title])), (200, titles([])), (200, titles([title])),
    ])
    for term in ["The origins and principles of the blue coast", "rowan blue coast"] {
      space.searchText = term
      await space.search.prepare(try XCTUnwrap(space.request(for: .search)))
      XCTAssertEqual(space.search.items.map(\.title), [title])
      XCTAssertEqual(space.search.query?.text, term)
      XCTAssertNil(space.search.nextOffset)
    }
    let requests = await http.requests
    XCTAssertEqual(requests.count, 6)
    for i in [3, 5] {
      let fields = query(requests[i])
      XCTAssertEqual(fields["Ids"], title.replacingOccurrences(of: " ", with: "-"))
      XCTAssertNil(fields["SearchTerm"])
      XCTAssertEqual(fields["Limit"], "1")
      XCTAssertEqual(fields["ParentId"], space.selected?.id)
    }
  }

  func testBookSearchPagesRankedIDsAndPreservesServerHitsAndFilters() async throws {
    let first = "Origin of the Sea"
    let second = "Origins of Winter"
    let last = "The Origin and Principles of the Blue Coast"
    let (space, http) = try await bookSearch([
      (200, titles([])), (200, titles([second, first])), (200, titles([last])),
      (200, titles(["server"])), (200, titles([])), (500, [:]), (403, [:]),
    ])
    space.searchText = "origin"
    var request = try XCTUnwrap(space.request(for: .search))
    request.limit = 2
    await space.search.prepare(request)
    XCTAssertEqual(space.search.items.map(\.title), [first, second])
    XCTAssertEqual(space.search.nextOffset, 2)
    await space.search.more()
    XCTAssertEqual(space.search.items.map(\.title), [first, second, last])
    XCTAssertNil(space.search.nextOffset)
    await space.search.reload(request)
    XCTAssertEqual(space.search.items.map(\.title), ["server"])
    request.favorites = true
    await space.search.prepare(request)
    XCTAssertTrue(space.search.items.isEmpty)
    request.favorites = false
    await space.search.prepare(request)
    guard case .failed = space.search.phase else { return XCTFail("Server failure must stay visible") }
    await space.search.retry()
    XCTAssertNil(space.selected)
    XCTAssertNil(space.bookDirectory)
    XCTAssertTrue(space.search.items.isEmpty)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 9)
  }

  func testDirectoryRetryRecoversAnEmptyBookSearchWithoutEditingTheQuery() async throws {
    let page = titles(["Blue Coast"])
    let (space, http) = try await bookSearch([
      (200, titles([])), (200, page), (200, titles([])), (200, page),
    ], directoryStatus: 500)
    XCTAssertTrue(space.directoryFailed)
    space.searchText = "cost blue"
    let request = try XCTUnwrap(space.request(for: .search))
    await space.search.prepare(request)
    XCTAssertTrue(space.search.hasCurrentPage)
    XCTAssertTrue(space.search.items.isEmpty)
    let revision = space.search.refreshToken
    await space.loadBookDirectory()
    XCTAssertFalse(space.directoryFailed)
    XCTAssertNotEqual(space.search.refreshToken, revision)
    await space.search.prepare(request)
    XCTAssertEqual(space.search.items.map(\.title), ["Blue Coast"])
    XCTAssertEqual(space.searchText, request.text)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 6)
  }

  func testSwitchingLibrariesDiscardsAnUnfinishedTitleSearch() async throws {
    let (space, http) = try await bookSearch([(200, titles([]))])
    space.searchText = "blue cost"
    let old = try XCTUnwrap(space.request(for: .search))
    let other = try XCTUnwrap(space.libraries.first { $0 != old.library })
    let task = await hold("Items", on: http) { await space.search.prepare(old) }
    space.select(other)
    await http.release()
    await task.value
    XCTAssertTrue(space.search.items.isEmpty)
    XCTAssertNil(space.bookDirectory)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 3)
  }

  private func authorGroup(_ replies: [(Int, [String: Any])]) async throws
    -> (MediaSpace, MediaQuery, MediaBrowser, ScriptedHTTP)
  {
    let views = ["Items": ["shelf", "other"].map {
      ["Type": "CollectionFolder", "Name": $0, "CollectionType": "books", "Id": $0]
    }]
    let original = titles(["a", "b"])
    let initial: [(Int, [String: Any])] = [(200, views), (200, original), (200, original)]
    let responses = try (initial + replies).map { status, body in
      HTTPReply(data: try JSONSerialization.data(withJSONObject: body), status: status)
    }
    let http = ScriptedHTTP(replies: responses)
    let service = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"), userID: "viewer", username: "Sample"),
      token: "test", deviceID: "fixture", transport: http)
    let space = MediaSpace(section: .books, service: service)
    await space.open()
    await space.loadBookDirectory()
    let matches = try await MediaSearchPaths.matching(key("Rowan", in: space), in: space)
    let credit = try XCTUnwrap(matches.credits[.author]?.first)
    let library = try XCTUnwrap(space.selected)
    let route = MediaQuery(library: library, credit: credit)
    let feed = space.groupBrowser(for: library)
    await space.prepareGroup(route, in: feed)
    XCTAssertEqual(feed.items.map(\.id), ["a", "b"])
    return (space, route, feed, http)
  }

  func testRefreshingCreditReplacesMembersAndDoesNotFreezeIDsOnReturn() async throws {
    let changed = titles(["b", "c"])
    let (space, route, feed, http) = try await authorGroup([
      (200, changed), (200, changed), (200, titles(["b", "c"], by: "Other")),
    ])
    let original = try key("Rowan", in: space)
    await space.refreshGroup(route, in: feed)
    XCTAssertEqual(feed.items.map(\.id), ["b", "c"])
    let current = try key("Rowan", in: space)
    XCTAssertNotEqual(original, current)
    XCTAssertEqual(original.revision, current.revision)
    await space.prepareGroup(route, in: feed)
    XCTAssertEqual(feed.items.map(\.id), ["b", "c"])
    await space.refreshGroup(route, in: feed)
    XCTAssertEqual(feed.phase, .ready)
    XCTAssertEqual(feed.items, [])
    let remaining = try await MediaSearchPaths.matching(key("Rowan", in: space), in: space)
    XCTAssertEqual(remaining.count, 0)
    XCTAssertEqual(space.searchText, "Rowan")
    let requests = await http.requests
    XCTAssertEqual(requests.count, 6)
    XCTAssertEqual(requests.compactMap { query($0)["Ids"] }, ["a,b", "b,c"])
  }

  func testCreditRefreshKeepsRowsOnTransportFailureAndClearsThemOnDenial() async throws {
    let (space, route, feed, http) = try await authorGroup([(500, [:]), (403, [:])])
    let original = try key("Rowan", in: space)
    await space.refreshGroup(route, in: feed)
    XCTAssertEqual(feed.items.map(\.id), ["a", "b"])
    XCTAssertEqual(try key("Rowan", in: space), original)
    XCTAssertNotNil(space.notice)
    await space.refreshGroup(route, in: feed)
    XCTAssertNil(space.selected)
    XCTAssertNil(space.bookDirectory)
    XCTAssertNil(feed.query)
    XCTAssertTrue(feed.items.isEmpty)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 5)
  }

  func testLateCreditRefreshCannotPopulateAnotherLibrary() async throws {
    let (space, route, feed, http) = try await authorGroup([(200, titles(["c"]))])
    let other = try XCTUnwrap(space.libraries.first { $0 != space.selected })
    let refresh = await hold("Items", on: http) { await space.refreshGroup(route, in: feed) }
    space.select(other)
    await http.release()
    await refresh.value
    XCTAssertEqual(space.selected, other)
    XCTAssertNil(space.bookDirectory)
    XCTAssertNil(feed.query)
    XCTAssertTrue(feed.items.isEmpty)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 4)
  }

  func testSwitchingLibrariesRetiresAnOpenAuthorEvenIfBothLibrariesStayAvailable() async throws {
    let changed = titles(["c"])
    let (space, route, retired, http) = try await authorGroup([(200, changed), (200, changed)])
    let other = try XCTUnwrap(space.libraries.first { $0 != space.selected })
    space.select(other)
    XCTAssertTrue(space.libraries.contains(route.library))
    XCTAssertNotEqual(space.selected, route.library)
    XCTAssertNil(retired.query)
    XCTAssertTrue(retired.items.isEmpty)
    let wrongLibrary = space.groupBrowser(for: route.library)
    await space.prepareGroup(route, in: wrongLibrary)
    XCTAssertNil(wrongLibrary.query)
    space.select(route.library)
    await space.prepareGroup(route, in: retired)
    XCTAssertNil(retired.query)
    let current = space.groupBrowser(for: route.library)
    await space.prepareGroup(route, in: current)
    XCTAssertEqual(current.items.map(\.id), ["c"])
    let requests = await http.requests
    XCTAssertEqual(requests.compactMap { query($0)["Ids"] }, ["a,b", "c"])
    XCTAssertEqual(requests.count, 5)
  }

  func testPhotoSearchCanOpenAMatchingFolderInAnotherAvailableLibrary() async throws {
    let space = MediaSpace(section: .photos, service: fixture)
    await space.open()
    await space.loadFolders()
    let matches = try await MediaSearchPaths.matching(key("coast", in: space), in: space)
    let folder = try XCTUnwrap(matches.folders.first { $0.library != space.selected })
    let route = MediaQuery(library: folder.library, folder: folder, sort: .newest)
    let group = space.groupBrowser(for: folder.library)
    await space.prepareGroup(route, in: group)
    XCTAssertNotEqual(space.selected, route.library)
    XCTAssertEqual(group.query, route)
    XCTAssertEqual(group.items.map(\.id), ["print"])
    XCTAssertEqual(space.searchText, "coast")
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
