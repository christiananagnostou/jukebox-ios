import Foundation

private enum ShuffleGroup: Hashable {
  case artist(String)
  case name(String)
  case track(String)

  init(_ song: MusicItem) {
    if let credit = song.artistCredits?.first {
      self = .artist(credit.id)
    } else if song.artist.isEmpty {
      self = .track(song.id)
    } else {
      self = .name(song.artist.lowercased())
    }
  }
}

extension Array where Element == QueueEntry {
  func shuffledSongs(from start: Int = 0) -> Self {
    var random = SystemRandomNumberGenerator()
    return shuffledSongs(from: start, using: &random)
  }

  func shuffledSongs(from start: Int, using random: inout some RandomNumberGenerator) -> Self {
    guard indices.contains(start), count - start > 1 else { return self }
    let positions = (start..<count).shuffled(using: &random)
    let previous = start > 0 ? self[start - 1].track : nil
    var order = spread(positions, after: previous, by: ShuffleGroup.init, using: &random)
    if order == nil {
      order = spread(positions, after: previous, by: { .track($0.id) }, using: &random)
    }
    var result = Self()
    result.reserveCapacity(count)
    result.append(contentsOf: self[..<start])
    for position in order ?? positions { result.append(self[position]) }
    return result
  }

  private func spread(
    _ positions: [Int], after previous: MusicItem?, by key: (MusicItem) -> ShuffleGroup,
    using random: inout some RandomNumberGenerator
  ) -> [Int]? {
    var slots: [ShuffleGroup: Int] = [:]
    var groups: [[Int]] = []
    var largest = 0
    for index in positions {
      let group = key(self[index].track)
      let slot = slots[group] ?? groups.count
      if slot == groups.count {
        slots[group] = slot
        groups.append([])
      }
      groups[slot].append(index)
      if groups[slot].count > groups[largest].count { largest = slot }
    }
    guard groups.count > 1 else { return nil }
    let anchors = groups[largest]
    var runs = anchors.map { [$0] }
    var next = 0
    for slot in groups.indices where slot != largest {
      for index in groups[slot] {
        runs[next].append(index)
        next = (next + 1) % runs.count
      }
    }
    for run in runs.indices where runs[run].count > 2 {
      runs[run][1...].shuffle(using: &random)
    }
    runs.shuffle(using: &random)
    let order = runs.flatMap { $0 }
    let offset: Int
    if anchors.count * 2 > positions.count {
      let gap = runs.firstIndex(where: { $0.count == 1 }) ?? 0
      offset = runs.prefix(through: gap).reduce(0) { $0 + $1.count } % order.count
    } else {
      let pivot = Int.random(in: order.indices, using: &random)
      let same = previous.map(key) == key(self[order[pivot]].track)
      offset = same ? (pivot + 1) % order.count : pivot
    }
    return [Int](order[offset...] + order[..<offset])
  }
}
