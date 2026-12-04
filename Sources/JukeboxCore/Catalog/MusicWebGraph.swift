import Foundation

struct MusicWebCell: Hashable, Sendable {
  let x: Int
  let y: Int

  static let pitch = CGSize(width: 306, height: 284)
  var center: CGPoint {
    CGPoint(x: CGFloat(x) * Self.pitch.width, y: CGFloat(y) * Self.pitch.height)
  }
  func region(_ stride: Int) -> Self {
    func lower(_ n: Int) -> Int { Int(floor(Double(n) / Double(stride))) * stride }
    return Self(x: lower(x), y: lower(y))
  }
  static func at(_ point: CGPoint) -> Self {
    Self(x: Int(floor(point.x / pitch.width + 0.5)), y: Int(floor(point.y / pitch.height + 0.5)))
  }
}

struct MusicWebGraph: Sendable {
  enum Key: Hashable, Sendable {
    case item(String)
    case group(MusicWebCell, Int)
  }
  struct Mark: Sendable {
    let key: Key
    let point: CGPoint
    let title: String
    let count: Int?
    let covers: [MusicItem]
  }
  private struct Tile: Sendable {
    let artist: String?
    var albums: [String] = []
  }
  private struct Region: Sendable {
    var albums = 0
    var artists = 0
    var covers: [String] = []
    var firstArtist: String?
    var extent = CGRect.null
  }
  private static let slots = [
    CGPoint(x: -80, y: -86), CGPoint(x: 76, y: -82), CGPoint(x: 99, y: 20),
    CGPoint(x: -98, y: 21), CGPoint(x: -56, y: 97), CGPoint(x: 62, y: 99),
  ]
  private(set) var items: [String: MusicItem] = [:]
  private(set) var order: [String] = []
  private(set) var bounds = CGRect.null
  private var points: [String: CGPoint] = [:]
  private var tiles: [MusicWebCell: Tile] = [:]
  private var homes: [String: MusicWebCell] = [:]
  private var currentTiles: [String?: MusicWebCell] = [:]
  private var regions: [Key: Region] = [:]
  private var albumsByArtist: [String: [String]] = [:]
  private var sharedAlbumsByArtist: [String: Set<String>] = [:]
  private var nextCell = MusicWebCell(x: 0, y: 0)
  private var dx = 1, dy = 0, leg = 1, taken = 0, turns = 0

