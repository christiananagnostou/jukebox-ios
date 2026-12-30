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

  func testOriginalZoomScalesWithViewportAndLoadsPreZoomBookmarks() throws {
    let data = Data(#"{"pageCount":3,"marks":[1],"chapters":[],"pdfZoom":{"trim":{}},"pdfColors":{"paper":0,"ink":16777215,"dim":0},"epub":{}}"#.utf8)
    let old = try JSONDecoder().decode(BookGuide.self, from: data)
    XCTAssertEqual(old.marks, [1])
    XCTAssertEqual(PDFZoom.page.scale(fit: 0.5, width: 1.5, maximum: 4), 0.5)
    XCTAssertEqual(PDFZoom.width.scale(fit: 0.5, width: 1.5, maximum: 4), 1.5)
    XCTAssertEqual(PDFZoom.magnification(2).scale(fit: 0.5, width: 1.5, maximum: 4), 1)
    XCTAssertEqual(PDFZoom.magnification(2).scale(fit: 1.25, width: 1.5, maximum: 4), 2.5)
    XCTAssertEqual(PDFZoom.magnification(20).scale(fit: 1, width: 2, maximum: 4), 4)
    XCTAssertEqual(PDFZoom.magnification(-1).scale(fit: 1, width: 2, maximum: 4), 1)
  }

  func testPDFMarginFitRetainsFoliosAndIgnoresBlankOrDarkPages() {
    func detect(_ pixels: [UInt8]) -> CGRect {
      pixels.withUnsafeBufferPointer { PDFMargins.content($0, width: 100, height: 120) }
    }
    var pixels = [UInt8](repeating: 238, count: 12_000)
    XCTAssertEqual(detect(pixels), .unitPage)
    XCTAssertEqual(detect([UInt8](repeating: 44, count: pixels.count)), .unitPage)
    for y in 20..<95 {
      for x in 16..<91 { pixels[y * 100 + x] = 50 }
    }
    pixels[114 * 100 + 50] = 73
    let rect = detect(pixels)
    XCTAssertEqual(rect.minX, 0.142, accuracy: 0.001)
    XCTAssertEqual(rect.maxX, 0.928, accuracy: 0.001)
    XCTAssertLessThan(rect.minY, 20.0 / 120)
    XCTAssertGreaterThan(rect.maxY, 115.0 / 120)
    XCTAssertGreaterThan(PDFZoom.trim.scale(fit: 1, width: 1 / rect.width, maximum: 8), 1.2)
    pixels[0] = 0
    XCTAssertEqual(detect(pixels).origin, .zero)
  }

  func testCropAccountsForPageRotationAndOriginalCropOffset() {
    let box = CGRect(x: 10, y: 15, width: 400, height: 600)
    let content = CGRect(x: 0.125, y: 0.25, width: 0.75, height: 0.625)
    let translation = CGAffineTransform(translationX: -10, y: -15)
    XCTAssertEqual(PDFMargins.crop(content, within: box, transform: translation),
      CGRect(x: 60, y: 90, width: 300, height: 375))
    let quarterTurn = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -15, ty: 410)
    XCTAssertEqual(PDFMargins.crop(content, within: box, transform: quarterTurn),
      CGRect(x: 110, y: 90, width: 250, height: 450))
    XCTAssertEqual(PDFMargins.crop(.unitPage, within: box, transform: quarterTurn), box)
    XCTAssertEqual(PDFZoom.trimmedMagnification(2).scale(fit: 0.5, width: 1.5, maximum: 4), 3)
  }

  func testScrubSlowsContinuouslyAndVerticalMovementPreservesTheTarget() {
    var drag = PageScrub(page: 125, count: 1_000, x: 25, width: 200)
    drag.move(x: 86, lift: 4)
    XCTAssertEqual(drag.page, 430)
    var previous = Int.max
    for lift in stride(from: 5.0, through: 35, by: 6) {
      drag.move(x: 86, lift: lift)
      XCTAssertEqual(drag.precision, (lift - 5) / 30, accuracy: 0.0001)
      XCTAssertEqual(drag.page, 430)
      var sample = drag
      sample.move(x: 158, lift: lift)
      XCTAssertLessThan(sample.page, previous)
      previous = sample.page
    }
    for x in 87...158 { drag.move(x: Double(x), lift: 35) }
    XCTAssertEqual(drag.page, 436)
    drag.move(x: 146, lift: 110)
    XCTAssertEqual(drag.precision, 1)
    XCTAssertEqual(drag.page, 435)
    drag.move(x: 146, lift: 0)
    XCTAssertEqual(drag.page, 435)
    drag.move(x: 200, lift: 0)
    XCTAssertEqual(drag.page, 999)
    drag.move(x: 0, lift: 0)
    XCTAssertEqual(drag.page, 0)
  }

  func testScrubClampsBothEndsAndKeepsTheThumbUnderAnOffCenterPress() {
    var drag = PageScrub(page: 0, count: 1_000, x: 10, width: 180)
    XCTAssertEqual(drag.page, 0)
    drag.move(x: 220, lift: 0)
    XCTAssertEqual(drag.page, 999)
    drag.move(x: 220, lift: 110)
    drag.move(x: 208, lift: 110)
    XCTAssertEqual(drag.page, 998)
    drag.move(x: 208, lift: 0)
    drag.move(x: -30, lift: 0)
    XCTAssertEqual(drag.page, 0)
    XCTAssertEqual(PageScrub(page: 0, count: 3, x: 80, width: 160).page, 1)
  }

  func testReaderHistoryBackSkipsCurrentPageAndPopsWithoutAddingReturnTrips() {
    var history = ReaderHistory()
    history.record(7)
    history.record(7)
    history.record(56)
    history.record(89)
    XCTAssertEqual(history.previous(from: 89), 56)
    XCTAssertEqual(history.back(from: 89), 56)
    XCTAssertEqual(history.back(from: 56), 7)
    XCTAssertNil(history.back(from: 7))
    for page in 0..<150 { history.record(page) }
    for page in (50..<150).reversed() { XCTAssertEqual(history.back(from: 150), page) }
    XCTAssertNil(history.previous(from: 150))
  }

  func testReaderHistoryMenuRetainsVisitOrderAndPopsInterveningLocations() throws {
    var history = ReaderHistory()
    for page in [4, 9, 4, 12] { history.record(page) }
    let entries = history.entries(from: 12)
    XCTAssertEqual(entries.map(\.page), [4, 9, 4])
    XCTAssertEqual(history.entries(from: 4).map(\.page), [12, 9])
    XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
    let middle = try XCTUnwrap(entries.dropFirst().first)
    XCTAssertEqual(history.back(from: 12, to: middle), 9)
    XCTAssertEqual(history.entries(from: 9).map(\.page), [4])
    XCTAssertNil(history.back(from: 9, to: try XCTUnwrap(entries.first)))
    XCTAssertEqual(history.back(from: 9), 4)
    XCTAssertTrue(history.entries(from: 4).isEmpty)

    for page in [2, 8, 2, 10] { history.record(page) }
    let oldest = try XCTUnwrap(history.entries(from: 10).last)
    XCTAssertEqual(history.back(from: 10, to: oldest), 2)
    XCTAssertNil(history.previous(from: 2))
  }

  func testExistingPresetsExposeTheirAdjustmentsWithoutRecoloringSavedBooks() {
    let pairs: [(PDFColors, PDFColors)] = [
      (.init(paper: 0xf6e7c7, ink: 0x37281e), .parchment),
      (.init(paper: 0xe1ebdb, ink: 0x213c32), .sage),
      (.init(paper: 0xe5ebf1, ink: 0x213348), .mist),
      (.init(paper: 0x202833, ink: 0xd3e2ed), .slate),
      (.init(paper: 0x302a26, ink: 0xeee1cc), .dusk),
      (.init(paper: 0x19120e, ink: 0xf6c48a, dim: 0.14), .night),
      (.init(paper: 0x120800, ink: 0xffad00, dim: 0.12), .amber),
      (.init(paper: 0, ink: 0xd6d6d6), .black),
    ]
    for (old, new) in pairs {
      XCTAssertEqual(old.editablePreset, new)
      XCTAssertEqual(new.editablePreset, new)
      XCTAssertTrue(new.warmth != nil || new.contrastAdjustment != nil)
      for shift in [0, 8, 16] {
        XCTAssertEqual(old.channel(old.paper, shift), new.channel(new.paper, shift), accuracy: 1.0 / 255)
        XCTAssertEqual(old.channel(old.ink, shift), new.channel(new.ink, shift), accuracy: 1.0 / 255)
      }
      var custom = old
      custom.warmth = 0.31
      XCTAssertEqual(custom.editablePreset, custom)
    }
  }

  func testPDFColorContrastAndNightBrightness() throws {
    for palette in [PDFColors.original, .parchment, .sage, .mist, .slate, .dusk, .night, .amber, .black] {
      XCTAssertGreaterThanOrEqual(palette.contrast, 4.5)
    }
    XCTAssertEqual(PDFColors.amber.channel(PDFColors.amber.paper, 0), 0)
    XCTAssertEqual(PDFColors.amber.channel(PDFColors.amber.ink, 0), 0)
    let old = try JSONDecoder().decode(PDFColors.self, from: Data(#"{"paper":16777215,"ink":0,"dim":0}"#.utf8))
    XCTAssertEqual(old, .original)
    var warmed = PDFColors.sage
    warmed.warmth = 0.6
    XCTAssertEqual(warmed.channel(warmed.paper, 16), PDFColors.sage.channel(warmed.paper, 16))
    XCTAssertLessThan(warmed.channel(warmed.paper, 0), PDFColors.sage.channel(warmed.paper, 0))
    for palette in [PDFColors.sage, .night] {
      var adjusted = palette
      adjusted.contrastAdjustment = -0.3
      XCTAssertLessThan(adjusted.contrast, palette.contrast)
      adjusted.contrastAdjustment = 0.3
      XCTAssertGreaterThan(adjusted.contrast, palette.contrast)
    }
    XCTAssertLessThan(PDFColors.night.luminance(PDFColors.night.paper), 0.02)
    XCTAssertLessThan(PDFColors.night.channel(PDFColors.night.ink, 0),
      PDFColors.night.channel(PDFColors.night.ink, 16))
    XCTAssertEqual(PDFColors(paper: 0x443322, ink: 0x443322).contrast, 1)
  }

  func testSharedReaderPresetsKeepExistingSelectionsAndResetOnlyAdjustments() throws {
    var settings = ReaderPreferences(mode: .reader, theme: .dark, size: 23)
    XCTAssertEqual(settings.preset, .black)
    settings.theme = .light
    XCTAssertEqual(settings.preset, .original)
    var seen = [PDFColors]()
    for preset in ReaderPreset.allCases {
      settings.select(preset)
      XCTAssertEqual(settings.preset, preset)
      XCTAssertEqual(settings.mode, .reader)
      XCTAssertEqual(settings.size, 23)
      if preset == .system {
        XCTAssertEqual(settings.theme, .system)
        XCTAssertNil(settings.pageColors)
        continue
      }
      let colors = try XCTUnwrap(preset.colors)
      XCTAssertFalse(seen.contains(colors))
      seen.append(colors)
      XCTAssertGreaterThanOrEqual(colors.contrast, 4.5)
      settings.pageColors = colors
      settings.pageColors?.dim = 0.16
      XCTAssertEqual(settings.preset, preset)
      XCTAssertEqual(settings.pageColors?.baseline, colors)
    }
    XCTAssertEqual(seen.count, 9)
    let custom = PDFColors(paper: 0xffeedd, ink: 0x222222)
    settings.pageColors = custom
    settings.pageColors?.warmth = 0.4
    XCTAssertNil(settings.preset)
    XCTAssertEqual(settings.pageColors?.baseline, custom)
  }

  func testPreLayoutReadingPreferencesSurviveUpgradeAndNextSave() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let owner = await access(storage)
    let folder = try await storage.readingDirectory(owner.account)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("preferences.json")
    let legacy = Data(#"{"mode":"Reader","theme":"Dark","face":"Sans","spacing":"Open","size":25}"#.utf8)
    try legacy.write(to: file)

    var restored = try await storage.readerPreferences(owner)
    let prior = ReaderPreferences(mode: .reader, theme: .dark, face: .sans, spacing: .open, size: 25)
    XCTAssertEqual(restored, prior)
    XCTAssertEqual(try Data(contentsOf: file), legacy)

    restored.zoom = .trim
    try await storage.saveReaderPreferences(restored, access: owner)
    let reopened = try LibraryStorage(directory: directory)
    let saved = try await reopened.readerPreferences(access(reopened))
    var expected = prior
    expected.zoom = .trim
    XCTAssertEqual(saved, expected)
  }

  func testMalformedReaderSettingsAreNotTreatedAsMissingLayoutOptions() throws {
    let data = try JSONEncoder().encode(ReaderPreferences())
    var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    for key in ["zoom", "flow", "pageColors", "size"] {
      let original = fields.updateValue("invalid", forKey: key)
      let changed = try JSONSerialization.data(withJSONObject: fields)
      XCTAssertThrowsError(try JSONDecoder().decode(ReaderPreferences.self, from: changed), key)
      fields[key] = original
    }
  }

  func testExplicitNullsOnlyRoundTripAtKnownOptionalReaderFields() throws {
    for colors in [nil, PDFColors.original] {
      let value = ReaderPreferences(pageColors: colors)
      let data = try JSONEncoder().encode(value)
      var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
      if var saved = fields["pageColors"] as? [String: Any] {
        saved["warmth"] = NSNull()
        saved["contrastAdjustment"] = NSNull()
        fields["pageColors"] = saved
      } else {
        fields["pageColors"] = NSNull()
      }
      let bytes = try JSONSerialization.data(withJSONObject: fields)
      XCTAssertEqual(try ReaderPreferences(restoring: bytes), value)
    }
  }

  func testUnreadableReadingPreferencesSurviveOrdinaryEditsByteForByte() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let preferences = ReaderPreferences(theme: .dark, pageColors: .night, zoom: .trim)
    try await storage.saveReaderPreferences(preferences, access: owner)
    let folder = try await storage.readingDirectory(owner.account)
    let file = folder.appendingPathComponent("preferences.json")
    let data = try Data(contentsOf: file)
    let limit = data + Data(repeating: 32, count: 4096 - data.count)
    try limit.write(to: file)
    let restored = try await storage.readerPreferences(owner)
    XCTAssertEqual(restored, preferences)
    let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var flow = try XCTUnwrap(fields["flow"] as? [String: Any])
    var misplaced = flow
    misplaced["pageColors"] = NSNull()
    flow["columns"] = 2
    var invalid = [Data(), Data("{".utf8), limit + Data([32])]
    for value in [ReaderPreferences(zoom: .magnification(-1)),
                  ReaderPreferences(zoom: .trimmedMagnification(0)),
                  ReaderPreferences(pageColors: PDFColors(paper: 0, ink: 0)),
                  ReaderPreferences(pageColors: PDFColors(ink: 0x1000000)),
                  ReaderPreferences(pageColors: PDFColors(dim: 0.46)),
                  ReaderPreferences(pageColors: PDFColors(warmth: 1.01)),
                  ReaderPreferences(pageColors: PDFColors(contrastAdjustment: -0.51))] {
      invalid.append(try JSONEncoder().encode(value))
      do {
        try await storage.saveReaderPreferences(value, access: owner)
        XCTFail("Stored an unsupported reader setting")
      } catch ClientError.invalidResponse {}
      XCTAssertEqual(try Data(contentsOf: file), limit)
    }
    let changes: [(String, Any)] = [
      ("theme", "Future"), ("size", 31), ("zoom", NSNull()), ("version", 2), ("flow", flow),
      ("warmth", NSNull()), ("flow", misplaced),
    ]
    for (key, value) in changes {
      var changed = fields
      changed[key] = value
      invalid.append(try JSONSerialization.data(withJSONObject: changed))
    }
    for bytes in invalid {
      try bytes.write(to: file)
      do {
        try await storage.saveReaderPreferences(ReaderPreferences(theme: .light), access: owner)
        XCTFail("Overwrote settings that changed after the reader opened")
      } catch is ReaderPreferences.Unreadable {}
      do {
        _ = try await storage.readerPreferences(owner)
        XCTFail("An unreadable file returned editable defaults")
      } catch is ReaderPreferences.Unreadable {}
      XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
  }

  func testReaderSettingsRejectLinkedReadingDirectory() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let folder = try await storage.readingDirectory(owner.account)
    let target = folder.deletingLastPathComponent().appendingPathComponent("other.reading", isDirectory: true)
    try await storage.saveReaderPreferences(ReaderPreferences(theme: .dark), access: owner)
    try FileManager.default.moveItem(at: folder, to: target)
    let file = target.appendingPathComponent("preferences.json")
    let original = try Data(contentsOf: file)
    try FileManager.default.createSymbolicLink(atPath: folder.path, withDestinationPath: target.path)
    do {
      _ = try await storage.readerPreferences(owner)
      XCTFail("Read another account's settings")
    } catch ClientError.invalidResponse {}
    do {
      try await storage.saveReaderPreferences(ReaderPreferences(), access: owner)
      XCTFail("Saved through a linked directory")
    } catch ClientError.invalidResponse {}
    do {
      try await storage.resetReaderPreferences(owner)
      XCTFail("Reset through a linked directory")
    } catch ClientError.invalidResponse {}
    XCTAssertEqual(try Data(contentsOf: file), original)
  }

  func testReaderResetLeavesLinkedFilesUntouched() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let folder = try await storage.readingDirectory(owner.account)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("preferences.json")
    let target = folder.appendingPathComponent("another-file")
    let original = Data("Unrelated".utf8)
    try original.write(to: target)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
    do {
      try await storage.resetReaderPreferences(owner)
      XCTFail("Reset replaced a linked file")
    } catch ClientError.invalidResponse {}
    XCTAssertEqual(try Data(contentsOf: target), original)
    XCTAssertTrue(try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
  }

  func testExplicitReaderResetRequiresCurrentAccessAndKeepsBookmarksAndProgress() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let item = book()
    var guide = BookGuide()
    guide.update(count: 7, chapters: [])
    guide.toggle(3)
    try await storage.saveBookGuide(guide, for: item, access: owner)
    try await storage.saveMediaPosition(5, item: item.id, library: item.libraryID, pageCount: 7, access: owner)
    let folder = try await storage.readingDirectory(owner.account)
    let file = folder.appendingPathComponent("preferences.json")
    let original = Data("{".utf8)
    try original.write(to: file)
    let next = await access(storage)
    do {
      try await storage.resetReaderPreferences(owner)
      XCTFail("A retired reader replaced another session’s saved settings")
    } catch is CancellationError {}
    XCTAssertEqual(try Data(contentsOf: file), original)
    try await storage.resetReaderPreferences(next)
    let reset = try await storage.readerPreferences(next)
    XCTAssertEqual(reset, ReaderPreferences())
    let edited = ReaderPreferences(theme: .amber)
    try await storage.saveReaderPreferences(edited, access: next)
    let current = try await storage.readerPreferences(next)
    let marks = try await storage.bookGuide(item, access: next)
    let page = try await storage.restoreBookPage(item, pageCount: 7, access: next)
    XCTAssertEqual(current, edited)
    XCTAssertEqual(marks, guide)
    XCTAssertEqual(page, 5)
  }

  func testSharedReaderSettingsRoundTripAcrossFormats() throws {
    var preferences = ReaderPreferences()
    preferences.pageColors = .night
    preferences.zoom = .trim
    preferences.size = 24
    preferences.flow.layout = .simple
    preferences.flow.margins = .narrow
    preferences.flow.justified = true
    preferences.flow.hyphenate = true
    preferences.flow.paragraphs = .open
    let restored = try JSONDecoder().decode(ReaderPreferences.self, from: JSONEncoder().encode(preferences))
    XCTAssertEqual(restored, preferences)
    XCTAssertEqual(restored.zoom, .trim)
    XCTAssertEqual(restored.epubSettings.type.size, 24)
    XCTAssertEqual(restored.epubSettings.colors, .night)
    XCTAssertEqual(restored.epubSettings.layout, .simple)
    XCTAssertEqual(restored.epubSettings.margins, .narrow)
    XCTAssertTrue(restored.epubSettings.justified)
    XCTAssertTrue(restored.epubSettings.hyphenate)
    XCTAssertEqual(restored.flow.paragraphScale, 1.2)
    XCTAssertEqual(restored.epubSettings.type.flow, restored.flow)
    XCTAssertEqual(ReaderPreferences().zoom, .page)
  }

  func testGuideAndAppearanceSurviveRelaunchWithAccountAndLibraryIsolation() async throws {
    let directory = temporaryFixtureURL()
    let storage = try LibraryStorage(directory: directory)
    let first = await access(storage)
    var guide = BookGuide()
    guide.update(count: 42, chapters: [.init(page: 2, title: "Chapter one")])
    guide.toggle(41)
    var preference = ReaderPreferences(mode: .reader, theme: .dark, face: .sans, spacing: .open, size: 25)
    preference.pageColors = .night
    preference.zoom = .trim
    preference.flow.margins = .narrow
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

  func testLibraryBookmarksReadExistingGuidesAcrossDownloadedLibrariesAndRespectRevocation() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let first = book("coast")
    let second = book("reference")
    let missing = LibraryMedia(id: "missing", title: "No bookmark", kind: .book, libraryID: "coast")
    let removed = LibraryMedia(id: "removed", title: "Removed", kind: .book, libraryID: "coast")
    let fillers = (0..<MediaPage.size).map { index in
      LibraryMedia(id: "book-\(index)", title: "Book \(index)", kind: .book, libraryID: "coast")
    }
    var guide = BookGuide()
    guide.update(count: 12, chapters: [.init(page: 0, title: "First chapter")])
    guide.toggle(3)
    try await storage.saveBookGuide(guide, for: first, access: owner)
    try await storage.saveBookGuide(guide, for: removed, access: owner)
    guide.toggle(3)
    guide.toggle(8)
    try await storage.saveBookGuide(guide, for: second, access: owner)
    try await storage.saveReaderPreferences(ReaderPreferences(theme: .dark), access: owner)
    let downloads = BookDownloads(saved: (fillers + [missing, first, second]).map {
      DownloadedBook(item: $0, bytes: 1, saved: .now)
    }, access: owner, service: nil)
    let catalog = OfflineBooksCatalog(downloads: downloads)
    let libraries = try await catalog.mediaLibraries(for: .books)
    let keys = try await storage.bookGuideKeys(owner)
    XCTAssertEqual(keys.count, 3, "Ignore the preference file")
    let rows = try await LibraryBookBookmarks.load(libraries: libraries, from: catalog, access: owner)
    XCTAssertEqual(rows.map(\.library.id), ["coast", "reference"])
    XCTAssertEqual(rows.map(\.item.id), [first.id, second.id])
    XCTAssertEqual(rows.map(\.guide.marks), [Set([3]), Set([8])])
    let stored = try await storage.bookGuide(first, access: owner)
    XCTAssertEqual(stored.marks, [3], "The aggregated list must not modify a guide")
    let other = await access(storage, account: String(repeating: "b", count: 64))
    let empty = try await LibraryBookBookmarks.load(libraries: libraries, from: catalog, access: other)
    XCTAssertTrue(empty.isEmpty)
    guide.toggle(8)
    try await storage.saveBookGuide(guide, for: second, access: owner)
    let updated = try await LibraryBookBookmarks.load(libraries: libraries, from: catalog, access: owner)
    XCTAssertEqual(updated.map(\.library.id), ["coast"], "An empty guide is not a bookmarked book")
    try await storage.retainCatalogLibraries(["coast"], access: owner, section: .books)
    do {
      _ = try await LibraryBookBookmarks.load(libraries: libraries, from: catalog, access: owner)
      XCTFail("A revoked library must invalidate the collection")
    } catch is CancellationError {}
    let allowed = try await LibraryBookBookmarks.load(libraries: libraries.filter { $0.id == "coast" },
      from: catalog, access: owner)
    XCTAssertEqual(allowed.map(\.item.id), [first.id])
    try await storage.retire(account: owner.account, erase: false)
    do {
      _ = try await LibraryBookBookmarks.load(libraries: libraries, from: catalog, access: owner)
      XCTFail("A retired lease must not reveal bookmarks")
    } catch is CancellationError {}
  }

  func testBookmarkRechecksTheSavedPageAndRootWithoutChangingTheSourceLibrary() async throws {
    let storage = LibraryStorage()
    let owner = await access(storage)
    let local = book("coast")
    let other = book("reference")
    let downloads = BookDownloads(saved: [local, other].map {
      DownloadedBook(item: $0, bytes: 1, saved: .now)
    }, access: owner, service: nil)
    let space = MediaSpace(section: .books, service: OfflineBooksCatalog(downloads: downloads),
      access: owner, bookDownloads: downloads)
    await space.open()
    XCTAssertEqual(space.selected?.id, "coast")
    var guide = BookGuide()
    guide.update(count: 10, chapters: [])
    guide.toggle(3)
    for item in [local, other] { try await storage.saveBookGuide(guide, for: item, access: owner) }
    let here = try await space.resolveBookmark(.init(item: local, page: 3))
    XCTAssertTrue(here.space === space)
    let selection = LibraryBookmarkSelection(item: other, page: 3)
    let there = try await space.resolveBookmark(selection)
    XCTAssertEqual(there.book.libraryID, "reference")
    XCTAssertEqual(there.space.selected?.id, "reference")
    XCTAssertEqual(space.selected?.id, "coast")
    guide.toggle(3)
    try await storage.saveBookGuide(guide, for: other, access: owner)
    do {
      _ = try await space.resolveBookmark(selection)
      XCTFail("A removed bookmark remained openable")
    } catch ClientError.forbidden {}
    try await storage.retainCatalogLibraries(["coast"], access: owner, section: .books)
    do {
      _ = try await space.resolveBookmark(selection)
      XCTFail("A removed library remained openable")
    } catch is CancellationError {}
  }

  func testLibraryBookmarksRejectRevocationWhileCatalogPageIsPending() async throws {
    let storage = try LibraryStorage(directory: temporaryFixtureURL())
    let owner = await access(storage)
    let item = book()
    var guide = BookGuide()
    guide.update(count: 12, chapters: [])
    guide.toggle(5)
    try await storage.saveBookGuide(guide, for: item, access: owner)
    let library = MediaLibrary(id: "coast", title: "Books", section: .books)
    let http = ScriptedHTTP([(200, ["Items": [["Id": item.id, "Type": "Book", "Name": item.title]],
      "TotalRecordCount": 1])])
    let catalog = try JellyfinClient(connection: Connection(server: ServerAddress("https://fixture.test"),
      userID: "reader", username: "Reader"), token: "invented-token", deviceID: "test", transport: http)
    await http.holdNext("Items")
    let load = Task { try await LibraryBookBookmarks.load(libraries: [library], from: catalog, access: owner) }
    try await waitForCatalogHold(attempts: 200) { await http.waiting }
    try await storage.retainCatalogLibraries([], access: owner, section: .books)
    await http.release()
    do {
      _ = try await load.value
      XCTFail("A late catalog page cannot reveal bookmarks from a revoked library")
    } catch is CancellationError {}
    let requests = await http.requests
    XCTAssertEqual(requests.count, 1, "Do not hydrate details after revocation")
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
