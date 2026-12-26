import XCTest

@testable import JukeboxCore

@MainActor final class BookGuideTests: XCTestCase {
  private func book(_ library: String = "coast") -> LibraryMedia {
    LibraryMedia(id: "same-book", title: "On distant shores", kind: .book, format: "pdf",
      libraryID: library)
  }

  private func access(_ storage: LibraryStorage, account: String = String(repeating: "a", count: 64))
    async -> CatalogSnapshotAccess
  {
    CatalogSnapshotAccess(storage: storage, account: account, lease: await storage.lease(account: account))
  }

  func testTextPreservesParagraphsAndHyphensAndDeclinesUnusablePages() {
    XCTAssertEqual(PDFReadingText.reflow("The  sea\nwall.\n\nA \t long-\nlived  sea\u{00ad}\nbird.\n  Wind."),
      "The sea wall.\n\nA long-lived seabird.\n\nWind.")
    XCTAssertEqual(PDFReadingText.reflow("潮水"), "潮水")
    for value in [nil, "", "\n42", "bad\u{fffd} text", String(repeating: "a", count: 65_537)] {
      XCTAssertNil(PDFReadingText.reflow(value))
    }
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

  func testGuideAndAppearanceSurviveRelaunchWithAccountAndLibraryIsolation() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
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
    let restored = await BookGuide.load(book(), access: owner)
    let anotherShelf = await BookGuide.load(book("another-shelf"), access: owner)
    let otherAccount = await BookGuide.load(book(), access: other)
    let style = try await reopened.readerPreferences(owner)
    let defaults = try await reopened.readerPreferences(other)
    XCTAssertEqual(restored, guide)
    XCTAssertEqual(anotherShelf, BookGuide())
    XCTAssertEqual(otherAccount, BookGuide())
    XCTAssertEqual(style, preference)
    XCTAssertEqual(defaults.mode, .original)
    try await checkErasure(owner)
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
