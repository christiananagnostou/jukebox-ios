import Foundation

struct VideoPlaylist: Sendable {
  private struct Segment: Sendable {
    let start: Int64
    let length: Int64
  }

  let manifest: Data
  private let segments: [Segment]

  init(_ data: Data) throws {
    guard data.count <= 6_000_000, let text = String(data: data, encoding: .utf8) else {
      throw ClientError.invalidResponse
    }
    let lines = text.split(whereSeparator: \.isNewline)
    guard lines.first == "#EXTM3U", lines.last == "#EXT-X-ENDLIST" else {
      throw ClientError.invalidResponse
    }
    var segments: [Segment] = []
    var longest = 0.0
    var entries = ""
    for line in lines where !line.hasPrefix("#") {
      guard segments.count < 12_000, line.utf8.count <= 4096,
        line.hasPrefix("hls1/main/\(segments.count).ts?"),
        let parts = URLComponents(string: String(line)), parts.fragment == nil,
        let values = parts.queryItems,
        let start = values.first(where: { $0.name == "runtimeTicks" })?.value.flatMap(Int64.init),
        let length = values.first(where: { $0.name == "actualSegmentLengthTicks" })?.value.flatMap(
          Int64.init),
        start >= 0, length > 0, length <= 600_000_000
      else { throw ClientError.invalidResponse }
      let seconds = Double(length) / 10_000_000
      longest = max(longest, seconds)
      entries += "#EXTINF:\(seconds),\n\(segments.count).ts\n"
      segments.append(Segment(start: start, length: length))
    }
    guard !segments.isEmpty else { throw ClientError.invalidResponse }
    let header =
      "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:\(Int(ceil(longest)))\n"
    manifest = Data((header + entries + "#EXT-X-ENDLIST\n").utf8)
    self.segments = segments
  }

  func segment(_ name: String, from playlist: URL) -> URL? {
    guard name.hasSuffix(".ts"), let index = Int(name.dropLast(3)), name == "\(index).ts",
      segments.indices.contains(index),
      var parts = URLComponents(url: playlist, resolvingAgainstBaseURL: false)
    else { return nil }
    let segment = segments[index]
    parts.percentEncodedPath =
      String(parts.percentEncodedPath.dropLast("main.m3u8".count)) + "hls1/main/" + name
    parts.queryItems =
      (parts.queryItems ?? []) + [
        URLQueryItem(name: "runtimeTicks", value: String(segment.start)),
        URLQueryItem(name: "actualSegmentLengthTicks", value: String(segment.length)),
      ]
    return parts.url
  }
}
