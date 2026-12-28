import XCTest

@testable import JukeboxCore

@MainActor final class DurableStorageTests: XCTestCase {
  func testUnreadableListCannotBeReplacedByAnEdit() async throws {
    let folder = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: folder)
    let owner = await access(storage)
    let first = LibraryMedia(id: "one", title: "First", kind: .book, libraryID: "books")
    let second = LibraryMedia(id: "two", title: "Second", kind: .book, libraryID: "books")
    _ = try await storage.toggleBook(first, in: .wanted, access: owner)
    let directory = folder.appendingPathComponent(owner.account + ".reading")
    let files = FileManager.default
    let path = try XCTUnwrap(files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).first)
    try files.setAttributes([.posixPermissions: 0o200], ofItemAtPath: path.path)
    do {
      _ = try await storage.toggleBook(second, in: .wanted, access: owner)
      XCTFail("An unreadable list was overwritten")
    } catch ClientError.invalidResponse {}
    try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    let restored = try await storage.bookLists(in: "books", access: owner)
    XCTAssertEqual(restored.wanted, ["one"])
  }

  func testDestinationCannotPushReadingHistoryBeyondItsReadLimit() async throws {
    let folder = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: folder)
    let owner = await access(storage)
    let url = folder.appendingPathComponent(owner.account + ".media.json")
    let place = #"{"library":"books","item":"one","position":42,"pageCount":100}"#
    let rows = Array(repeating: place, count: 3_990_000 / (place.utf8.count + 1))
    let saved = Data(("{\"places\":[" + rows.joined(separator: ",") + "]}").utf8)
    try saved.write(to: url)
    do {
      try await storage.savePhotoDestination(Data(repeating: 1, count: 32_000), access: owner)
      XCTFail("Saved unreadable preferences")
    } catch ClientError.invalidResponse {}
    XCTAssertEqual(try Data(contentsOf: url), saved)
    let book = LibraryMedia(id: "one", title: "First", kind: .book, libraryID: "books")
    let page = try await storage.restoreBookPage(book, pageCount: 100, access: owner)
    XCTAssertEqual(page, 42)
  }

  func testRemovalPreservesInventoryForRetryAfterAnAudioFailure() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let song = MusicItem.fixtureTracks[0]
    let group = DownloadCollection(id: .init(library: "music", kind: .song, item: song.id),
      title: song.title, tracks: [song], saved: Date())
    try await storage.writeDownload(group, access: owner)
    let folder = try await storage.checkedDownloadDirectory(owner)
    let audio = folder.appendingPathComponent(group.key(song).stem + ".1.mp3")
    try Data([1]).write(to: audio)
    let file = DownloadedFile(url: audio, bytes: 1)
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: audio.path)
    defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: audio.path) }
    do {
      try await storage.removeDownload(group.id, discarding: [file], covers: [], access: owner)
      XCTFail("Audio removal should fail")
    } catch is CocoaError {}
    let retained = try await storage.downloadInventory(account: owner.account)
    XCTAssertEqual(retained.collections.map(\.id), [group.id])
    try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: audio.path)
    try await storage.removeDownload(group.id, discarding: [file], covers: [], access: owner)
    let empty = try await storage.downloadInventory(account: owner.account)
    XCTAssertTrue(empty.isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: audio.path))
    try await storage.removeDownload(group.id, discarding: [file], covers: [], access: owner)
  }
}
