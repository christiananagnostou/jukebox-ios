import Foundation

enum MusicWebGenre: Hashable, Sendable {
  case named(String)
  case unclassified

  var identifier: String {
    switch self {
    case .named(let name): "tag-" + name
    case .unclassified: "untagged"
    }
  }
}

struct MusicWebGraph: Sendable {
  typealias Key = MusicWebNeighborhood.Key
  typealias Mark = MusicWebNeighborhood.Mark
  struct Genre: Sendable {
    let title: String
    let point: CGPoint
    var albums: [String] = []
    var artists: Set<String> = []
    var covers: [String] = []
    var portrait: String?
  }

  private(set) var items: [String: MusicItem] = [:]
  private(set) var order: [String] = []
  private(set) var genres: [MusicWebGenre: Genre] = [:]
  private(set) var genreBounds = CGRect.null
  private(set) var genreOrder: [MusicWebGenre] = []
  private var memberships: [String: [MusicWebGenre]] = [:]
  private var albumsByArtist: [String: [String]] = [:]
  private var genreCells: [MusicWebCell: [MusicWebGenre]] = [:]
  private var neighbors: [MusicWebGenre: Set<MusicWebGenre>] = [:]

  var isEmpty: Bool { items.isEmpty }
  func genres(for id: String) -> [MusicWebGenre] { memberships[id] ?? [] }
  func connected(to item: MusicItem) -> [String] {
    item.kind == "MusicArtist" ? albumsByArtist[item.id] ?? [] : item.albumArtistIDs ?? []
  }
  func linkedGenres(for genre: MusicWebGenre) -> Set<MusicWebGenre> { neighbors[genre] ?? [] }

  private mutating func register(_ name: String?) -> MusicWebGenre {
    let key = name.map { MusicWebGenre.named($0.lowercased()) } ?? .unclassified
    if genres[key] == nil {
      let n = Double(genreOrder.count)
      let radius = 85 * sqrt(n)
      let angle = n * .pi * (3 - sqrt(5))
      let point = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
      genres[key] = Genre(title: name ?? "Unclassified", point: point)
      genreBounds = genreBounds.union(
        CGRect(x: point.x - 64, y: point.y - 64, width: 128, height: 128))
      genreCells[.at(point), default: []].append(key)
      genreOrder.append(key)
    }
    return key
  }

  private mutating func addArtist(_ id: String, to keys: [MusicWebGenre]) {
    var known = memberships[id] ?? []
    if known == [.unclassified], keys.contains(where: { $0 != .unclassified }) {
      known = []
      genres[.unclassified]?.artists.remove(id)
      if genres[.unclassified]?.portrait == id { genres[.unclassified]?.portrait = nil }
    }
    for key in keys where !known.contains(key) && (key != .unclassified || known.isEmpty) {
      if key != .unclassified, let primary = known.first, primary != .unclassified {
        neighbors[primary, default: []].insert(key)
        neighbors[key, default: []].insert(primary)
      }
      known.append(key)
      genres[key]?.artists.insert(id)
    }
    if items[id]?.kind == "MusicArtist" {
      for key in known where genres[key]?.portrait == nil { genres[key]?.portrait = id }
    }
    memberships[id] = known
  }

  mutating func append(_ input: MusicItem) {
    guard !input.id.isEmpty, items[input.id] == nil,
      input.kind == "MusicArtist" || input.kind == "MusicAlbum"
    else { return }
    var item = input
    var seen = Set<String>()
    if item.kind == "MusicAlbum" {
      item.albumArtistIDs = (item.albumArtistIDs ?? []).filter {
        !$0.isEmpty && seen.insert($0).inserted
      }
    }
    items[item.id] = item
    order.append(item.id)
    let tags = item.details?.genres ?? []
    let keys = tags.isEmpty ? [register(nil)] : tags.map { register($0) }
    if item.kind == "MusicArtist" {
      addArtist(item.id, to: keys)
      return
    }
    memberships[item.id] = keys
    for (index, key) in keys.enumerated() {
      genres[key]?.albums.append(item.id)
      if (genres[key]?.covers.count ?? 3) < 3 { genres[key]?.covers.append(item.id) }
      for other in keys.dropFirst(index + 1) {
        neighbors[key, default: []].insert(other)
        neighbors[other, default: []].insert(key)
      }
    }
    for id in item.albumArtistIDs ?? [] {
      albumsByArtist[id, default: []].append(item.id)
      addArtist(id, to: keys)
    }
  }

  func genreMarks(in rect: CGRect, zoom: CGFloat = 1) -> [Mark] {
    guard !rect.isNull, rect.width.isFinite, rect.height.isFinite, zoom.isFinite, zoom > 0 else {
      return []
    }
    let area = rect.intersection(genreBounds)
    guard !area.isNull else { return [] }
    let lo = MusicWebCell.at(area.origin)
    let hi = MusicWebCell.at(CGPoint(x: area.maxX, y: area.maxY))
    var keys: [MusicWebGenre] = []
    if Double(hi.x - lo.x + 1) * Double(hi.y - lo.y + 1) < Double(genreOrder.count) {
      for y in lo.y...hi.y {
        for x in lo.x...hi.x { keys += genreCells[MusicWebCell(x: x, y: y)] ?? [] }
      }
    } else {
      keys = genreOrder
    }
    let visible = keys.compactMap { key -> Mark? in
      guard let group = genres[key], rect.contains(group.point),
        !group.albums.isEmpty || !group.artists.isEmpty
      else { return nil }
      let artistOnly = group.albums.isEmpty
      let covers =
        artistOnly
        ? (group.portrait ?? group.artists.first).flatMap { items[$0] }.map { [$0] } ?? []
        : group.covers.compactMap { items[$0] }
      return Mark(
        key: .genre(key), point: group.point, title: group.title,
        count: artistOnly ? group.artists.count : group.albums.count, covers: covers,
        countCategory: artistOnly ? .artists : .albums)
    }
    guard zoom < 0.60, genreOrder.count > 36 else { return visible }
    var stride = 1
    while stride < 65536 && CGFloat(stride) * MusicWebCell.pitch.width * zoom < 112 { stride *= 2 }
    let regions = Dictionary(grouping: visible) { MusicWebCell.at($0.point).region(stride) }
    return regions.keys.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { cell in
      let marks = regions[cell]!
      if marks.count == 1 { return marks[0] }
      let sum = marks.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.point.x, y: $0.y + $1.point.y) }
      let center = CGPoint(x: sum.x / CGFloat(marks.count), y: sum.y / CGFloat(marks.count))
      var seen = Set<String>()
      var covers: [MusicItem] = []
      for mark in marks {
        guard let cover = mark.covers.first, seen.insert(cover.id).inserted else { continue }
        covers.append(cover)
        if covers.count == 3 { break }
      }
      return Mark(
        key: .group(cell, stride), point: center, title: "\(marks.count) genres", count: nil,
        covers: covers)
    }
  }

  func neighborhood(_ key: MusicWebGenre) throws -> MusicWebNeighborhood {
    var result = MusicWebNeighborhood()
    guard let group = genres[key] else { return result }
    var credited = group.artists
    for id in group.albums {
      try Task.checkCancellation()
      if let album = items[id] {
        result.append(album)
        credited.formUnion(album.albumArtistIDs ?? [])
      }
    }
    for id in credited.sorted() {
      try Task.checkCancellation()
      if let artist = items[id] { result.append(artist) }
    }
    return result
  }
}
