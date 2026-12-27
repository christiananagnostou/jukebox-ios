import Foundation
import XCTest
import notify

extension JukeboxUITests {
  @MainActor func releaseListing(
    in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
  ) {
    let prefix = "--transport-ui="
    guard let flag = app.launchArguments.first(where: { $0.hasPrefix(prefix) }),
      let run = UUID(uuidString: String(flag.dropFirst(prefix.count)))
    else { return XCTFail("Missing held listing run ID", file: file, line: line) }
    let name = "dev.jukebox.ios.fixture.listing." + run.uuidString
    let released = XCTDarwinNotificationExpectation(notificationName: name + ".released")
    guard notify_post(name) == NOTIFY_STATUS_OK else {
      return XCTFail("Could not signal the held listing", file: file, line: line)
    }
    XCTAssertEqual(
      XCTWaiter.wait(for: [released], timeout: 5), .completed,
      "App did not acknowledge the held listing release", file: file, line: line)
  }
}
