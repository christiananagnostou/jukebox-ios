import XCTest

@testable import JukeboxCore

@MainActor final class BookHomeTests: XCTestCase {
  private let library = MediaLibrary(id: "shelf", title: "Books", section: .books)

  func testHeroAndRecordingArriveIndependentlyOfSlowerShelves() {
    let reader = LibraryMedia(id: "read", title: "Night swim", kind: .book)
    let sound = LibraryMedia(id: "sound", title: "Low tide", kind: .audioBook, resume: 6)
    let partial: [MediaShelf: [LibraryMedia]] = [.newest: [reader], .resume: [sound]]
    let pending = BookHome(library: library, rows: partial, lists: .init(), pending: [.local, .favorites])
    XCTAssertEqual(pending.loading, [.reader, .audio, .shelves])
    XCTAssertFalse(pending.isEmpty)
    let ready = BookHome(library: library, rows: partial, lists: .init(), pending: [.favorites, .recordings])
    XCTAssertEqual(ready.book, reader)
    XCTAssertEqual(ready.audio, sound)
    XCTAssertEqual(ready.loading, [.shelves])
    let saved = BookHome(library: library, rows: partial, lists: .init(), pending: [.wanted])
    XCTAssertNil(saved.book)
    XCTAssertEqual(saved.audio, sound)
    XCTAssertEqual(saved.loading, [.reader, .shelves])
  }

  func testReadingAndAudioHaveSeparatePlacesAndPersonalShelvesStayReachable() {
    let reader = LibraryMedia(id: "a", title: "First", kind: .book, series: "Estuary", volume: 2)
    let first = LibraryMedia(id: "b", title: "Before", kind: .book, series: "Estuary", volume: 1)
    let second = LibraryMedia(id: "c", title: "Second", kind: .book)
    let wanted = LibraryMedia(id: "d", title: "Tomorrow", kind: .book)
    let sound = LibraryMedia(id: "e", title: "Dusk", kind: .audioBook, resume: 60)
    let more = LibraryMedia(id: "f", title: "Dawn", kind: .audioBook)
    let finished = LibraryMedia(id: "g", title: "Yesterday", kind: .book)
    var lists = BookLists()
    lists.toggle(wanted.id, in: .wanted)
    lists.toggle(finished.id, in: .finished)
    let rows: [MediaShelf: [LibraryMedia]] = [
      .local: [reader, second], .resume: [second, sound, finished], .wanted: [wanted],
      .favorites: [reader], .newest: [first, reader, second, wanted, finished],
      .recordings: [sound, more], .finished: [finished],
    ]
    let page = BookHome(library: library, rows: rows, lists: lists)
    XCTAssertEqual(page.book, reader)
    XCTAssertEqual(page.audio, sound)
    XCTAssertEqual(page.shelves.map(\.id), [.local, .wanted, .favorites, .recordings, .series, .finished])
    XCTAssertEqual(page.shelves.map(\.items), [[second], [wanted], [reader], [more], [first, reader], [finished]])
    XCTAssertEqual(page.shelves.map(\.query.bookTab), [.reading, .wanted, .all, .audio, .all, .finished])
    XCTAssertEqual(page.shelves.first { $0.id == .favorites }?.query.favorites, true)
    XCTAssertEqual(page.shelves.first { $0.id == .series }?.query.credit, BookCredit(role: .series, name: "Estuary"))
  }

  func testSavedBookBeatsLatestAndCompletedTitlesNeverReplaceIt() {
    let latest = LibraryMedia(id: "a", title: "Fog", kind: .book)
    let saved = LibraryMedia(id: "b", title: "Rain", kind: .book)
    var lists = BookLists()
    lists.toggle(saved.id, in: .wanted)
    let page = BookHome(library: library, rows: [.wanted: [saved], .newest: [latest, saved]], lists: lists)
    XCTAssertEqual(page.book, saved)
    XCTAssertNil(page.audio)
    XCTAssertEqual(page.shelves.map(\.items), [[latest]])
    lists.toggle(saved.id, in: .finished)
    let done = BookHome(library: library, rows: [.local: [saved], .newest: [saved], .finished: [saved]], lists: lists)
    XCTAssertNil(done.book)
    XCTAssertEqual(done.shelves.map(\.id), [.finished])
    XCTAssertTrue(BookHome(library: library, rows: [:], lists: .init()).isEmpty)
  }

  func testOnlyAudiobooksAndUnavailableDurationStillHaveAHome() {
    let recording = LibraryMedia(id: "a", title: "Tide", kind: .audioBook, resume: 14)
    let page = BookHome(library: library, rows: [.resume: [recording], .recordings: [recording]], lists: .init())
    XCTAssertNil(page.book)
    XCTAssertEqual(page.audio, recording)
    XCTAssertTrue(page.shelves.isEmpty)
    let fresh = BookHome(library: library, rows: [.recordings: [recording]], lists: .init())
    XCTAssertEqual(fresh.shelves.first?.query.bookTab, .audio)
  }

  func testWarmHomeReusesAllFourPagesAndLocalProgressOnlyFetchesTheChangedList() async throws {
    let http = ScriptedHTTP { request in
      if request.url?.lastPathComponent == "UserViews" {
        return HTTPReply(data: Data(#"{"Items":[{"Id":"shelf","Type":"UserView","CollectionType":"books","Name":"Books"}]}"#.utf8), status: 200)
      }
      let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
      if query.contains(.init(name: "IncludeItemTypes", value: "Book")) || query.contains(.init(name: "Ids", value: "a")) {
        return HTTPReply(data: Data(#"{"Items":[{"Id":"a","Type":"Book","Name":"Rain"}],"TotalRecordCount":1}"#.utf8), status: 200)
      }
      return HTTPReply(data: Data(#"{"Items":[],"TotalRecordCount":0}"#.utf8), status: 200)
    }
    let catalog = try JellyfinClient(
      connection: Connection(server: ServerAddress("https://example.test"), userID: "test", username: "Sample"),
      token: "fixture", deviceID: "demo", transport: http)
    let space = MediaSpace(section: .books, service: catalog)
    await space.open()
    let root = try XCTUnwrap(space.selected)
    XCTAssertEqual(space.bookRequests.map(\.shelf), [.resume, .favorites, .recordings, .newest])
    await space.prepareBooks(space.bookRequests)
    let page = space.bookHome(in: root)
    let book = try XCTUnwrap(page.book)
    let cold = await http.requests.count
    XCTAssertEqual(cold, 5)
    await space.prepareBooks(space.bookRequests)
    let warm = await http.requests.count
    XCTAssertEqual(warm, cold)
    XCTAssertEqual(space.bookHome(in: root), page)
    space.setLocalPosition(7, for: book, pageCount: 33)
    await space.prepareBooks(space.bookRequests)
    let changed = await http.requests.count
    XCTAssertEqual(changed, cold + 1)
    XCTAssertEqual(space.shelfItems(.local).map(\.id), [book.id])
    XCTAssertEqual(space.localPlace(for: book)?.bookProgress?.pageLabel, "Page 8 of 33")
  }
}
