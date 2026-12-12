import Foundation
import Observation

enum MediaSection: String, CaseIterable, Identifiable, Sendable {
  case movies = "Movies"
  case photos = "Photos"
  case books = "Books"
  case games = "Games"

  var id: Self { self }

  var symbol: String {
    switch self {
    case .movies: "film"
    case .photos: "photo.on.rectangle"
    case .books: "book"
    case .games: "gamecontroller"
    }
  }
}

struct MediaLibrary: Identifiable, Hashable, Sendable {
  let id: String
  let title: String
  let section: MediaSection
}

struct LibraryMedia: Identifiable, Hashable, Sendable {
  enum Kind: String, Sendable, CaseIterable {
    case movie = "Movie"
    case video = "Video"
    case photo = "Photo"
    case book = "Book"
    case audioBook = "AudioBook"
  }

  let id: String
  let title: String
  let kind: Kind
  var year: Int?
  var duration: Double?
  var overview: String?
  var imageTag: String?
  var format: String?
  var authors: [String] = []
  var resume: Double = 0
  var sourceID: String?

  var subtitle: String {
    var parts: [String] = []
    if !authors.isEmpty { parts.append(authors.joined(separator: ", ")) }
    if let year { parts.append(String(year)) }
    if let duration, duration >= 60 { parts.append("\(Int(duration / 60)) min") }
    if parts.isEmpty, let format { parts.append(format.uppercased()) }
    return parts.joined(separator: " · ")
  }
}

struct MediaQuery: Equatable, Sendable {
  enum Sort: String, CaseIterable, Sendable {
    case title = "Title"
    case newest = "Recently added"
    case released = "Release date"
  }
  let library: MediaLibrary
  var text = ""
  var sort = Sort.title
  var favorites = false
}

struct MediaPage: Sendable {
  static let size = 60
  let items: [LibraryMedia]
  let next: Int?
}

protocol MediaCatalogServing: Sendable {
  func mediaLibraries(for section: MediaSection) async throws -> [MediaLibrary]
  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage
  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data
  func stream(_ item: LibraryMedia, transcode: Bool) async throws -> MediaSource
  func document(_ item: LibraryMedia) async throws -> URL
}

@MainActor @Observable final class MediaBrowser {
  enum Phase: Equatable {
    case opening, ready, loadingMore
    case failed(String)
  }

  let section: MediaSection
  let service: any MediaCatalogServing
  private(set) var libraries: [MediaLibrary] = []
  private(set) var query: MediaQuery?
  private(set) var items: [LibraryMedia] = []
  private(set) var phase = Phase.opening
  private(set) var nextOffset: Int?
  @ObservationIgnored private var generation = UUID()
  @ObservationIgnored private var seen = Set<String>()

  init(section: MediaSection, service: any MediaCatalogServing) {
    self.section = section
    self.service = service
  }

  func open() async {
    let ticket = begin()
    do {
      let available = try await service.mediaLibraries(for: section)
      guard ticket == generation else { return }
      libraries = available
      guard let library = available.first(where: { $0.id == query?.library.id }) ?? available.first
      else {
        query = nil
        resetItems()
        phase = .ready
        return
      }
      var request = MediaQuery(library: library)
      if let query, query.library.id == library.id {
        request = MediaQuery(
          library: library, text: query.text, sort: query.sort, favorites: query.favorites)
      }
      await reload(request)
    } catch { fail(error, ticket: ticket) }
  }

  func reload(_ request: MediaQuery, debounce: Bool = false) async {
    guard libraries.contains(request.library) else { return }
    let ticket = begin()
    if query != request { resetItems() }
    query = request
    do {
      if debounce { try await Task.sleep(for: .milliseconds(250)) }
      try await fetch(request, offset: 0, ticket: ticket)
    } catch { fail(error, ticket: ticket) }
  }

  func more() async {
    guard let query, let nextOffset, phase == .ready || canRetryPage else { return }
    phase = .loadingMore
    let ticket = generation
    do {
      try await fetch(query, offset: nextOffset, ticket: ticket)
    } catch { fail(error, ticket: ticket) }
  }

  private var canRetryPage: Bool {
    if case .failed = phase { return true }
    return false
  }

  private func begin() -> UUID {
    generation = UUID()
    phase = .opening
    nextOffset = nil
    return generation
  }

  private func resetItems() {
    items = []
    seen.removeAll()
    nextOffset = nil
  }

  private func fetch(_ request: MediaQuery, offset: Int, ticket: UUID) async throws {
    guard ticket == generation else { return }
    try Task.checkCancellation()
    let result = try await service.mediaPage(request, offset: offset)
    guard ticket == generation else { return }
    try Task.checkCancellation()
    if let next = result.next, next <= offset || result.items.isEmpty {
      throw ClientError.invalidResponse
    }
    if offset == 0 { resetItems() }
    let additions = result.items.filter { seen.insert($0.id).inserted }
    guard result.next == nil || !additions.isEmpty else { throw ClientError.invalidResponse }
    items.append(contentsOf: additions)
    nextOffset = result.next
    phase = .ready
  }

  private func fail(_ error: Error, ticket: UUID) {
    guard generation == ticket else { return }
    if error is CancellationError || Task.isCancelled {
      phase = .ready
    } else if error as? ClientError == .unauthorized || error as? ClientError == .forbidden {
      resetItems()
      libraries = []
      query = nil
      phase = .failed("This library is unavailable. Check your account and try again.")
    } else {
      phase = .failed("Couldn’t reach this library. Check your connection and try again.")
    }
  }
}
