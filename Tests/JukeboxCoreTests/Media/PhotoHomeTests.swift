import XCTest

@testable import JukeboxCore

@MainActor final class PhotoHomeTests: XCTestCase {
  private func picture(_ id: String, _ year: Int?, library: String = "camera") -> LibraryMedia {
    LibraryMedia(id: id, title: id, kind: .photo, year: year, libraryID: library)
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

  func testHomeRequiresBothZeroCountsBeforeCallingTheLibraryEmpty() async throws {
    let views: [String: Any] = [
      "Items": [["Id": "camera", "Name": "Camera", "Type": "CollectionFolder", "CollectionType": "photos"]]
    ]
    let empty: [String: Any] = ["Items": [], "TotalRecordCount": 0]
    let http = ScriptedHTTP([(200, views), (200, empty), (200, ["Items": []]), (200, empty), (500, [:])])
    let service = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test/base"),
        userID: "listener", username: "Invented"), token: "test", deviceID: "fixture", transport: http)
    let space = MediaSpace(section: .photos, service: service)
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