  var isEmpty: Bool { items.isEmpty }
  func point(for id: String) -> CGPoint? { points[id] }
  func artist(for key: Key) -> String? {
    guard case .group(let cell, 1) = key, let id = tiles[cell]?.artist,
      homes[id] == cell, items[id]?.kind == "MusicArtist"
    else { return nil }
    return id
  }
  func sharesAlbum(_ a: String, _ b: String) -> Bool {
    guard let first = sharedAlbumsByArtist[a], let second = sharedAlbumsByArtist[b] else {
      return false
    }
    return !first.isDisjoint(with: second)
  }
  func center(of cell: MusicWebCell, stride: Int) -> CGPoint {
    guard stride > 1, let r = regions[.group(cell, stride)]?.extent else { return cell.center }
    return CGPoint(x: r.midX, y: r.midY)
  }
  func connected(to item: MusicItem) -> [String] {
    item.kind == "MusicArtist" ? albumsByArtist[item.id] ?? [] : item.albumArtistIDs ?? []
  }
  private mutating func allocate(for artist: String?) -> MusicWebCell {
    let cell = nextCell
    nextCell = MusicWebCell(x: cell.x + dx, y: cell.y + dy)
    taken += 1
    if taken == leg {
      (dx, dy) = (-dy, dx)
      turns += 1
      if turns.isMultiple(of: 2) { leg += 1 }
      taken = 0
    }
    tiles[cell] = Tile(artist: artist)
    currentTiles[artist] = cell
    if let artist, homes[artist] == nil { homes[artist] = cell }
    let size = MusicWebCell.pitch
    bounds = bounds.union(
      CGRect(
        x: cell.center.x - size.width / 2, y: cell.center.y - size.height / 2, width: size.width,
        height: size.height))
    return cell
  }
  private mutating func home(_ artist: String) -> MusicWebCell {
    if let cell = homes[artist] { return cell }
    return allocate(for: artist)
  }
  mutating func append(_ input: MusicItem) {
    guard !input.id.isEmpty, input.kind == "MusicArtist" || input.kind == "MusicAlbum",
      items[input.id] == nil
    else { return }
    var item = input
    let artist = item.kind == "MusicArtist"
    var cell: MusicWebCell
    if artist {
      cell = home(item.id)
      points[item.id] = cell.center
    } else {
      var seen = Set<String>()
      let ids = (item.albumArtistIDs ?? []).filter { !$0.isEmpty && seen.insert($0).inserted }
      item.albumArtistIDs = ids
      let owner = ids.first
      for id in ids {
        _ = home(id)
        albumsByArtist[id, default: []].append(item.id)
        if ids.count > 1 { sharedAlbumsByArtist[id, default: []].insert(item.id) }
      }
      if let current = currentTiles[owner], let tile = tiles[current],
        tile.albums.count < Self.slots.count
      {
        cell = current
      } else {
        cell = allocate(for: owner)
      }
      let slot = Self.slots[tiles[cell]!.albums.count]
      points[item.id] = CGPoint(x: cell.center.x + slot.x, y: cell.center.y + slot.y)
      tiles[cell]!.albums.append(item.id)
    }
    items[item.id] = item
    order.append(item.id)
    var stride = 1
    while stride <= 65_536 {
      let key = Key.group(cell.region(stride), stride)
      if stride > 1 {
        let extent = CGRect(origin: cell.center, size: CGSize(width: 1, height: 1))
        regions[key, default: Region()].extent = (regions[key]?.extent ?? .null).union(extent)
      }
      if artist {
        regions[key, default: Region()].artists += 1
        if regions[key]?.firstArtist == nil { regions[key]?.firstArtist = item.id }
      } else {
        regions[key, default: Region()].albums += 1
        if regions[key]!.covers.count < 3 { regions[key]!.covers.append(item.id) }
      }
      stride *= 2
    }
  }
  func marks(in rect: CGRect, zoom: CGFloat, lens: MusicCategory) -> [Mark] {
    guard !bounds.isNull, zoom.isFinite, zoom > 0 else { return [] }
    let area = rect.intersection(bounds)
    guard !area.isNull, !area.isEmpty else { return [] }
    let overview = zoom < 0.66
    var stride = 1
    if overview {
      while CGFloat(stride) * zoom * MusicWebCell.pitch.width < 100 && stride < 65_536 {
        stride *= 2
      }
    }
    let lo = MusicWebCell.at(area.origin).region(stride)
    let hi = MusicWebCell.at(CGPoint(x: area.maxX, y: area.maxY)).region(stride)
    var result: [Mark] = []
    var y = lo.y
    while y <= hi.y {
      var x = lo.x
      while x <= hi.x {
        let cell = MusicWebCell(x: x, y: y)
        if stride > 1 {
          let key = Key.group(cell, stride)
          if let region = regions[key] {
            let albums = (lens == .albums && region.albums > 0) || region.artists == 0
            let count = albums ? region.albums : region.artists
            let covers =
              region.covers.isEmpty ? [region.firstArtist].compactMap { $0 } : region.covers
            let noun =
              albums ? (count == 1 ? "album" : "albums") : (count == 1 ? "artist" : "artists")
            result.append(
              Mark(
                key: key, point: center(of: cell, stride: stride), title: "\(count) \(noun)",
                count: nil, covers: covers.compactMap { items[$0] }))
          }
        } else if let tile = tiles[cell] {
          let record = tile.artist.flatMap { items[$0] }
          let primary = tile.artist.flatMap { homes[$0] } == cell
          if overview || (!primary && !tile.albums.isEmpty) || record == nil && !tile.albums.isEmpty
          {
            let primaryArtist = primary ? record : nil
            let memberIDs = primaryArtist.map { albumsByArtist[$0.id] ?? [] } ?? tile.albums
            let covers =
              (lens == .artists ? primaryArtist.map { [$0] } : nil)
              ?? memberIDs.prefix(3).compactMap { items[$0] }
            let title =
              record?.title ?? tile.albums.first.flatMap {
                items[$0]?.artistCredits?.first(where: { $0.id == tile.artist })?.name
              } ?? "Albums without artist credits"
            if record != nil || !tile.albums.isEmpty {
              result.append(
                Mark(
                  key: .group(cell, 1), point: cell.center, title: title, count: memberIDs.count,
                  covers: covers))
            }
          } else if let record {
            result.append(
              Mark(
                key: .item(record.id), point: cell.center, title: record.title, count: nil,
                covers: [record]))
          }
          if !overview {
            for id in tile.albums {
              guard let item = items[id], let p = points[id], rect.contains(p) else { continue }
              result.append(
                Mark(key: .item(id), point: p, title: item.title, count: nil, covers: [item]))
            }
          }
        }
        x += stride
      }
      y += stride
    }
    return result.filter { rect.contains($0.point) }
  }
}
