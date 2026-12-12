import Foundation

struct GameFile: Identifiable, Hashable, Sendable {
  let url: URL
  let bytes: Int64?
  var id: URL { url }
  var title: String { url.deletingPathExtension().lastPathComponent }
  var format: String { url.pathExtension.uppercased() }
}

struct GameDirectory: Sendable {
  let url: URL
  let folders: [URL]
  let games: [GameFile]

  static let formats: Set<String> = ["iso", "chd", "cso", "rvz", "gcm", "pbp", "cue", "m3u"]

  @concurrent static func read(_ folder: URL) async throws -> GameDirectory {
    try Task.checkCancellation()
    guard folder.isFileURL else { throw ClientError.invalidResponse }
    let keys: Set<URLResourceKey> = [
      .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .fileSizeKey,
    ]
    let files = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
    var games: [GameFile] = []
    var folders: [URL] = []
    for url in files {
      try Task.checkCancellation()
      let values = try url.resourceValues(forKeys: keys)
      guard values.isSymbolicLink != true, values.isPackage != true else { continue }
      if values.isDirectory == true {
        folders.append(url)
      } else if values.isRegularFile == true, formats.contains(url.pathExtension.lowercased()) {
        games.append(GameFile(url: url, bytes: values.fileSize.map(Int64.init)))
      }
    }
    return GameDirectory(
      url: folder,
      folders: folders.sorted {
        $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
      },
      games: games.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
  }
}

extension GameDirectory {
  struct SearchIndex: Sendable {
    var games: [GameFile] = []
    var incomplete = false
  }

  @concurrent func subfolderIndex(maximumFolders: Int = 150, maximumFiles: Int = 5_000) async throws
    -> SearchIndex
  {
    guard maximumFolders > 0, maximumFiles > 0 else {
      return SearchIndex(incomplete: !folders.isEmpty)
    }
    var result = SearchIndex()
    var pending = Array(folders.prefix(maximumFolders))
    result.incomplete = pending.count < folders.count
    var index = 0
    while index < pending.count {
      try Task.checkCancellation()
      if result.games.count >= maximumFiles {
        result.incomplete = true
        break
      }
      let url = pending[index]
      index += 1
      do {
        let directory = try await Self.read(url)
        let games = directory.games.prefix(maximumFiles - result.games.count)
        let children = directory.folders.prefix(maximumFolders - pending.count)
        if children.count != directory.folders.count || games.count != directory.games.count {
          result.incomplete = true
        }
        pending.append(contentsOf: children)
        result.games.append(contentsOf: games)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        result.incomplete = true
      }
    }
    return result
  }
}
