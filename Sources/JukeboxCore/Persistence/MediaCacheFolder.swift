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

    func contains(_ name: String) -> Bool {
      switch self {
      case .covers: name.hasSuffix(".cover") && !name.hasPrefix(".")
      case .scans: ScanCache.owns(name)
      }
    }
  }

  private let kind: Kind
  private let byteLimit: Int
  private let countLimit: Int
  private let directory: URL
  private enum Phase: Equatable {
    case trackingReads
    case indexed(device: dev_t, inode: ino_t)
  }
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

  private func metadata(at path: String) throws -> stat? {
    var info = stat()
    if lstat(path, &info) == 0 { return info }
    if errno == ENOENT { return nil }
    throw CocoaError(.fileWriteUnknown)
  }

  private mutating func indexForWrite() throws {
    let path = directory.path
    guard let info = try metadata(at: path), info.st_mode & S_IFMT == S_IFDIR else {
      throw CocoaError(.fileWriteUnknown)
    }
    let current = Phase.indexed(device: info.st_dev, inode: info.st_ino)
    guard phase != current else { return }
    let names = try FileManager.default.contentsOfDirectory(atPath: path)
    var saved: [(name: String, size: Int, date: timespec)] = []
    saved.reserveCapacity(names.count)
    for name in names where kind.contains(name) {
      try Task.checkCancellation()
      guard let file = try metadata(at: path + "/" + name), file.st_mode & S_IFMT == S_IFREG,
        file.st_flags & UInt32(UF_HIDDEN) == 0 else { continue }
      saved.append((name, Int(file.st_size), file.st_mtimespec))
    }
    saved.sort {
      ($0.date.tv_sec, $0.date.tv_nsec, $0.name) < ($1.date.tv_sec, $1.date.tv_nsec, $1.name)
    }
    var index = Self(at: directory, kind: kind, limits: (byteLimit, countLimit))
    index.phase = current
    for file in saved {
      index.record(file.name, size: file.size)
    }
    var cursor = phase == .trackingReads ? oldest : nil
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
    let name = url.lastPathComponent
    guard !data.isEmpty, data.count <= byteLimit, countLimit > 0, kind.contains(name),
      url.deletingLastPathComponent().path == directory.path else { return }
    try Task.checkCancellation()
    if let destination = try metadata(at: url.path), destination.st_mode & S_IFMT != S_IFREG {
      throw CocoaError(.fileWriteUnknown)
    }
    try indexForWrite()
    try Task.checkCancellation()
    try trim()
    try writeProtected(data, to: url)
    _ = unlink(name)
    record(name, size: data.count)
    try trim()
  }

  private mutating func trim() throws {
    while let victim = oldest, files.count > countLimit || bytes > byteLimit {
      let path = directory.appendingPathComponent(victim).path
      if let file = try metadata(at: path), file.st_mode & S_IFMT == S_IFREG,
        Darwin.unlink(path) != 0, errno != ENOENT {
        throw CocoaError(.fileWriteUnknown)
      }
      _ = unlink(victim)
    }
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
