import Foundation

final class PickedFolder: Sendable {
  let url: URL
  private let scoped: Bool

  init(_ url: URL) {
    self.url = url
    scoped = url.startAccessingSecurityScopedResource()
  }

  deinit {
    if scoped { url.stopAccessingSecurityScopedResource() }
  }

  struct Preference: Sendable {
    private let access: CatalogSnapshotAccess

    init?(access: CatalogSnapshotAccess?, folder: MediaFolder?, retrying: Bool) {
      guard let access, folder == nil, !retrying else { return nil }
      self.access = access
    }

    func restore() async throws -> PickedFolder? {
      guard let data = try await access.storage.photoDestination(access) else { return nil }
      return try await PickedFolder.restore(data)
    }

    func save(_ folder: PickedFolder?) async throws {
      let data = try await folder?.bookmark()
      try await access.storage.savePhotoDestination(data, access: access)
    }
  }

  @concurrent static func restore(_ bookmark: Data) async throws -> PickedFolder {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark, options: [.withoutUI],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    return PickedFolder(url)
  }

  @concurrent func bookmark() async throws -> Data {
    try url.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
  }
}

extension PickedFolder {
  enum CopyResult: Equatable, Sendable { case copied, duplicate }

  static func validName(_ name: String) -> Bool {
    !name.isEmpty && !name.hasPrefix(".") && !name.hasSuffix(".")
      && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
      && !name.contains(where: { "/\\:".contains($0) })
      && name.rangeOfCharacter(from: .controlCharacters) == nil
  }

  @concurrent func makeFolder(named name: String) async throws -> URL {
    guard Self.validName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
    return try modify { directory in
      let folder = directory.appending(component: name, directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
      return folder
    }
  }

  @concurrent func importFile(_ file: URL, subfolder: String? = nil) async throws -> CopyResult {
    let source = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard file.isFileURL, Self.validName(file.lastPathComponent),
      source.isRegularFile == true, source.isSymbolicLink != true
    else { throw CocoaError(.fileReadInvalidFileName) }
    let folder: URL
    if let subfolder {
      guard Self.validName(subfolder) else { throw CocoaError(.fileWriteInvalidFileName) }
      folder = url.appending(component: subfolder, directoryHint: .isDirectory)
    } else {
      folder = url
    }
    return try modify(folder) { directory in
      let fm = FileManager.default
      let name = file.deletingPathExtension().lastPathComponent
      var destination = directory.appending(component: file.lastPathComponent)
      var suffix = 1
      while fm.fileExists(atPath: destination.path) {
        try Task.checkCancellation()
        let values = try destination.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        if values.isSymbolicLink != true, values.isRegularFile == true,
          fm.contentsEqual(atPath: file.path, andPath: destination.path)
        {
          return .duplicate
        }
        suffix += 1
        destination = directory.appending(component: "\(name) (\(suffix))")
          .appendingPathExtension(file.pathExtension)
      }
      let staged = directory.appending(component: ".\(UUID().uuidString).upload")
      do {
        try fm.copyItem(at: file, to: staged)
        try Task.checkCancellation()
        try fm.moveItem(at: staged, to: destination)
      } catch {
        try? fm.removeItem(at: staged)
        throw error
      }
      return .copied
    }
  }

  private func modify<Value>(_ directory: URL? = nil, _ body: (URL) throws -> Value) throws -> Value {
    try Task.checkCancellation()
    let target = directory ?? url
    let properties = try target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard properties.isDirectory == true, properties.isSymbolicLink != true else {
      throw CocoaError(.fileWriteNoPermission)
    }
    var error: NSError?
    var result: Result<Value, Error>?
    NSFileCoordinator().coordinate(writingItemAt: target, options: .forMerging, error: &error) { resolved in
      result = Result {
        try Task.checkCancellation()
        return try body(resolved)
      }
    }
    if let error { throw error }
    guard let result else { throw CocoaError(.fileWriteUnknown) }
    return try result.get()
  }
}
