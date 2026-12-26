import Foundation
import zlib

struct BookArchive: Sendable {
  private struct Entry: Sendable {
    let offset: Int
    let method: Int
    let compressed: Int
    let size: Int
    let checksum: Int
  }

  private let url: URL
  private let directoryOffset: Int
  private let entries: [String: Entry]
  var paths: [String] { Array(entries.keys) }

  static func validate(_ url: URL, format: String) throws {
    let archive = try Self(url)
    switch format.lowercased() {
    case "epub": _ = try EPUBBook.read(archive, firstChapterOnly: true)
    case "cbz", "zip": try ComicBook.validate(archive)
    default: throw ClientError.invalidResponse
    }
  }

  init(_ url: URL) throws {
    try Task.checkCancellation()
    guard url.isFileURL else { throw ClientError.invalidResponse }
    try MediaDownload.checkSize(url)
    self.url = url
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let length = try file.seekToEnd()
    guard length >= 22, length <= UInt64(MediaDownload.maximumBytes) else {
      throw ClientError.invalidResponse
    }
    let start = max(0, Int(length) - 22 - Int(UInt16.max))
    let tail = try file.bytes(at: start, count: Int(length) - start)
    guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
      tail.zip32($0) == 0x06054b50 && $0 + 22 + tail.zip16($0 + 20) == tail.count
    }) else { throw ClientError.invalidResponse }
    let count = tail.zip16(end + 10)
    let size = tail.zip32(end + 12)
    directoryOffset = tail.zip32(end + 16)
    guard tail.zip32(end + 4) == 0, tail.zip16(end + 8) == count,
      (1...10_000).contains(count), (46...4_194_304).contains(size),
      directoryOffset + size == start + end
    else { throw ClientError.invalidResponse }
    let index = try file.bytes(at: directoryOffset, count: size)
    var entries: [String: Entry] = [:]
    var cursor = 0
    for _ in 0..<count {
      try Task.checkCancellation()
      guard cursor + 46 <= size, index.zip32(cursor) == 0x02014b50,
        index.zip16(cursor + 8) & 0x41 == 0, index.zip16(cursor + 34) == 0
      else { throw ClientError.invalidResponse }
      let nameLength = index.zip16(cursor + 28)
      let nameEnd = cursor + 46 + nameLength
      let next = nameEnd + index.zip16(cursor + 30) + index.zip16(cursor + 32)
      guard next <= size, (1...1_024).contains(nameLength),
        let path = String(data: index[cursor + 46..<nameEnd], encoding: .utf8),
        !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
        !path.contains("\0"), entries[path] == nil
      else { throw ClientError.invalidResponse }
      let segments = path.split(separator: "/")
      guard !segments.contains(".."), !segments.contains(".") else { throw ClientError.invalidResponse }
      let entry = Entry(
        offset: index.zip32(cursor + 42), method: index.zip16(cursor + 10),
        compressed: index.zip32(cursor + 20), size: index.zip32(cursor + 24),
        checksum: index.zip32(cursor + 16))
      guard entry.offset + 30 + nameLength + entry.compressed <= directoryOffset else {
        throw ClientError.invalidResponse
      }
      if !path.hasSuffix("/") { entries[path] = entry }
      cursor = next
    }
    guard cursor == size else { throw ClientError.invalidResponse }
    self.entries = entries
  }

  func data(_ path: String, limit: Int) throws -> Data {
    try Task.checkCancellation()
    guard let entry = entries[path], entry.size > 0, entry.size <= limit,
      entry.compressed > 0, entry.compressed <= limit, entry.method == 0 || entry.method == 8
    else { throw ClientError.invalidResponse }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let header = try file.bytes(at: entry.offset, count: 30)
    let nameLength = header.zip16(26)
    let payload = entry.offset + 30 + nameLength + header.zip16(28)
    guard header.zip32(0) == 0x04034b50, header.zip16(6) & 0x41 == 0,
      header.zip16(8) == entry.method, nameLength == path.utf8.count,
      payload + entry.compressed <= directoryOffset,
      try file.bytes(at: entry.offset + 30, count: nameLength).elementsEqual(path.utf8)
    else { throw ClientError.invalidResponse }
    let input = try file.bytes(at: payload, count: entry.compressed)
    let output = entry.method == 0 ? input : try input.inflated(size: entry.size)
    guard output.count == entry.size else { throw ClientError.invalidResponse }
    let checksum = output.withUnsafeBytes {
      crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count))
    }
    guard checksum == entry.checksum else { throw ClientError.invalidResponse }
    return output
  }
}

private extension FileHandle {
  func bytes(at offset: Int, count: Int) throws -> Data {
    try seek(toOffset: UInt64(offset))
    guard let data = try read(upToCount: count), data.count == count else {
      throw ClientError.invalidResponse
    }
    return data
  }
}

private extension Data {
  func zip16(_ offset: Int) -> Int {
    withUnsafeBytes { Int(UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self))) }
  }

  func zip32(_ offset: Int) -> Int {
    withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
  }

  func inflated(size: Int) throws -> Data {
    var output = Data(count: size + 1)
    var stream = z_stream()
    guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
    else { throw ClientError.invalidResponse }
    defer { inflateEnd(&stream) }
    let status = withUnsafeBytes { input in
      output.withUnsafeMutableBytes { bytes in
        stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
        stream.avail_in = uInt(input.count)
        stream.next_out = bytes.bindMemory(to: UInt8.self).baseAddress
        stream.avail_out = uInt(bytes.count)
        return inflate(&stream, Z_FINISH)
      }
    }
    guard status == Z_STREAM_END, stream.total_in == count, stream.total_out == size else {
      throw ClientError.invalidResponse
    }
    output.removeLast()
    return output
  }
}
