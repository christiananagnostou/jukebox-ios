import XCTest

@testable import JukeboxCore

@MainActor final class BookGuideTests: XCTestCase {
  private func book(_ library: String = "coast") -> LibraryMedia {
    LibraryMedia(id: "same-book", title: "On distant shores", kind: .book, format: "pdf",
      libraryID: library)
  }

  func testScansStayLocalToRevisionAccountAndLibraryAndExpireWithTheLease() async throws {
    let directory = temporaryFixtureURL()
    let store = try LibraryStorage(directory: directory)
    let owner = await access(store)
    var item = book()
    XCTAssertNil(ScanCache(item, access: owner))
    item.revision = "A"
    let cache = try XCTUnwrap(ScanCache(item, access: owner))
    let page = ScannedPage(rotation: 90, paragraphs: ["The lighthouse.", "A new paragraph."], readerPreferred: true)
    try await cache.write(page, at: 8)
    let reopened = try LibraryStorage(directory: directory)
    let next = await access(reopened)
    let saved = try await XCTUnwrap(ScanCache(item, access: next)).storedPages()
    XCTAssertEqual(saved, [8])
    let single = try await XCTUnwrap(ScanCache(item, access: next)).read(at: 8)
    XCTAssertEqual(single, page)
    let other = await access(store, account: String(repeating: "c", count: 64))
    let across = try await XCTUnwrap(ScanCache(item, access: other)).storedPages()
    XCTAssertTrue(across.isEmpty)
    var another = item
    another.libraryID = "another-library"
    let shelf = try await XCTUnwrap(ScanCache(another, access: owner)).storedPages()
    XCTAssertTrue(shelf.isEmpty)
    another = item
    another.revision = "B"
    let changed = try await XCTUnwrap(ScanCache(another, access: owner)).storedPages()
    XCTAssertTrue(changed.isEmpty)
    try await store.retire(account: owner.account, erase: true)
    do {
      try await cache.write(page, at: 5)
      XCTFail("A retired lease wrote a scan")
    } catch is CancellationError {}
    let cleared = try await XCTUnwrap(ScanCache(item, access: next)).storedPages()
    XCTAssertTrue(cleared.isEmpty)
  }

  func testRevokedBookLibraryRejectsLateScansAndReadsWithinTheSameLease() async throws {
    let store = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(store)
    var item = book()
    item.revision = "A"
    let cache = try XCTUnwrap(ScanCache(item, access: owner))
    let page = ScannedPage(rotation: 0, paragraphs: ["An earlier page."])
    try await cache.write(page, at: 0)
    try await store.retainCatalogLibraries([], access: owner, section: .photos)
    let saved = try await cache.read(at: 0)
    XCTAssertEqual(saved, page)

    try await store.retainCatalogLibraries(["other"], access: owner, section: .books)
    do {
      _ = try await cache.read(at: 0)
      XCTFail("Read a page after losing book access")
    } catch is CancellationError {}
    do {
      _ = try await cache.storedPages()
      XCTFail("Searched OCR after losing book access")
    } catch is CancellationError {}
    do {
      try await cache.write(page, at: 1)
      XCTFail("Saved a late scan after losing book access")
    } catch is CancellationError {}
    try await store.retainCatalogLibraries(["coast"], access: owner, section: .books)
    let late = try await cache.read(at: 1)
    XCTAssertNil(late)
  }

