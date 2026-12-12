import Foundation

struct GameFile: Identifiable, Hashable, Sendable {
  let url: URL
  let bytes: Int64?
  var id: URL { url }
  var title: String { url.deletingPathExtension().lastPathComponent }
  var format: String { url.pathExtension.uppercased() }
}

enum GameDirectory {
  static let formats: Set<String> = ["iso", "chd", "cso", "rvz", "gcm", "pbp", "cue", "m3u"]

  static func read(_ folder: URL) async throws -> [GameFile] {
    try Task.checkCancellation()
    guard folder.isFileURL else { throw ClientError.invalidResponse }
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    var games: [GameFile] = []
    for url in files where formats.contains(url.pathExtension.lowercased()) {
      try Task.checkCancellation()
      let values = try url.resourceValues(forKeys: keys)
      guard values.isSymbolicLink != true, values.isRegularFile == true else { continue }
      games.append(GameFile(url: url, bytes: values.fileSize.map(Int64.init)))
    }
    return games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
  }
}
