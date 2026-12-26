import XCTest

@testable import JukeboxCore

func musicViews(_ name: String) -> [String: Any] {
  ["Items": [
    ["Id": "music", "Name": name, "Type": "CollectionFolder", "CollectionType": "music"]
  ]]
}

func query(_ request: URLRequest) -> [String: String] {
  let fields = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
  return Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.value ?? "") })
}

extension XCTestCase {
  @MainActor func hold(
    _ path: String, on http: ScriptedHTTP, file: StaticString = #filePath, line: UInt = #line,
    _ read: @MainActor @escaping () async -> Void
  ) async -> Task<Void, Never> {
    await http.holdNext(path)
    let task = Task { await read() }
    for _ in 0..<1000 {
      if await http.waiting { return task }
      await Task.yield()
    }
    XCTFail("\(path) never started", file: file, line: line)
    return task
  }

  @MainActor func access(
    _ storage: LibraryStorage, account: String = String(repeating: "a", count: 64)
  ) async -> CatalogSnapshotAccess {
    CatalogSnapshotAccess(storage: storage, account: account, lease: await storage.lease(account: account))
  }
}

func waitForCatalogHold(
  attempts: Int, interval: Duration = .milliseconds(5),
  file: StaticString = #filePath, line: UInt = #line,
  _ held: @Sendable () async -> Bool
) async throws {
  for _ in 0..<attempts {
    if await held() { return }
    try await Task.sleep(for: interval)
  }
  XCTFail("Request did not reach its hold", file: file, line: line)
  throw ClientError.unavailable
}
