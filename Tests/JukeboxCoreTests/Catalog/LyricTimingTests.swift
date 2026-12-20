import XCTest

@testable import JukeboxCore

final class LyricTimingTests: XCTestCase {
  private func sheet(
    offset: String, first: String = "20000000", second: String = "40000000"
  ) throws -> MusicLyrics {
    let reply = """
      {"Metadata":{"Offset":\(offset)},"Lyrics":[
        {"Text":"First step","Start":\(first)},{"Text":"Second step","Start":\(second)}
      ]}
      """
    return try XCTUnwrap(MusicLyrics.decode(Data(reply.utf8)))
  }

  func testSignedTickOffsetMovesBothSeekAndHighlightBoundaries() throws {
    for (offset, first, second) in [
      ("5000000", 1.5, 3.5), ("-5000000", 2.5, 4.5), ("1", 1.9999999, 3.9999999),
      ("null", 2.0, 4.0), ("0", 2.0, 4.0),
    ] {
      let lyrics = try sheet(offset: offset)
      XCTAssertTrue(lyrics.synchronized)
      XCTAssertEqual(lyrics.lines.map(\.seconds), [first, second])
      XCTAssertNil(lyrics.activeLine(at: first.nextDown))
      XCTAssertEqual(lyrics.activeLine(at: first)?.id, 0)
      XCTAssertEqual(lyrics.activeLine(at: second)?.id, 1)
      XCTAssertEqual(lyrics.activeLine(at: second.nextDown)?.id, 0)
    }
  }

  func testInvalidOffsetsOrStartsKeepSelectableTextWithoutActiveLines() throws {
    for lyrics in try [
      sheet(offset: String(Int64.min)), sheet(offset: String(Int64.max)),
      sheet(offset: "36000000001"), sheet(offset: "0.5"),
      sheet(offset: "1", first: "0"), sheet(offset: "-1", second: "864000000000"),
      sheet(offset: "-5000000", first: "-1"), sheet(offset: "1", first: "null"),
      sheet(offset: "-1", first: "50000000"), sheet(offset: "1", second: "40000000.5"),
      sheet(offset: "-1", second: String(Int64.max)),
    ] {
      XCTAssertFalse(lyrics.synchronized)
      XCTAssertEqual(lyrics.lines.map(\.text), ["First step", "Second step"])
      XCTAssertNil(lyrics.activeLine(at: 5))
    }
  }
}
