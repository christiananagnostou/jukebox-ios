import Foundation

struct GameFile: Identifiable, Hashable, Sendable {
  let id: String
  let url: URL?
  let bytes: Int64?
  let title: String
  let format: String
  let system: String?

  init(url: URL, bytes: Int64?) {
    self.id = url.absoluteString
    self.url = url
    self.bytes = bytes
    title = url.deletingPathExtension().lastPathComponent
    format = url.pathExtension.uppercased()
    system = nil
  }

  fileprivate init(_ entry: GameCatalog.Entry, index: Int) {
    id = "game-\(index)"
    url = nil
    bytes = entry.bytes
    title = entry.title
    format = entry.format.uppercased()
    system = entry.system.isEmpty ? nil : entry.system
  }
}

struct GameCatalog: Codable, Sendable {
  static let maximumBytes = 2 * 1024 * 1024
  struct Entry: Codable, Sendable {
    let title: String
    let system: String
    let format: String
    let bytes: Int64
  }
  let version: Int
  let games: [Entry]

  static func parse(_ data: Data) throws -> GameCatalog {
    guard data.count <= maximumBytes else { throw ClientError.invalidResponse }
    let catalog = try JSONDecoder().decode(GameCatalog.self, from: data)
    guard catalog.version == 1, (1...5000).contains(catalog.games.count) else {
      throw ClientError.invalidResponse
    }
    for game in catalog.games {
      guard GameDirectory.formats.contains(game.format.lowercased()), game.bytes >= 0,
        !game.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        [game.title, game.system].allSatisfy({
          $0.utf8.count <= 512 && !$0.contains("/")
            && $0.rangeOfCharacter(from: .controlCharacters) == nil
        })
      else { throw ClientError.invalidResponse }
    }
    return catalog
  }

  @concurrent static func read(_ url: URL) async throws -> GameCatalog {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    return try parse(file.read(upToCount: maximumBytes + 1) ?? Data())
  }

  @concurrent func directory() async -> GameDirectory {
    let rows = games.enumerated().map { GameFile($1, index: $0) }.sorted {
      $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }
    return GameDirectory(url: nil, folders: [], games: rows)
  }
}

struct GameDirectory: Sendable {
  let revision = UUID()
  let url: URL?
  var title: String { url?.lastPathComponent ?? "Server collection" }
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
    let revision: UUID
    var games: [GameFile] = []
    var incomplete = false
  }

  @concurrent func subfolderIndex(maximumFolders: Int = 150, maximumFiles: Int = 5_000) async throws
    -> SearchIndex
  {
    var result = SearchIndex(revision: revision)
    guard maximumFolders > 0, maximumFiles > 0 else {
      result.incomplete = !folders.isEmpty
      return result
    }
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
