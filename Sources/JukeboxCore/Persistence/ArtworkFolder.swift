import Foundation

struct ArtworkFolder {
  private let byteLimit: Int
  private let countLimit: Int
  private let directory: URL
  private var files: [(name: String, size: Int)] = []
  private var bytes = 0

  init(at directory: URL, byteLimit: Int = 32_000_000, countLimit: Int = 512) throws {
    self.directory = directory
    self.byteLimit = byteLimit
    self.countLimit = countLimit
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    let saved = try urls.filter { $0.pathExtension == "cover" }.map {
      try ($0, $0.resourceValues(forKeys: keys))
    }
    for (url, values) in saved.sorted(by: {
      ($0.1.contentModificationDate ?? .distantPast) < ($1.1.contentModificationDate ?? .distantPast)
    }) where values.isRegularFile == true {
      record(url, size: values.fileSize ?? 0)
    }
  }

  mutating func touch(_ url: URL) {
    let name = url.lastPathComponent
    guard let index = files.firstIndex(where: { $0.name == name }) else { return }
    let file = files.remove(at: index)
    files.append(file)
  }

  mutating func store(_ data: Data, at url: URL) throws {
    guard !data.isEmpty, data.count <= byteLimit, countLimit > 0 else { return }
    let name = url.lastPathComponent
    if let index = files.firstIndex(where: { $0.name == name }) {
      try discard(index)
    }
    while files.count >= countLimit || bytes + data.count > byteLimit {
      try discard(0)
    }
    try Task.checkCancellation()
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: url, options: .atomic)
    #endif
    record(url, size: data.count)
  }

  private mutating func record(_ url: URL, size: Int) {
    files.append((url.lastPathComponent, size))
    bytes += size
  }

  private mutating func discard(_ index: Int) throws {
    do { try FileManager.default.removeItem(at: directory.appendingPathComponent(files[index].name)) }
    catch CocoaError.fileNoSuchFile {}
    bytes -= files.remove(at: index).size
  }
}
