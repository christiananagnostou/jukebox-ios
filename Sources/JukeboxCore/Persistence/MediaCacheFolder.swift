import Foundation
import Darwin

struct MediaCacheFolder {
  enum Kind {
    case covers, scans

    var limits: (bytes: Int, files: Int) {
      switch self {
      case .covers: (32_000_000, 512)
      case .scans: (24 * 1024 * 1024, 2_048)
      }
    }

    func contains(_ url: URL) -> Bool {
      switch self {
      case .covers: url.pathExtension == "cover"
      case .scans: ScanCache.owns(url.lastPathComponent)
      }
    }
  }

  private let kind: Kind
  private let byteLimit: Int
  private let countLimit: Int
  private let directory: URL
  private enum Phase { case trackingReads, indexed }
  private var phase = Phase.trackingReads
  private var files: [String: (size: Int, older: String?, newer: String?)] = [:]
  private var oldest: String?
  private var newest: String?
  private var bytes = 0

  init(at directory: URL, kind: Kind, limits: (bytes: Int, files: Int)? = nil) {
    self.directory = directory
    self.kind = kind
    (byteLimit, countLimit) = limits ?? kind.limits
  }

  private mutating func indexForWrite() throws {
    guard phase == .trackingReads else { return }
    let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    var saved: [(name: String, size: Int, date: Date)] = []
    for url in urls where kind.contains(url) {
      try Task.checkCancellation()
      let values = try url.resourceValues(forKeys: keys)
      guard values.isRegularFile == true, let size = values.fileSize else { continue }
      saved.append((url.lastPathComponent, size, values.contentModificationDate ?? .distantPast))
    }
    saved.sort { ($0.date, $0.name) < ($1.date, $1.name) }
    var index = Self(at: directory, kind: kind, limits: (byteLimit, countLimit))
    index.phase = .indexed
    for file in saved {
      index.record(file.name, size: file.size)
    }
    var cursor = oldest
    while let name = cursor {
      index.touch(name)
      cursor = files[name]?.newer
    }
    self = index
  }

  mutating func touch(_ url: URL) {
    touch(url.lastPathComponent)
  }

  private mutating func touch(_ name: String) {
    guard name != newest else { return }
    if let size = unlink(name) {
      record(name, size: size)
    } else if phase == .trackingReads, countLimit > 0 {
      if files.count >= countLimit, let oldest { _ = unlink(oldest) }
      record(name, size: 0)
    }
  }

  mutating func store(_ data: Data, at url: URL) throws {
    guard !data.isEmpty, data.count <= byteLimit, countLimit > 0, kind.contains(url),
      url.deletingLastPathComponent().path == directory.path else { return }
    try Task.checkCancellation()
    try indexForWrite()
    try Task.checkCancellation()
    let name = url.lastPathComponent
    let previousSize = files[name]?.size
    let countBudget = countLimit - (previousSize == nil ? 1 : 0)
    while files.count > countBudget || bytes - (previousSize ?? 0) > byteLimit - data.count {
      guard let victim = oldest == name ? files[name]?.newer : oldest else { break }
      let path = directory.appendingPathComponent(victim).path
      guard Darwin.unlink(path) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteUnknown) }
      _ = unlink(victim)
      try Task.checkCancellation()
    }
    try writeProtected(data, to: url)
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
