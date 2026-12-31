import XCTest

@testable import JukeboxCore

@MainActor final class PhotoPinTests: XCTestCase {
  func testMoveToEndPreservesAbsentFoldersWhenTheyReturn() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let source = URL(fileURLWithPath: "/sample")
    try await storage.savePinnedFolders(["trips", "paper", "demo", "shore", "scan-coast"], access: owner)
    let space = MediaSpace(section: .photos, service: FixtureCatalog(source: source), access: owner)
    await space.open()
    await space.loadFolders()
    XCTAssertEqual(space.pinnedFolders.map(\.id), ["trips", "demo", "shore"])
    await space.movePins(["trips"], before: nil, in: space.pinnedFolders)
    XCTAssertEqual(space.pinnedFolders.map(\.id), ["demo", "shore", "trips"])
    let restored = MediaSpace(section: .photos,
      service: FixtureCatalog(source: source, longAlbum: true), access: owner)
    await restored.open()
    await restored.loadFolders()
    XCTAssertEqual(restored.pinnedFolders.map(\.id), ["demo", "paper", "shore", "trips", "scan-coast"])
  }

  func testMoveBeforeUsesDisplayOrderAndRejectsInvalidOrStaleDrops() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let service = FixtureCatalog(source: URL(fileURLWithPath: "/sample"), longAlbum: true)
    try await storage.savePinnedFolders(["trips", "shore", "paper", "scan-coast"], access: owner)
    let space = MediaSpace(section: .photos, service: service, access: owner)
    await space.open()
    await space.loadFolders()
    let original = space.pinnedFolders
    await space.movePins(["scan-coast", "shore"], before: "trips", in: original)
    let expected = ["shore", "scan-coast", "trips", "paper"]
    XCTAssertEqual(space.pinnedFolderIDs, expected)
    await space.movePins(["paper"], before: "shore", in: original)
    await space.movePins(["paper"], before: "missing", in: space.pinnedFolders)
    await space.movePins(["missing", "shore"], before: nil, in: space.pinnedFolders)
    await space.movePins(["trips", "trips"], before: "shore", in: space.pinnedFolders)
    let saved = try await storage.pinnedFolders(owner)
    XCTAssertEqual(saved, expected)
    XCTAssertEqual(space.pinnedFolderIDs, expected)
  }
}
