import Foundation

enum BookTab: String, CaseIterable, Sendable {
  case all = "All"
  case reading = "Reading"
  case wanted = "Want to read"
  case bookmarks = "Bookmarks"
  case finished = "Finished"
  case audio = "Audiobooks"
  case years = "Years"
  case genres = "Genres"
}

enum BookFormat: String, CaseIterable, Sendable {
  case pdf = "PDF"
  case epub = "EPUB"
  case comic = "Comics"

  init?(_ item: LibraryMedia) {
    guard item.kind == .book else { return nil }
    switch item.format?.lowercased() {
    case "pdf": self = .pdf
    case "epub": self = .epub
    case "cbz", "zip", "cbr": self = .comic
    default: return nil
    }
  }
}

enum ReadingList: String, Codable, Sendable {
  case wanted, finished
}

struct BookLists: Codable, Equatable, Sendable {
  private(set) var wanted: [String] = []
  private(set) var finished: [String] = []
  enum Pending: String, Codable, Sendable {
    case book = "Book", audioBook = "AudioBook", legacy

    var kind: LibraryMedia.Kind? { LibraryMedia.Kind(rawValue: rawValue) }
  }
  struct Mark: Codable, Equatable, Sendable {
    let date: Date?
    var pending: Pending?
  }
  private(set) var shared: [String: Mark]?

  mutating func queueLegacyFinishes() {
    for id in finished where shared?[id] == nil {
      if shared == nil { shared = [:] }
      shared?[id] = Mark(date: nil, pending: .legacy)
    }
  }

  func contains(_ id: String, in list: ReadingList) -> Bool {
    (list == .wanted ? wanted : finished).contains(id)
  }

  mutating func toggle(_ id: String, in list: ReadingList) {
    switch list {
    case .wanted:
      if wanted.contains(id) { wanted.removeAll { $0 == id } }
      else { wanted.insert(id, at: 0) }
    case .finished:
      if finished.contains(id) { finished.removeAll { $0 == id } }
      else {
        wanted.removeAll { $0 == id }
        finished.append(id)
      }
    }
  }

  mutating func mark(_ id: String, finished value: Bool, date: Date?, pending: Pending? = nil) {
    if value { wanted.removeAll { $0 == id } }
    if shared == nil { shared = [:] }
    shared?[id] = value || pending != nil ? Mark(date: date, pending: pending) : nil
    finished.removeAll { $0 == id }
    if value {
      finished.append(id)
      orderFinished()
    }
  }

  mutating func markOffline(_ item: LibraryMedia, finished value: Bool) {
    guard contains(item.id, in: .finished) != value else { return }
    let previous = shared?[item.id]
    if previous?.pending != nil {
      mark(item.id, finished: value, date: previous?.date)
    } else {
      let date = value ? (item.kind == .book ? Date.now : item.lastPlayed) : previous?.date
      mark(item.id, finished: value, date: date, pending: item.kind == .book ? .book : .audioBook)
    }
  }

  mutating func confirm(_ id: String, pending: Mark, date: Date?) {
    guard shared?[id] == pending else { return }
    shared?[id] = finished.contains(id) ? Mark(date: date) : nil
  }

  mutating func reconcile(_ marks: [String: Mark], attempted: BookLists?) {
    var updated = marks
    var ids = Set(marks.keys)
    for (id, mark) in shared ?? [:] where mark.pending != nil {
      let adding = finished.contains(id)
      if attempted?.shared?[id] == mark, attempted?.finished.contains(id) == adding,
        adding == (marks[id] != nil) { continue }
      updated[id] = mark
      if adding { ids.insert(id) } else { ids.remove(id) }
    }
    shared = updated
    finished = Array(ids)
    orderFinished()
  }

  private mutating func orderFinished() {
    let dates = shared
    finished.sort {
      let a = dates?[$0]?.date ?? .distantPast
      let b = dates?[$1]?.date ?? .distantPast
      return a == b ? $0 < $1 : a > b
    }
  }
}

struct AudioChapter: Identifiable, Codable, Hashable, Sendable {
  let start: Double
  let title: String
  var id: Double { start }

