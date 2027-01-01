import Foundation

struct BookTitleIndex: Sendable {
  private struct Entry: Sendable {
    let id: String
    let title: String
    let authors: String
  }

  private var entries: [Entry] = []

  mutating func insert(_ item: LibraryMedia) {
    entries.append(Entry(id: item.id, title: Self.key(item.title), authors: Self.key(item.authors.joined(separator: " "))))
  }

  private static func key(_ value: String) -> String {
    value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
      .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }

  private enum Rank: Int, CaseIterable {
    case exact, titlePrefix, titlePhrase, titlePart, author, words, prefixes, correction
  }

  @concurrent static func matches(_ text: String, in items: [LibraryMedia]) async throws -> [String] {
    var index = Self()
    for item in items {
      try Task.checkCancellation()
      index.insert(item)
    }
    return try await index.matches(text)
  }

  @concurrent func matches(_ text: String) async throws -> [String] {
    try Task.checkCancellation()
    let phrase = Self.key(text)
    guard !phrase.isEmpty else { return [] }
    let terms = phrase.split(separator: " ")
    var buckets = Array(repeating: [String](), count: Rank.allCases.count)
    for entry in entries {
      try Task.checkCancellation()
      if let rank = Self.rank(entry, phrase: phrase, terms: terms) {
        buckets[rank.rawValue].append(entry.id)
      }
    }
    return buckets.flatMap { $0 }
  }

  private static func rank(_ entry: Entry, phrase: String, terms: [Substring]) -> Rank? {
    if entry.title == phrase { return .exact }
    if entry.title.hasPrefix(phrase) { return .titlePrefix }
    if entry.title.contains(" " + phrase) { return .titlePhrase }
    if entry.title.contains(phrase) { return .titlePart }
    if entry.authors.contains(phrase) { return .author }
    guard terms.count <= 32 else { return nil }

    let words = entry.title.split(separator: " ") + entry.authors.split(separator: " ")
    var rank = Rank.words
    for term in terms where !words.contains(term) {
      if term.count > 1 && words.contains(where: { $0.hasPrefix(term) }) {
        if rank == .words { rank = .prefixes }
      } else {
        guard rank != .correction, term.count >= 4, term.allSatisfy(\.isLetter),
          words.contains(where: { oneEdit(term, $0) }) else { return nil }
        rank = .correction
      }
    }
    return rank
  }

  private static func oneEdit(_ term: Substring, _ word: Substring) -> Bool {
    guard word.count >= 4, abs(term.count - word.count) <= 1, word.allSatisfy(\.isLetter) else { return false }
    var a = term
    var b = word
    while let first = a.first, first == b.first {
      a.removeFirst()
      b.removeFirst()
    }
    if a.count != b.count { return a.dropFirst() == b || b.dropFirst() == a }
    if a.dropFirst() == b.dropFirst() { return true }
    return a.first == b.dropFirst().first && a.dropFirst().first == b.first && a.dropFirst(2) == b.dropFirst(2)
  }
}
