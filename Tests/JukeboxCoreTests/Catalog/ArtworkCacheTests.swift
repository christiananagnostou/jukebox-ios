import ImageIO
import XCTest

@testable import JukeboxCore

@MainActor final class ArtworkCacheTests: XCTestCase, StoreTestSupport {
  func testScrolledAwayConsumerSkipsThumbnailAndToneWorkAfterSuspension() async throws {
    let context = try XCTUnwrap(
      CGContext(
        data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    let image = try XCTUnwrap(context.makeImage())
    let output = NSMutableData()
    let writer = try XCTUnwrap(
      CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(writer))
    let png = output as Data
    let gate = ControlledSleep()
    let work = Task {
      await gate.hold()
      let bytes = await MusicCoverThumbnail.prepare(png)
      let dataTone = await ArtworkTone.extract(from: png)
      let imageTone = await ArtworkTone.extract(from: image)
      return (bytes, dataTone, imageTone)
    }
    try await wait { await gate.calls == 1 }
    work.cancel()
    await gate.releaseAll()
    let cancelled = await work.value
    XCTAssertNil(cancelled.0)
    XCTAssertNil(cancelled.1)
    XCTAssertNil(cancelled.2)
    let prepared = await MusicCoverThumbnail.prepare(png)
    let dataTone = await ArtworkTone.extract(from: png)
    let imageTone = await ArtworkTone.extract(from: image)
    XCTAssertEqual(prepared, png)
    XCTAssertGreaterThan(try XCTUnwrap(dataTone).red, 0.95)
    XCTAssertGreaterThan(try XCTUnwrap(imageTone).red, 0.95)
  }

  func testDiskRecencySurvivesRepeatedHitsReplacementsAndMultipleEvictions() throws {
    let directory = temporaryFixtureURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let files = (0..<7).map { directory.appendingPathComponent("\($0).cover") }
    var folder = MediaCacheFolder(at: directory, kind: .covers, limits: (10, 4))
    func write(_ index: Int, size: Int = 2) throws {
      try folder.store(Data(repeating: UInt8(index), count: size), at: files[index])
    }
    func contents() throws -> [String] {
      try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }
    for index in 0..<4 { try write(index) }
    for index in [1, 3, 0, 0, 5] { folder.touch(files[index]) }
    try write(4)
    XCTAssertEqual(try contents(), ["0.cover", "1.cover", "3.cover", "4.cover"])
    try write(3, size: 4)
    try write(5, size: 3)
    XCTAssertEqual(try contents(), ["3.cover", "4.cover", "5.cover"])
    try write(4, size: 9)
    XCTAssertEqual(try contents(), ["4.cover"])
    try write(6, size: 10)
    XCTAssertEqual(try contents(), ["6.cover"])
    try write(6, size: 1)
    try write(0, size: 9)
    XCTAssertEqual(try contents(), ["0.cover", "6.cover"])
    XCTAssertEqual(try Data(contentsOf: files[6]), Data([6]))
  }

  func testFirstWriteIndexesTheCurrentDirectoryAndRespectsEarlierReads() throws {
    let directory = temporaryFixtureURL()
    let disk = FileManager.default
    try disk.createDirectory(at: directory, withIntermediateDirectories: false)
    let files = (0..<4).map { directory.appendingPathComponent("\($0).cover") }
    func seed(_ index: Int) throws {
      try Data([UInt8(index)]).write(to: files[index])
      let date = Date(timeIntervalSince1970: Double(index + 1))
      try disk.setAttributes([.modificationDate: date], ofItemAtPath: files[index].path)
    }
    try seed(0)
    try seed(1)
    var cache = MediaCacheFolder(at: directory, kind: .covers, limits: (8, 3))
    cache.touch(files[0])
    cache.touch(files[0])
    try seed(2)
    try cache.store(Data([3]), at: files[3])
    XCTAssertEqual(try disk.contentsOfDirectory(atPath: directory.path).sorted(), ["0.cover", "2.cover", "3.cover"])
  }

  func testCancelledDiskWritesPreserveThePreviousCoverAndOtherAlbums() async throws {
    let directory = temporaryFixtureURL()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let existing = directory.appendingPathComponent("album.cover")
    let other = directory.appendingPathComponent("other.cover")
    try Data([1]).write(to: existing)
    for destination in [other, existing] {
      let write = Task {
        var folder = MediaCacheFolder(at: directory, kind: .covers, limits: (10, 1))
        withUnsafeCurrentTask { $0?.cancel() }
        try folder.store(Data([2]), at: destination)
      }
      do {
        try await write.value
        XCTFail("A cancelled write completed")
      } catch is CancellationError {}
      XCTAssertEqual(try Data(contentsOf: existing), Data([1]))
      XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }
  }

  func testReplacingArtworkUpdatesOrderWithoutDroppingPinnedOrVisibleCovers() {
    let cache = ArtworkCache(countLimit: 3, byteLimit: 7)
    let keys = (0..<5).map { ArtworkCache.Key(library: "a", image: "\($0)", tag: nil) }
    let display = cache.display(keys[2])
    func insert(_ index: Int, size: Int = 2) {
      let data = Data(repeating: UInt8(index), count: size)
      cache.insert(.init(data: data, tone: nil), for: keys[index], keeping: keys[0])
    }
    for index in [0, 1, 2, 1, 3] { insert(index) }
    XCTAssertEqual(cache.byteCount, 6)
    XCTAssertEqual(display.data, Data([2, 2]))
    XCTAssertEqual(cache[keys[1]]?.data, Data([1, 1]))
    insert(4, size: 5)
    XCTAssertEqual(cache.byteCount, 7)
    XCTAssertEqual(cache[keys[0]]?.data, Data([0, 0]))
    XCTAssertEqual(cache[keys[2]]?.data, display.data)
    XCTAssertNil(cache[keys[1]])
    XCTAssertNil(cache[keys[3]])
    cache.removeAll { $0 != keys[4] }
    XCTAssertNil(display.data)
    XCTAssertEqual(cache.byteCount, 5)
  }
}