  static func normalized(_ input: [Self], duration: Double?) -> [Self] {
    var seen = Set<Double>()
    let ordered = input.filter {
      $0.start.isFinite && $0.start >= 0 && $0.start < (duration ?? .infinity)
        && seen.insert($0.start).inserted
    }.sorted { $0.start < $1.start }
    return ordered.enumerated().map { index, chapter in
      let name = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
      return Self(start: chapter.start, title: name.isEmpty ? "Chapter \(index + 1)" : name)
    }
  }
}

extension Array where Element == AudioChapter {
  func ending(after position: Double, duration: Double?) -> Double? {
    first { $0.start > position }?.start ?? duration.flatMap { $0.isFinite && $0 > position ? $0 : nil }
  }
}

struct BookCredit: Hashable, Identifiable, Sendable {
  enum Role: String, CaseIterable, Sendable {
    case author = "Authors", narrator = "Narrators", series = "Series"
  }
  let role: Role
  let name: String
  var id: Self { self }
  var heading: String {
    switch role {
    case .author: "More from \(name)"
    case .narrator: "Read by \(name)"
    case .series: "More in \(name)"
    }
  }
}

extension LibraryMedia {
  var bookCredits: [BookCredit] {
    var credits = authors.map { BookCredit(role: .author, name: $0) }
    credits += narrators.map { BookCredit(role: .narrator, name: $0) }
    if let series { credits.append(BookCredit(role: .series, name: series)) }
    var seen = Set<BookCredit>()
    return credits.filter { !$0.name.isEmpty && seen.insert($0).inserted }
  }
}

struct BookDirectory: Sendable {
  let id = UUID()
  private(set) var formats: [BookFormat: [String]] = [:]
  private var members: [BookCredit: [String]] = [:]
  private(set) var groups: [BookCredit.Role: [BookCredit]] = [:]
  private var libraryID: String?
  private(set) var titles = BookTitleIndex()
  private typealias Volume = (number: Int, readable: Bool)
  private var volumes: [String: Volume] = [:]

  func ids(for credit: BookCredit) -> [String] { members[credit] ?? [] }

  func nextID(after book: LibraryMedia, in credit: BookCredit) -> String? {
    guard let libraryID, book.libraryID == libraryID, book.kind == .book,
      credit.role == .series, credit.name == book.series,
      let volume = book.volume, volume > 0, volume < .max,
      let current = volumes[book.id], current.readable, current.number == volume,
      let ids = members[credit], let last = ids.last, volumes[last] != nil,
      let index = ids.firstIndex(of: book.id), index + 1 < ids.count,
      index == 0 || volumes[ids[index - 1]]?.number != volume,
      let next = volumes[ids[index + 1]], next.readable, next.number == volume + 1,
      index + 2 == ids.count || volumes[ids[index + 2]]?.number != volume + 1
    else { return nil }
    return ids[index + 1]
  }

  @concurrent static func load(_ library: MediaLibrary, from service: any MediaPageReading)
    async throws -> Self
  {
    var request = MediaQuery(library: library, projection: .credits)
    request.limit = request.maximumLimit
    var index = Self()
    var volumes: [String: Volume] = [:]
    var complete = true
    var expected: Int?
    var seen = Set<String>()
    var offset = 0
    while true {
      try Task.checkCancellation()
      let page: MediaPage
      do {
        page = try await service.mediaPage(request, offset: offset)
      } catch URLError.dataLengthExceedsMaximum where request.limit > MediaPage.size {
        request.limit = MediaPage.size
        continue
      }
      let initial = seen.count
      for item in page.items where item.libraryID == library.id && seen.insert(item.id).inserted {
        index.titles.insert(item)
        if item.series != nil, let number = item.volume {
          volumes[item.id] = (number, item.kind == .book && item.canDownload != false)
        }
        if let format = BookFormat(item) { index.formats[format, default: []].append(item.id) }
        for credit in item.bookCredits { index.members[credit, default: []].append(item.id) }
      }
      if let total = page.total {
        if let expected, total != expected { complete = false }
        expected = total
      }
      if seen.count - initial != page.items.count { complete = false }
      guard let next = page.next else { break }
      if next != seen.count { complete = false }
      guard next > offset, seen.count > initial else { throw ClientError.invalidResponse }
      offset = next
    }
    try Task.checkCancellation()
    for credit in index.members.keys where credit.role == .series {
      index.members[credit]?.sort { first, second in
        guard let a = volumes[first] else { return false }
        guard let b = volumes[second] else { return true }
        return a.number < b.number
      }
    }
    if complete, expected == nil || expected == seen.count {
      index.libraryID = library.id
      index.volumes = volumes
    }
    index.groups = Dictionary(grouping: index.members.keys.sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }, by: \.role)
    return index
  }
}

