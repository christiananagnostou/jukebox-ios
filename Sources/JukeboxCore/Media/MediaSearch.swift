import Foundation

struct MediaSearchGroup: Identifiable {
  struct Hit: Identifiable {
    let id: String
    let offset: Int
  }

  let id: LibraryMedia.Kind
  let hits: [Hit]

  static func groups(for items: [LibraryMedia], in section: MediaSection) -> [Self] {
    var hits: [LibraryMedia.Kind: [Hit]] = [:]
    for (offset, item) in items.enumerated() {
      hits[item.kind, default: []].append(Hit(id: item.id, offset: offset))
    }
    return section.kinds.compactMap { kind in hits[kind].map { Self(id: kind, hits: $0) } }
  }
}

struct MediaSearchPaths: Sendable {
  struct Key: Equatable, Sendable {
    let owner: ObjectIdentifier
    let library: MediaLibrary
    let term: String
    let revision: Int
    let source: UUID?

    @MainActor init?(for request: MediaQuery, in space: MediaSpace) {
      guard !request.text.isEmpty, !request.filtered, request.library == space.selected,
        !space.offlineBooks else { return nil }
      switch space.section {
      case .movies:
        guard space.index != nil else { return nil }
        source = nil
      case .photos:
        guard let folders = space.folders else { return nil }
        source = folders.id
      case .books:
        guard let directory = space.bookDirectory else { return nil }
        source = directory.id
      }
      owner = ObjectIdentifier(space)
      library = request.library
      term = request.text
      revision = space.search.refreshToken
    }
  }

  let key: Key
  var genres: [MediaIndex.Genre] = []
  var years: [Int] = []
  var credits: [BookCredit.Role: [BookCredit]] = [:]
  var folders: [MediaFolder] = []

  var count: Int {
    genres.count + years.count + folders.count + credits.values.reduce(0) { $0 + $1.count }
  }

  @MainActor static func matching(_ key: Key, in space: MediaSpace) async throws -> Self {
    func current() -> Bool {
      guard let request = space.request(for: .search) else { return false }
      return key == Key(for: request, in: space)
    }
    guard current() else { throw CancellationError() }
    let result = try await matching(key, index: space.index, directory: space.bookDirectory,
      tree: space.folders, roots: space.libraries)
    guard !Task.isCancelled, current() else { throw CancellationError() }
    return result
  }

  @concurrent private static func matching(
    _ key: Key, index: MediaIndex?, directory: BookDirectory?, tree: PhotoFolders?, roots: [MediaLibrary]
  ) async throws -> Self {
    try Task.checkCancellation()
    var paths = Self(key: key)
    switch key.library.section {
    case .movies:
      if let index {
        paths.genres = try index.genres.filter {
          try Task.checkCancellation()
          return $0.name.localizedStandardContains(key.term)
        }
        paths.years = index.years.filter { String($0).contains(key.term) }
      }
    case .books:
      if let directory {
        for (role, names) in directory.groups {
          paths.credits[role] = try names.filter {
            try Task.checkCancellation()
            return $0.name.localizedStandardContains(key.term)
          }
        }
      }
    case .photos:
      if let tree { paths.folders = try await tree.matching(key.term, in: roots) }
    }
    return paths
  }
}