  func testScanEvictionOnlyTouchesRegularPageRecordsAndHonorsBothLimits() throws {
    let directory = temporaryFixtureURL()
    let files = FileManager.default
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let prefix = String(repeating: "a", count: 64) + "-"
    let pages = (0...4).map { directory.appendingPathComponent(prefix + String($0)) }
    let other = ["metadata", "a.cover", prefix + "-1", prefix + "03", prefix + "4.tmp", prefix.uppercased() + "7",
      String(repeating: "g", count: 64) + "-0", prefix + String(repeating: "9", count: 40)]
    for name in other { try Data([8]).write(to: directory.appendingPathComponent(name)) }
    try files.createDirectory(at: pages[4], withIntermediateDirectories: false)
    try Data([1, 2]).write(to: pages[0])
    try Data([3, 4]).write(to: pages[1])
    var cache = MediaCacheFolder(at: directory, kind: .scans, limits: (6, 2))
    cache.touch(pages[0])
    try cache.store(Data([5, 6]), at: pages[2])
    XCTAssertFalse(files.fileExists(atPath: pages[1].path))
    XCTAssertEqual(try Data(contentsOf: pages[0]), Data([1, 2]))
    try cache.store(Data([1, 2, 3, 4, 5]), at: pages[2])
    XCTAssertFalse(files.fileExists(atPath: pages[0].path))
    XCTAssertEqual(try Data(contentsOf: pages[2]).count, 5)
    try cache.store(Data(repeating: 0, count: 7), at: pages[3])
    XCTAssertFalse(files.fileExists(atPath: pages[3].path))
    XCTAssertTrue(files.fileExists(atPath: pages[4].path))
    for name in other { XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(name)), Data([8])) }
  }

  func testClearedScanFolderRecoversWithoutUsingAnOldIndex() async throws {
    let store = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(store)
    var item = book()
    item.revision = "A"
    let cache = try XCTUnwrap(ScanCache(item, access: owner))
    let page = ScannedPage(rotation: 0, paragraphs: ["A test page."])
    try await cache.write(page, at: 1)
    let root = try await store.readingDirectory(owner.account)
    try FileManager.default.removeItem(at: root.appendingPathComponent("Text"))
    try await cache.write(page, at: 2)
    let saved = try await cache.storedPages()
    XCTAssertEqual(saved, [2])
    let newest = try await cache.read(at: 2)
    XCTAssertEqual(newest, page)
  }

  func testReplacingAnIndexedFolderRebuildsBudgetsAndRecency() throws {
    let root = temporaryFixtureURL()
    let folder = root.appendingPathComponent("covers", isDirectory: true)
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".cover") }
    var cache = MediaCacheFolder(at: folder, kind: .covers, limits: (4, 2))
    try cache.store(Data([1]), at: file("a"))
    try cache.store(Data([2]), at: file("b"))
    try manager.moveItem(at: folder, to: root.appendingPathComponent("previous"))
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data([3, 4]).write(to: file("x"))
    try Data([5, 6]).write(to: file("a"))
    try manager.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000_000_000)],
      ofItemAtPath: file("x").path)
    try cache.store(Data([7]), at: file("z"))
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), ["a.cover", "z.cover"])
  }

  func testCoverIndexBreaksTiesByNameAndLeavesHiddenFilesAndLinksAlone() throws {
    let folder = temporaryFixtureURL()
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".cover") }
    let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    for name in ["b", "a", ".private"] {
      try Data([4]).write(to: url(name))
      try manager.setAttributes([.modificationDate: stamp], ofItemAtPath: url(name).path)
    }
    try manager.createSymbolicLink(at: url("link"), withDestinationURL: url("b"))
    var cache = MediaCacheFolder(at: folder, kind: .covers, limits: (2, 2))
    try cache.store(Data([5]), at: url("c"))
    XCTAssertThrowsError(try cache.store(Data([6]), at: url("link")))
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(),
      [".private.cover", "b.cover", "c.cover", "link.cover"])
    XCTAssertEqual(try Data(contentsOf: url("link")), Data([4]))
    XCTAssertEqual(try Data(contentsOf: url("c")), Data([5]))
  }

  func testFailedCacheInsertionPreservesValidRecords() throws {
    let folder = temporaryFixtureURL()
    let manager = FileManager.default
    let target = folder.appendingPathComponent("folder.cover", isDirectory: false)
    let existing = folder.appendingPathComponent("existing.cover")
    try manager.createDirectory(at: target, withIntermediateDirectories: true)
    var cache = MediaCacheFolder(at: folder, kind: .covers, limits: (1, 1))
    try cache.store(Data([7]), at: existing)
    XCTAssertThrowsError(try cache.store(Data([8]), at: target))
    XCTAssertEqual(try Data(contentsOf: existing), Data([7]))
    XCTAssertTrue(manager.fileExists(atPath: target.path))
  }

  func testReplacedEvictionTargetCannotBlockFutureWritesOrGrowTheCache() throws {
    let folder = temporaryFixtureURL()
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".cover") }
    var cache = MediaCacheFolder(at: folder, kind: .covers, limits: (2, 1))
    try cache.store(Data([0]), at: url("a"))
    try manager.removeItem(at: url("a"))
    try manager.createDirectory(at: url("a"), withIntermediateDirectories: false)
    XCTAssertNoThrow(try cache.store(Data([1, 2]), at: url("b")))
    XCTAssertNoThrow(try cache.store(Data([3, 4]), at: url("c")))
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: folder.path).sorted(), ["a.cover", "c.cover"])
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: url("a").path), [])
    XCTAssertEqual(try Data(contentsOf: url("c")), Data([3, 4]))
  }

  func testGuideKeepsValidUniqueDestinationsAndRevalidatesMarks() {
    var guide = BookGuide()
    guide.update(count: 10, chapters: [
      .init(page: -1, title: "Outside"),
      .init(page: 0, title: "  \n"),
      .init(page: 0, title: "Chapter \n  one "),
      .init(page: 0, title: "Duplicate"),
      .init(page: 2, title: String(repeating: "a", count: 200)),
      .init(page: 10, title: "Past the end"),
    ])
    XCTAssertEqual(guide.chapters.map(\.page), [0, 2])
    XCTAssertEqual(guide.chapters.first?.title, "Chapter one")
    XCTAssertEqual(guide.chapters.last?.title.count, 120)
    for page in [-1, 0, 3, 3, 9, 10] { guide.toggle(page) }
    XCTAssertEqual(guide.marks, [0, 9])
    guide.update(count: 2, chapters: guide.chapters)
    XCTAssertEqual(guide.marks, [0])
    XCTAssertEqual(guide.chapters.map(\.page), [0])
    guide.update(count: -1, chapters: [])
    XCTAssertEqual(guide, BookGuide())
  }

  func testInsertedIllustrationsMoveBookmarksAndProgressExactlyOnce() async throws {
    var guide = BookGuide()
    guide.update(count: 3, chapters: [])
    guide.toggle(0)
    guide.toggle(2)
    let storage = LibraryStorage()
    let owner = await access(storage)
    let item = book()
    try await storage.saveMediaPosition(1, item: item.id, library: item.libraryID, pageCount: 3, access: owner)
    for _ in 1...2 {
      guide.update(count: 5, chapters: [], legacyPages: [1, 3, 4])
      XCTAssertEqual(guide.marks, [1, 4])
      let restored = try await storage.restoreBookPage(item, pageCount: 5, legacyPages: [1, 3, 4], access: owner)
      XCTAssertEqual(restored, 3)
    }
  }

  func testGuideAndAppearanceSurviveRelaunchWithAccountAndLibraryIsolation() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let first = await access(storage)
    var guide = BookGuide()
    guide.update(count: 42, chapters: [.init(page: 2, title: "Chapter one")])
    guide.toggle(41)
    let preference = ReaderPreferences(mode: .reader, theme: .dark, face: .sans, spacing: .open, size: 25)
    try await storage.saveBookGuide(guide, for: book(), access: first)
    try await storage.saveReaderPreferences(preference, access: first)

    let reopened = try LibraryStorage(directory: directory)
    let owner = await access(reopened)
    let other = await access(reopened, account: String(repeating: "b", count: 64))
    let restored = try await BookGuide.load(book(), access: owner)
    let anotherShelf = try await BookGuide.load(book("another-shelf"), access: owner)
    let otherAccount = try await BookGuide.load(book(), access: other)
    let style = try await reopened.readerPreferences(owner)
    let defaults = try await reopened.readerPreferences(other)
    XCTAssertEqual(restored, guide)
    XCTAssertEqual(anotherShelf, BookGuide())
    XCTAssertEqual(otherAccount, BookGuide())
    XCTAssertEqual(style, preference)
    XCTAssertEqual(defaults.mode, .original)
    try await checkErasure(owner)
  }

  func testUnreadableGuideIsDistinctFromMissingBookmarks() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let owner = await access(storage)
    let item = book()
    var guide = try await BookGuide.load(item, access: owner)
    XCTAssertEqual(guide, BookGuide())
    guide.update(count: 5, chapters: [])
    guide.toggle(3)
    try await storage.saveBookGuide(guide, for: item, access: owner)
    let file = directory.appendingPathComponent(owner.account + ".reading")
      .appendingPathComponent(storageKey([try XCTUnwrap(item.libraryID), item.id]) + ".json")
    let original = try Data(contentsOf: file)
    let limit = original + Data(repeating: 32, count: 524_288 - original.count)
    try limit.write(to: file)
    let atLimit = try await BookGuide.load(item, access: owner)
    XCTAssertEqual(atLimit.marks, [3])
    for invalid in [Data(), Data("{".utf8), limit + Data([32])] {
      try invalid.write(to: file)
      do {
        _ = try await BookGuide.load(item, access: owner)
        XCTFail("A failed guide read must not supply an empty guide for an outline rewrite.")
      } catch {
        XCTAssertEqual(try Data(contentsOf: file), invalid)
      }
    }
    try original.write(to: file)
    let recovered = try await BookGuide.load(item, access: owner)
    XCTAssertEqual(recovered.marks, [3])
  }

  func testInMemoryReaderRetirementRejectsLateWritesAndErasesPrivateState() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    var guide = BookGuide()
    guide.update(count: 2, chapters: [])
    guide.toggle(1)
    try await storage.saveBookGuide(guide, for: book(), access: owner)
    try await storage.saveReaderPreferences(ReaderPreferences(theme: .dark), access: owner)
    try await checkErasure(owner)
  }

  private func checkErasure(_ owner: CatalogSnapshotAccess) async throws {
    let storage = owner.storage
    try await storage.retire(account: owner.account, erase: true)
    let next = await access(storage)
    do {
      try await storage.saveReaderPreferences(ReaderPreferences(theme: .light), access: owner)
      XCTFail("Stale reader changed another session")
    } catch is CancellationError {}
    let guide = try await storage.bookGuide(book(), access: next)
    let style = try await storage.readerPreferences(next)
    XCTAssertEqual(guide, BookGuide())
    XCTAssertEqual(style, ReaderPreferences())
  }
}
