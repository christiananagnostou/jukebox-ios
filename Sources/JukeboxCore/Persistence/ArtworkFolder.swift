import Foundation

struct ArtworkFolder {
  private let byteLimit: Int
  private let countLimit: Int
  private let directory: URL
  private var files: [String: (size: Int, older: String?, newer: String?)] = [:]
  private var oldest: String?
  private var newest: String?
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
      record(url.lastPathComponent, size: values.fileSize ?? 0)
    }
  }

  mutating func touch(_ url: URL) {
    let name = url.lastPathComponent
    guard name != newest, let size = unlink(name) else { return }
    record(name, size: size)
  }

  mutating func store(_ data: Data, at url: URL) throws {
    guard !data.isEmpty, data.count <= byteLimit, countLimit > 0 else { return }
    try Task.checkCancellation()
    let name = url.lastPathComponent
    let previousSize = files[name]?.size
    let countBudget = countLimit - (previousSize == nil ? 1 : 0)
    while files.count > countBudget || bytes - (previousSize ?? 0) > byteLimit - data.count {
      guard let victim = oldest == name ? files[name]?.newer : oldest else { break }
      do { try FileManager.default.removeItem(at: directory.appendingPathComponent(victim)) }
      catch CocoaError.fileNoSuchFile {}
      _ = unlink(victim)
      try Task.checkCancellation()
    }
    #if os(iOS)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
      try data.write(to: url, options: .atomic)
    #endif
    if previousSize != nil { _ = unlink(name) }
    record(name, size: data.count)
  }

  private mutating func record(_ name: String, size: Int) {
    if let newest { files[newest]?.newer = name } else { oldest = name }
    files[name] = (size, newest, nil)
    newest = name
    bytes += size
  }

  private mutating func unlink(_ name: String) -> Int? {
    guard let file = files.removeValue(forKey: name) else { return nil }
    if let older = file.older { files[older]?.newer = file.newer } else { oldest = file.newer }
    if let newer = file.newer { files[newer]?.older = file.older } else { newest = file.older }
    bytes -= file.size
    return file.size
  }
}