struct SelectedBooks {
  private var sorted: [String]?

  mutating func search(
    _ request: MediaQuery, offset: Int, from service: any MediaPageReading,
    fallback: @MainActor @Sendable (MediaQuery) async throws -> [String]
  ) async throws -> MediaPage {
    if sorted == nil {
      let page = try await service.mediaPage(request, offset: offset)
      guard offset == 0, page.items.isEmpty, page.next == nil, (page.total ?? 0) == 0 else { return page }
      try Task.checkCancellation()
      let matches = try await fallback(request)
      try Task.checkCancellation()
      guard !matches.isEmpty else { return page }
      sorted = matches
    }
    var lookup = request
    lookup.text = ""
    return try await load(sorted ?? [], matching: lookup, offset: offset, from: service)
  }

  mutating func load(
    _ selection: [String], matching query: MediaQuery, offset: Int, from service: any MediaPageReading
  ) async throws -> MediaPage {
    guard query.library.section == .books, offset >= 0, offset <= selection.count,
      (1...MediaPage.size).contains(query.limit) else { throw ClientError.invalidResponse }
    var request = query
    request.selection = nil
    let preserveOrder = (query.credit?.role == .series && query.sort == .title)
      || query.bookTab == .finished
      || (query.bookTab == .reading && query.sort == .recent)
    if selection.count > query.limit, !preserveOrder, sorted == nil {
      sorted = try await ordered(selection, query: request, from: service)
    }
    let ids = sorted ?? selection
    var cursor = offset
    var rows: [LibraryMedia] = []
    while cursor < ids.count, rows.isEmpty {
      try Task.checkCancellation()
      let count = min(query.limit, ids.count - cursor)
      request.ids = Array(ids[cursor..<(cursor + count)])
      request.limit = count
      let matches = try await Self.readBatch(request, from: service)
      if preserveOrder || sorted != nil {
        let byID = Dictionary(uniqueKeysWithValues: matches.lazy.map { ($0.id, $0) })
        rows = request.ids.compactMap { byID[$0] }
      } else if query.sort == .released, matches.contains(where: { $0.sortDate == nil }) {
        let keys = matches.map { MediaSortKey($0, by: .released) }
        rows = matches.indices.sorted { keys[$0] < keys[$1] }.map { matches[$0] }
      } else {
        rows = matches
      }
      cursor += count
    }
    return MediaPage(items: rows, next: cursor < ids.count ? cursor : nil)
  }

  private static func readBatch(
    _ request: MediaQuery, from service: any MediaPageReading
  ) async throws -> [LibraryMedia] {
    var remaining = Set(request.ids)
    var rows: [LibraryMedia] = []
    var offset = 0
    while !remaining.isEmpty {
      try Task.checkCancellation()
      let page = try await service.mediaPage(request, offset: offset)
      try Task.checkCancellation()
      for item in page.items {
        guard item.libraryID == request.library.id, remaining.remove(item.id) != nil else {
          throw ClientError.invalidResponse
        }
        rows.append(item)
      }
      guard let next = page.next else { break }
      guard next > offset, next == rows.count else { throw ClientError.invalidResponse }
      offset = next
    }
    return rows
  }

  @concurrent private func ordered(
    _ ids: [String], query: MediaQuery, from service: any MediaPageReading
  ) async throws -> [String] {
    let offsets = Array(stride(from: 0, to: ids.count, by: MediaPage.size))
    let chunks = try await CatalogReads.map(offsets) { start in
      var lookup = query
      lookup.projection = .sortKeys
      lookup.ids = Array(ids[start...].prefix(MediaPage.size))
      lookup.limit = lookup.ids.count
      return try await Self.readBatch(lookup, from: service).map { MediaSortKey($0, by: query.sort) }
    }
    var matches = chunks.flatMap { $0 }
    try Task.checkCancellation()
    matches.sort()
    return matches.map(\.id)
  }
}
