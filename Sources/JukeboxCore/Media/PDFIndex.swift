import PDFKit

extension PDFReadingText {
  static func indexBlocks(_ lines: [Line], page: PDFPage, crop: CGRect) -> [ReadingBlock]? {
    guard lines.count >= 13, let title = lines.max(by: { $0.bounds.midY < $1.bounds.midY }),
      title.bounds.midY > crop.midY, title.text.count <= 24 else { return nil }
    var body = lines.sorted { $0.bounds.midY > $1.bounds.midY }
    let header = body.prefix { abs(title.bounds.midY - $0.bounds.midY) < title.bounds.height * 0.5 }
    let label = header.map(\.text).joined().filter { !$0.isWhitespace && !$0.isNumber }
    guard label.lowercased() == "index", header.count <= 2 else { return nil }
    body.removeFirst(header.count)
    guard let first = body.first, title.bounds.minY - first.bounds.maxY > first.bounds.height else { return nil }
    if let last = body.last, last.bounds.midY < crop.minY + crop.height * 0.1,
      body[body.count - 2].bounds.minY - last.bounds.maxY > last.bounds.height,
      repeats(last, on: page, top: false)
    {
      body.removeLast()
    }
    if let last = body.last, last.bounds.midY < crop.minY + crop.height * 0.1,
      last.text.wholeMatch(of: /\d{1,5}/) != nil,
      body[body.count - 2].bounds.minY - last.bounds.maxY > last.bounds.height * 1.5
    {
      body.removeLast()
    }
    guard let columns = indexColumns(body) else { return nil }
    if title.bounds.height < first.bounds.height * 1.5 { return columns }
    return [ReadingBlock(kind: .heading, text: title.text, bounds: title.bounds)] + columns
  }

  static func indexColumns(_ rows: [Line]) -> [ReadingBlock]? {
    guard rows.count >= 12, !rows.contains(where: { $0.text.isEmpty || $0.crossesGutter }) else { return nil }
    let sorted = rows.sorted { $0.bounds.minX < $1.bounds.minX }
    var rightEdge = sorted[0].bounds.maxX
    var split: CGFloat?
    for row in sorted.dropFirst() {
      if row.bounds.minX - rightEdge > row.bounds.height {
        guard split == nil else { return nil }
        split = (rightEdge + row.bounds.minX) / 2
      }
      rightEdge = max(rightEdge, row.bounds.maxX)
    }
    guard let split,
      let left = indexEntries(rows.filter { $0.bounds.maxX < split }),
      let right = indexEntries(rows.filter { $0.bounds.minX > split })
    else { return nil }
    return left + right
  }

  private static func indexEntries(_ rows: [Line]) -> [ReadingBlock]? {
    guard rows.count >= 6, let start = rows.map(\.bounds.minX).min(),
      rows.count(where: { $0.text.contains(/[,;]\s*\d/) }) * 5 >= rows.count else { return nil }
    var result: [ReadingBlock] = []
    var previous: Line?
    for row in rows {
      guard !Task.isCancelled else { return nil }
      defer { previous = row }
      if let previous {
        guard !row.overlaps(previous) else { return nil }
        if previous.text.hasSuffix(","), row.bounds.minX > previous.bounds.minX
          || row.text.first?.isNumber == true
        {
          result[result.count - 1].text += " " + row.text
          result[result.count - 1].bounds = result[result.count - 1].bounds.union(row.bounds)
          continue
        }
      }
      let letter = row.text.count == 1 && row.text.first?.isUppercase == true
      let indented = row.bounds.minX - start > row.bounds.height * 0.6
      let kind: ReadingBlock.Kind = letter ? .heading : indented ? .subentry : .listItem
      result.append(ReadingBlock(kind: kind, text: row.text, bounds: row.bounds))
    }
    return result
  }
}
