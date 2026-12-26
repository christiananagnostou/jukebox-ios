import XCTest

extension XCUIElement {
  @MainActor func appears(within timeout: TimeInterval) -> Bool {
    let deadline = ProcessInfo.processInfo.systemUptime + timeout
    if exists { return true }
    let remaining = deadline - ProcessInfo.processInfo.systemUptime
    return remaining > 0 && waitForExistence(timeout: remaining)
  }
}
