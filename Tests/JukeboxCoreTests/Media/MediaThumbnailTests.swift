import XCTest

@testable import JukeboxCore

@MainActor final class MediaThumbnailTests: XCTestCase, StoreTestSupport {
  private var pdf: LibraryMedia {
    LibraryMedia(id: "coast", title: "Shores", kind: .book, format: "pdf", libraryID: "shelf",
      revision: "edition1")
  }

  private var sample: URL {
    get throws {
      try XCTUnwrap(Bundle.module.url(forResource: "shores", withExtension: "pdf", subdirectory: "Fixtures"))
    }
  }

  private func access(_ storage: LibraryStorage, name: String = "reader") async -> CatalogSnapshotAccess {
    let account = storageKey([name])
    return CatalogSnapshotAccess(storage: storage, account: account, lease: await storage.lease(account: account))
  }

  private func client(_ http: ScriptedHTTP) throws -> JellyfinClient {
    try JellyfinClient(
      connection: Connection(server: ServerAddress("https://fixture.test"), userID: "reader", username: "Demo"),
      token: "example", deviceID: "demo", transport: http)
  }

  func testTaggedCoversAndPDFRevisionsAvoidNetworkAcrossMemoryEvictionAndRelaunch() async throws {
    let url = try sample
    let book = try Data(contentsOf: url)
    let page = try await PDFCover.file(url).image()
    let cover = try XCTUnwrap(artworkPNG(page))
    func transport() -> ScriptedHTTP {
      ScriptedHTTP {
        HTTPReply(data: $0.url?.lastPathComponent == "Download" ? book : cover, status: 200)
      }
    }
    let http = transport()
    let catalog = try client(http)
    let folder = temporaryFixtureURL()
    var storage = try LibraryStorage(directory: folder)
    var owner = await access(storage)
    var supplied = pdf
    supplied.imageTag = "front"
    let photo = LibraryMedia(id: "coast", title: "Scene", kind: .photo, imageTag: "front", libraryID: "shelf")
    let samples = [pdf, supplied, photo]
    let uncached = transport()
    let baseline = try client(uncached)
    let bytes = book.count + 2 * cover.count
    var requests: [Int] = []
    var transferred: [Int] = []
    for pass in 0..<3 {
      if pass == 2 {
        storage = try LibraryStorage(directory: folder)
        owner = await access(storage)
        try await storage.retainCatalogLibraries(["music"], access: owner)
      }
      let start = await http.paths.count
      for item in samples {
        _ = try await MediaThumbnail(item: item, access: nil).load(from: baseline)
        let image = try await MediaThumbnail(item: item, access: owner).load(from: catalog)
        XCTAssertEqual(image.width, page.width)
        XCTAssertEqual(image.height, page.height)
      }
      let paths = await http.paths.dropFirst(start)
      requests.append(paths.count)
      transferred.append(paths.reduce(0) { $0 + ($1.hasSuffix("/Download") ? book.count : cover.count) })
    }
    let coldRequests = await uncached.paths.count
    XCTAssertEqual(coldRequests, 9)
    XCTAssertEqual(requests, [3, 0, 0])
    XCTAssertEqual(transferred, [bytes, 0, 0])
    var edited = pdf
    edited.revision = "edition2"
    supplied.imageTag = "revised"
    for item in [edited, supplied] {
      _ = try await MediaThumbnail(item: item, access: owner).load(from: catalog)
    }
    let paths = await http.paths
    XCTAssertEqual(paths.filter { $0.hasSuffix("/Download") }.count, 2)
    XCTAssertEqual(paths.filter { $0.hasSuffix("/Images/Primary") }.count, 3)
    let foreign = await access(storage, name: "other")
    let other = try await storage.cachedArtwork(photo.thumbnailKey, access: foreign)
    XCTAssertNil(other)
    try await storage.retainCatalogLibraries([], access: owner, section: .books)
    try await storage.retainCatalogLibraries(["shelf"], access: owner, section: .books)
    let removed = try await storage.cachedArtwork(pdf.thumbnailKey, access: owner)
    let retained = try await storage.cachedArtwork(photo.thumbnailKey, access: owner)
    XCTAssertNil(removed)
    XCTAssertEqual(retained, cover)
  }

  func testRetiredSessionsCancelledRequestsAndRevokedLibrariesRejectLateArtwork() async throws {
    let (storage, _, _) = try diskStoreContext()
    let bitmap = try await PDFCover.file(sample).image()
    let cover = try XCTUnwrap(artworkPNG(bitmap))
    let http = ScriptedHTTP { _ in HTTPReply(data: cover, status: 200) }
    let catalog = try client(http)
    var item = pdf
    item.imageTag = "front"
    for fault in ["cancel", "lease", "revoke"] {
      let owner = await access(storage)
      let request = MediaThumbnail(item: item, access: owner)
      await http.holdNext("Primary")
      let pending = Task { try await request.load(from: catalog) }
      try await wait { await http.waiting }
      switch fault {
      case "cancel": pending.cancel()
      case "lease": try await storage.retire(account: owner.account, erase: false)
      default: try await storage.retainCatalogLibraries([], access: owner, section: .books)
      }
      await http.release()
      do {
        _ = try await pending.value
        XCTFail("An obsolete response escaped \(fault).")
      } catch is CancellationError {}
      let current = await access(storage)
      let cached = try await storage.cachedArtwork(item.thumbnailKey, access: current)
      XCTAssertNil(cached)
    }
  }

  func testDownloadedPDFDoesNotNeedServerAndUnknownRevisionIsMemoryOnly() async throws {
    let (storage, _, _) = try diskStoreContext()
    let owner = await access(storage)
    let http = ScriptedHTTP(replies: [])
    let catalog = try client(http)
    let source = temporaryFixtureURL().appendingPathExtension("pdf")
    defer { try? FileManager.default.removeItem(at: source) }
    try FileManager.default.copyItem(at: sample, to: source)
    var item = pdf
    item.revision = nil
    _ = try await storage.installBook(item, staged: source, cover: nil, access: owner)
    let request = MediaThumbnail(item: item, access: owner)
    let image = try await request.load(from: catalog, remotePDF: false)
    XCTAssertEqual(max(image.width, image.height), 480)
    let cache = try await storage.cachedArtwork(item.thumbnailKey, access: owner)
    XCTAssertNil(cache)
    item.revision = "changed"
    do {
      _ = try await MediaThumbnail(item: item, access: owner).load(from: catalog, remotePDF: false)
      XCTFail("Used a stale download as the new edition’s cover.")
    } catch ClientError.unavailable {}
    let paths = await http.paths
    XCTAssertTrue(paths.isEmpty)
  }
}
