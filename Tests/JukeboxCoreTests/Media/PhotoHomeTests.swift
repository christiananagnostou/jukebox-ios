import XCTest

@testable import JukeboxCore

@MainActor final class PhotoHomeTests: XCTestCase {
  private func picture(_ id: String, _ year: Int?, library: String = "camera") -> LibraryMedia {
    LibraryMedia(id: id, title: id, kind: .photo, year: year, libraryID: library)
  }

  func testPullWaitsForYearDiscoveryAndTheUpdatedCollage() async throws {
    let http = ScriptedHTTP(respond: timeline(["a": 2003]))
    let space = try photoSpace(http)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    try await prepareTimeline(space)
    await http.respond(with: timeline(["a": 2009]))
    var finished = false
    let pull = await hold("Filters", on: http) {
      await space.refreshHome(in: root, visible: .photos([.timeline]))
      finished = true
    }
    XCTAssertFalse(finished)
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["a-2003"])
    await http.release()
    await pull.value
    XCTAssertEqual(space.photoYears?.years, [2009])
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["a-2009"])
    let requests = await http.requests
    XCTAssertEqual(requests.filter { $0.url?.lastPathComponent == "Filters" }.count, 2)
    XCTAssertNil(space.shelves[.favorites]?.query)
  }

  func testTimelineOnlyUsesDistinctPhotosWithCatalogYears() {
    let single = [picture("one", 2025), picture("one", 2012), picture("undated", nil),
      picture("zero", 0), picture("invalid", 10000),
      LibraryMedia(id: "clip", title: "Clip", kind: .video, year: 2021)]
    XCTAssertEqual(PhotoSample(single).years, [2025])
    XCTAssertNil(PhotoSample(single).collage(year: nil, day: 1))
    XCTAssertNil(PhotoSample([]).collage(year: nil, day: 0))
    let sample = PhotoSample(single + [picture("old", 1998), picture("mid", 2008)])
    XCTAssertEqual(sample.years, [1998, 2008, 2025])
    XCTAssertEqual(sample.collage(year: 1998, day: 0)?.items.map(\.id), ["old"])
    XCTAssertEqual(sample.collage(year: 2001, day: 1)?.year, 2025)
  }

  func testEveryYearRotatesUpToFourDistinctPicturesWithoutRedealing() throws {
    for count in 1...10 {
      let photos = (0..<count).map { picture("p\($0)", 2025) }
      let sample = PhotoSample(photos + [picture("old", 1998)])
      var layouts = Set<PhotoCollage.Layout>()
      var shown = Set<String>()
      for day in 0..<20 {
        let deck = try XCTUnwrap(sample.collage(year: nil, day: day))
        layouts.insert(deck.layout)
        let ids = Set(deck.items.map(\.id))
        shown.formUnion(ids)
        XCTAssertEqual(ids.count, min(count, 4))
        XCTAssertEqual(deck.items.count, ids.count)
        XCTAssertTrue(deck.items.allSatisfy { $0.year == 2025 })
        XCTAssertEqual(deck.items, sample.collage(year: 2025, day: day)?.items)
        if count > 1 {
          XCTAssertNotEqual(deck.items.first, sample.collage(year: 2025, day: day + 1)?.items.first)
        }
      }
      XCTAssertEqual(layouts.count, 4)
      XCTAssertEqual(shown, Set(photos.map(\.id)))
    }
  }

  func testViewerOrderRejectsRemovedAndReassignedPictures() throws {
    let photos = (0..<6).map { picture("p\($0)", 2025) } + [picture("old", 2011)]
    let selection = try XCTUnwrap(PhotoSample(photos).collage(year: 2025, day: 2))
    var source = PhotoSequence()
    source.append(photos)
    XCTAssertEqual(selection.visible(in: source).images, selection.items)
    var changed = PhotoSequence()
    changed.append([picture(selection.items[0].id, 2025, library: "other"),
      picture(selection.items[1].id, 1998), selection.items[3]])
    XCTAssertEqual(selection.visible(in: changed).images, [selection.items[3]])
    XCTAssertTrue(selection.visible(in: PhotoSequence()).images.isEmpty)
  }

  private func photoSpace(_ http: ScriptedHTTP) throws -> MediaSpace {
    let client = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"),
        userID: "listener", username: "Invented"), token: "test", deviceID: "fixture", transport: http)
    return MediaSpace(section: .photos, service: client)
  }

  private func views(_ ids: [String]) -> [String: Any] {
    ["Items": ids.map { ["Id": $0, "Name": $0, "Type": "CollectionFolder", "CollectionType": "photos"] }]
  }

  private func prepareTimeline(_ space: MediaSpace) async throws {
    await space.prepareShelf(try XCTUnwrap(space.homeRequest(for: .rediscover)))
  }

  func testPhotoTimelineIndexesEveryYearBeforeFetchingOnlyMatchingLibraries() async throws {
    let years = Array(1973...2005) + [2011, 2024]
    let http = ScriptedHTTP { request in
      let params = query(request)
      let root = params["ParentId"]
      let result: [String: Any]
      switch request.url?.lastPathComponent {
      case "UserViews":
        result = ["Items": ["first", "second"].map {
          ["Id": $0, "Name": $0, "Type": "CollectionFolder", "CollectionType": "photos"]
        }]
      case "Filters":
        result = ["Years": root == "first" ? [2011, 2024, 0, 2024, 13000] : Array(1973...2005) + [2011]]
      default:
        let year = Int(params["Years"] ?? "") ?? -1
        let count = year == 1973 ? 1 : 4
        let rows = (0..<count).map { i in
          ["Id": "\(root ?? "")-\(year)-\(i)", "Type": "Photo", "ProductionYear": year] as [String: Any]
        }
        result = ["Items": rows, "TotalRecordCount": count == 4 ? 6000 : 1]
      }
      return HTTPReply(data: try! JSONSerialization.data(withJSONObject: result), status: 200)
    }
    let space = try photoSpace(http)
    await space.open()
    try await prepareTimeline(space)
    XCTAssertEqual(space.photoYears?.years, years)
    XCTAssertEqual(space.homeRows(.rediscover).map(\.year), Array(repeating: 2024, count: 4))
    space.choosePhotoYear(1973)
    try await prepareTimeline(space)
    XCTAssertEqual(space.homeRows(.rediscover).map(\.libraryID), ["second"])
    XCTAssertEqual(space.homeRows(.rediscover).map(\.year), [1973])
    space.choosePhotoYear(2011)
    try await prepareTimeline(space)
    XCTAssertEqual(space.homeRows(.rediscover).map(\.libraryID), ["first", "second", "first", "second"])
    space.choosePhotoYear(1990)
    try await prepareTimeline(space)
    space.choosePhotoYear(2008)
    XCTAssertEqual(space.chosenPhotoYear, 1990)
    space.choosePhotoYear(2024)
    try await prepareTimeline(space)
    XCTAssertEqual(space.homeRows(.rediscover).count, 4)
    let reads = await http.requests
    XCTAssertEqual(reads.count, 8)
    XCTAssertEqual(reads.filter { $0.url?.lastPathComponent == "Filters" }.count, 2)
    XCTAssertTrue(reads.dropFirst().allSatisfy { query($0)["IncludeItemTypes"] == "Photo" })
    let pages = reads.filter { $0.url?.lastPathComponent == "Items" }.map(query)
    XCTAssertEqual(pages.compactMap { $0["Years"] }, ["2024", "1973", "2011", "2011", "1990"])
    XCTAssertTrue(pages.allSatisfy { $0["Limit"] == "4" && $0["SortBy"] == "Random" && $0["StartIndex"] == "0" })
    for year in years {
      space.choosePhotoYear(year)
      try await prepareTimeline(space)
      let items = space.homeRows(.rediscover)
      XCTAssertEqual(Set(items.map(\.id)).count, year == 1973 ? 1 : 4)
      XCTAssertTrue(items.allSatisfy { $0.year == year })
    }
  }

  func testPhotoTimelineFallsBackToOtherFiltersAndNeverUsesAnImportDate() async throws {
    let http = ScriptedHTTP([
      (200, views(["prints"])), (200, ["Genres": []]), (200, ["Years": [1992, 2002]]),
      (200, ["Items": [["Id": "p", "Type": "Photo", "PremiereDate": "2002-01-01T00:10:00+05:00",
        "DateCreated": "2015-09-02T15:00:00Z"]]]),
      (200, ["Items": [["Id": "wrong", "Type": "Photo", "ProductionYear": 1991]]]),
      (200, ["Items": [["Id": "real", "Type": "Photo", "ProductionYear": 1992]]]),
    ])
    let space = try photoSpace(http)
    await space.open()
    try await prepareTimeline(space)
    XCTAssertEqual(space.photoYears?.years, [1992, 2002])
    XCTAssertEqual(space.homeRows(.rediscover).first?.year, 2002)
    space.choosePhotoYear(1992)
    try await prepareTimeline(space)
    let feed = try XCTUnwrap(space.shelves[.rediscover])
    guard case .failed = feed.phase else { return XCTFail("A mismatched year is not a photo for the new dial stop") }
    XCTAssertTrue(feed.photos.images.isEmpty)
    await feed.retry()
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["real"])
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews", "/base/Items/Filters", "/base/Items/Filters2",
      "/base/Items", "/base/Items", "/base/Items"])
  }

  func testUndatedArchiveIsNotEmptyAndOneKnownYearStillHasACollage() async throws {
    let http = ScriptedHTTP([
      (200, views(["prints"])), (200, ["Years": []]), (200, [:]),
      (200, ["Items": [["Id": "no-date", "Type": "Photo", "DateCreated": "2020-06-10T00:00:00Z"]],
        "TotalRecordCount": 1]),
      (200, views(["prints"])), (200, ["Years": [1965]]),
      (200, ["Items": [["Id": "slide", "Type": "Photo", "ProductionYear": 1965]]]),
    ])
    let space = try photoSpace(http)
    await space.open()
    try await prepareTimeline(space)
    XCTAssertEqual(space.photoYears?.years, [])
    XCTAssertFalse(space.confirmedEmpty(.rediscover))
    XCTAssertNil(space.homeRows(.rediscover).first?.year)
    await space.open(refresh: true)
    try await prepareTimeline(space)
    let sample = PhotoSample(space.homeRows(.rediscover), indexedYears: space.photoYears?.years)
    XCTAssertEqual(sample.years, [1965])
    XCTAssertEqual(sample.collage(year: 1965, day: 3)?.items.map(\.id), ["slide"])
  }

  func testPhotoTimelineRejectsALateYearAndRevokesCachedPhotosOnDenial() async throws {
    let http = ScriptedHTTP([
      (200, views(["prints"])), (200, ["Years": [1974, 1984]]),
      (200, ["Items": [["Id": "late", "Type": "Photo", "ProductionYear": 1984]]]),
      (200, ["Items": [["Id": "slide", "Type": "Photo", "ProductionYear": 1974]]]),
      (200, views(["prints"])), (403, [:]),
    ])
    let space = try photoSpace(http)
    await space.open()
    let initial = try XCTUnwrap(space.homeRequest(for: .rediscover))
    let start = space.photoLoad(for: initial)
    let task = await hold("Items", on: http) { await space.prepareShelf(initial) }
    let resolved = try XCTUnwrap(space.homeRequest(for: .rediscover))
    XCTAssertNotEqual(initial.query, resolved.query)
    XCTAssertEqual(start, space.photoLoad(for: resolved))
    space.choosePhotoYear(1974)
    XCTAssertNotEqual(start, space.photoLoad(for: resolved))
    try await prepareTimeline(space)
    await http.release()
    await task.value
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["slide"])
    await space.open(refresh: true)
    try await prepareTimeline(space)
    XCTAssertNil(space.photoYears)
    XCTAssertNil(space.chosenPhotoYear)
    XCTAssertNil(space.selected)
    XCTAssertTrue(space.shelves[.rediscover]?.photos.images.isEmpty == true)
    let count = await http.requests.count
    XCTAssertEqual(count, 6)
  }

  private func timeline(
    _ years: [String: Int], failing: Bool = false
  ) -> @Sendable (URLRequest) -> HTTPReply {
    let views = try! JSONSerialization.data(withJSONObject: views(years.keys.sorted()))
    return { request in
      if request.url?.lastPathComponent == "UserViews" { return HTTPReply(data: views, status: 200) }
      guard let id = query(request)["ParentId"], let year = years[id] else {
        return HTTPReply(data: Data(), status: 403)
      }
      if failing { return HTTPReply(data: Data(), status: 503) }
      let body: [String: Any] = request.url?.lastPathComponent == "Filters"
        ? ["Years": [year]] : ["Items": [["Id": "\(id)-\(year)", "Type": "Photo", "ProductionYear": year]]]
      return HTTPReply(data: try! JSONSerialization.data(withJSONObject: body), status: 200)
    }
  }

  func testRefreshKeepsTheCollageWhenOnlyTwoOfThreeLibrariesHaveThatYear() async throws {
    let http = ScriptedHTTP(respond: timeline(["a": 2022, "b": 2021, "c": 2022]))
    let space = try photoSpace(http)
    await space.open()
    try await prepareTimeline(space)
    let initial = space.homeRows(.rediscover)
    XCTAssertEqual(initial.map(\.libraryID), ["a", "c"])
    let trigger = space.photoLoad(for: try XCTUnwrap(space.homeRequest(for: .rediscover)))
    await space.open(refresh: true)
    XCTAssertNotEqual(trigger, space.photoLoad(for: try XCTUnwrap(space.homeRequest(for: .rediscover))))
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), initial.map(\.id))
  }

  func testTimelineRefreshDropsRemovedRootsAndKeepsWarmResultsThroughAnOutage() async throws {
    let years = ["a": 2003, "b": 1995]
    let http = ScriptedHTTP(respond: timeline(years))
    let space = try photoSpace(http)
    await space.open()
    try await prepareTimeline(space)
    space.choosePhotoYear(1995)
    try await prepareTimeline(space)
    XCTAssertEqual(space.homeRows(.rediscover).first?.libraryID, "b")
    await http.respond(with: timeline(years, failing: true))
    await space.open(refresh: true)
    let blocked = await hold("Filters", on: http) { try? await self.prepareTimeline(space) }
    try await waitForCatalogHold(attempts: 100) { await http.requests.count == 8 }
    await http.release()
    await blocked.value
    XCTAssertTrue(space.photoYearsFailed)
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["b-1995"])
    await http.respond(with: timeline(["a": 2003]))
    await space.open(refresh: true)
    XCTAssertTrue(space.homeRows(.rediscover).isEmpty)
    try await prepareTimeline(space)
    XCTAssertFalse(space.photoYearsFailed)
    XCTAssertNil(space.chosenPhotoYear)
    XCTAssertEqual(space.photoYears?.years, [2003])
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["a-2003"])
    let fresh = try photoSpace(http)
    await fresh.open()
    try await prepareTimeline(fresh)
    XCTAssertEqual(fresh.homeRows(.rediscover).map(\.id), ["a-2003"])
    let requests = await http.requests
    XCTAssertEqual(requests.count, 15)
    XCTAssertEqual(requests[6...8].compactMap { $0.url?.lastPathComponent }, ["Filters", "Filters", "Items"])
    XCTAssertEqual(query(requests[8])["Years"], "1995")
    XCTAssertTrue(requests.dropFirst(9).allSatisfy { query($0)["ParentId"] != "b" })
  }

  func testHiddenTimelineAvoidsTheIndexAndCancelledDiscoveryCannotRestoreIt() async throws {
    let http = ScriptedHTTP(respond: timeline(["first": 1999, "second": 1998]))
    let space = try photoSpace(http)
    await space.open()
    await space.prepareHome(space.homeRequests(for: []))
    let paths = await http.paths
    XCTAssertEqual(paths, ["/base/UserViews"])
    let request = try XCTUnwrap(space.homeRequest(for: .rediscover))
    let key = space.photoLoad(for: request)
    let blocked = await hold("Filters", on: http) { await space.prepareShelf(request) }
    try await waitForCatalogHold(attempts: 100) { await http.requests.count == 3 }
    space.select(try XCTUnwrap(space.libraries.last))
    await http.release()
    await blocked.value
    XCTAssertNil(space.photoYears)
    XCTAssertNotEqual(space.photoLoad(for: request), key)
    let afterSwitch = await http.paths
    XCTAssertEqual(afterSwitch, ["/base/UserViews", "/base/Items/Filters", "/base/Items/Filters"])
    await http.respond(with: timeline(["first": 2004, "second": 2012]))
    try await prepareTimeline(space)
    XCTAssertEqual(space.photoYears?.years, [2004, 2012])
    XCTAssertEqual(space.homeRows(.rediscover).map(\.id), ["second-2012"])
  }

  func testHomeRequiresBothZeroCountsBeforeCallingTheLibraryEmpty() async throws {
    let views: [String: Any] = [
      "Items": [["Id": "camera", "Name": "Camera", "Type": "CollectionFolder", "CollectionType": "photos"]]
    ]
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, views), (200, empty), (200, ["Items": []]), (200, empty), (500, [:])])
    let space = try photoSpace(http)
    await space.open()
    XCTAssertEqual(space.photoHomeContent(visible: []), .hidden)
    XCTAssertEqual(space.photoHomeContent(visible: [.local]), .sparse)
    XCTAssertEqual(space.photoHomeContent(visible: [.links]), .shelves)
    let photos = try XCTUnwrap(space.shelves[.rediscover])
    let videos = try XCTUnwrap(space.shelves[.videos])
    let videoQuery = try XCTUnwrap(space.homeQuery(.videos))
    await photos.prepare(try XCTUnwrap(space.homeQuery(.rediscover)))
    XCTAssertEqual(space.photoHomeContent(visible: [.timeline]), .sparse)
    XCTAssertEqual(space.photoHomeContent(visible: [.timeline, .videos]), .shelves)
    await videos.prepare(videoQuery)
    XCTAssertEqual(space.photoHomeContent(visible: [.videos, .timeline]), .sparse)
    await videos.reload(videoQuery)
    XCTAssertEqual(space.photoHomeContent(visible: [.timeline, .links, .videos]), .empty)
    XCTAssertEqual(space.photoHomeContent(visible: [.videos]), .sparse)
    await videos.reload(videoQuery)
    XCTAssertEqual(space.photoHomeContent(visible: [.videos, .timeline]), .shelves)
    let requests = await http.requests
    XCTAssertEqual(requests.count, 5)
    XCTAssertFalse(requests.contains { query($0)["Years"] != nil })
  }

  func testPinEditsPreserveTheSlotOfATemporarilyAbsentFolder() async throws {
    let source = URL(fileURLWithPath: "/sample")
    let storage = LibraryStorage()
    let owner = await access(storage)
    try await storage.savePinnedFolders(["trips", "paper", "shore"], access: owner)
    let space = MediaSpace(section: .photos, service: FixtureCatalog(source: source), access: owner)
    await space.open()
    await space.loadFolders()
    XCTAssertEqual(space.pinnedFolders.map(\.id), ["trips", "shore"])
    let shore = try XCTUnwrap(space.pinnedFolders.last)
    await space.movePin(shore, .earlier)
    XCTAssertEqual(space.pinnedFolders.map(\.id), ["shore", "trips"])
    XCTAssertEqual(space.pinnedFolderIDs, ["shore", "paper", "trips"])
    let root = MediaFolder.root(try XCTUnwrap(space.selected))
    await space.togglePin(root)
    XCTAssertEqual(space.pinnedFolderIDs, [root.id, "shore", "paper", "trips"])
    await space.togglePin(root)

    let both = FixtureCatalog(source: source, longAlbum: true)
    let restored = MediaSpace(section: .photos, service: both, access: owner)
    await restored.open()
    await restored.loadFolders()
    XCTAssertEqual(restored.pinnedFolders.map(\.id), ["shore", "paper", "trips"])
  }

  func testFolderMovesKeepPicturesAndScopeAfterRelaunch() async throws {
    let service = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    let storage = LibraryStorage()
    let owner = await access(storage)
    let space = MediaSpace(section: .photos, service: service, access: owner)
    await space.open()
    await space.loadFolders()
    XCTAssertEqual(PhotoHomeSection.allCases.compactMap(\.shelf), space.homeShelves)
    XCTAssertEqual(space.photoFolderSuggestions.map(\.id), ["trips", "paper"])
    let tree = try XCTUnwrap(space.folders)
    let request = try XCTUnwrap(space.homeQuery(.rediscover))
    let feed = try XCTUnwrap(space.shelves[.rediscover])
    await feed.prepare(request)
    let photos = space.homeRows(.rediscover)
    XCTAssertEqual(PhotoSample(photos).years, [1998, 2023, 2024, 2025])
    let folders = try ["trips", "shore", "paper", "scan-coast"].map { id in
      try XCTUnwrap(tree.entries.first { $0.id == id })
    }
    let prints = try XCTUnwrap(space.folderSample(for: folders[3]))
    XCTAssertEqual(prints.id, "print")
    XCTAssertEqual(space.folder(containing: prints, from: feed, on: .home), folders[3])
    await space.movePin(folders[2], .earlier)
    XCTAssertTrue(space.pinnedFolders.isEmpty)
    for folder in folders.reversed() { await space.togglePin(folder) }
    await space.movePin(folders[0], .earlier)
    await space.movePin(folders[3], .later)
    XCTAssertEqual(space.pinnedFolders, folders)
    await space.movePin(folders[3], .earlier)
    await space.movePin(folders[0], .later)
    let moved = [folders[1], folders[0], folders[3], folders[2]]
    XCTAssertEqual(space.pinnedFolders, moved)
    XCTAssertEqual(space.folderSample(for: folders[3]), prints)
    let restored = MediaSpace(section: .photos, service: service, access: owner)
    await restored.open()
    await restored.loadFolders()
    XCTAssertEqual(restored.pinnedFolders, moved)
    let second = await access(storage, account: String(repeating: "b", count: 64))
    let other = try await storage.pinnedFolders(second)
    XCTAssertTrue(other.isEmpty)
  }
}
