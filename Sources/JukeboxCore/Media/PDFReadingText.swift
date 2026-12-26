import PDFKit

enum PDFReadingText {
  private static let byteLimit = 65_536
  private static let lineLimit = 512

  static func canRead(_ page: PDFPage) -> Bool {
    source(page) != nil
  }

  private static func source(_ page: PDFPage) -> String? {
    guard !Task.isCancelled, page.rotation == 0, page.document?.allowsCopying != false,
      page.bounds(for: .cropBox).isUsable, page.numberOfCharacters <= byteLimit,
      let raw = page.string, canRead(raw) else { return nil }
    return raw
  }

  static func blocks(
    on page: PDFPage, images: ([CGRect]) -> [CGRect]? = { _ in [] }
  ) -> [ReadingBlock]? {
    let crop = page.bounds(for: .cropBox)
    guard let raw = source(page), let selection = page.selection(for: crop) else { return nil }
    let lines = selection.selectionsByLine()
    guard lines.count <= lineLimit else { return nil }
    var rows: [Line] = []
    var extracted = ""
    for line in lines {
      guard !Task.isCancelled, let value = line.string else { return nil }
      let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      if text.isEmpty { continue }
      let bounds = line.bounds(for: page).intersection(crop)
      guard bounds.isUsable else { return nil }
      let gutter = crossesGutter(page, line: line, value: value, height: bounds.height)
      rows.append(Line(text: text, bounds: bounds, crossesGutter: gutter))
      extracted += text.filter { !$0.isWhitespace }
    }
    guard !Task.isCancelled, extracted == raw.filter({ !$0.isWhitespace }),
      let pictures = images(rows.map(\.bounds)), pictures.count <= ReaderPageContent.imageLimit else { return nil }
    for image in pictures {
      let bounds = image.intersection(crop)
      guard bounds.isUsable else { return nil }
      rows.append(Line(text: "", bounds: bounds))
    }
    rows.sort { $0.bounds.midY > $1.bounds.midY }
    removeMargins(&rows, page: page, crop: crop)
    return compose(rows, crop: crop)
  }

  static func canRead(_ raw: String) -> Bool {
    raw.utf8.count <= byteLimit && !raw.contains("\u{fffd}") && raw.contains(where: \.isLetter)
  }

  private static func crossesGutter(
    _ page: PDFPage, line: PDFSelection, value: String, height: CGFloat
  ) -> Bool {
    guard line.numberOfTextRanges(on: page) == 1 else { return true }
    let range = line.range(at: 0, on: page)
    guard range.length == value.utf16.count, range.location >= 0,
      range.location <= page.numberOfCharacters - range.length else { return false }
    return value.utf16.enumerated().contains { offset, code in
      (code == 32 || code == 9 || code == 160)
        && page.characterBounds(at: range.location + offset).width > 1.8 * height
    }
  }

  private static func removeMargins(_ rows: inout [Line], page: PDFPage, crop: CGRect) {
    for top in [true, false] where rows.count > 1 {
      let line = top ? rows[0] : rows[rows.count - 1]
      let neighbor = top ? rows[1] : rows[rows.count - 2]
      let edge = top ? crop.maxY - line.bounds.midY : line.bounds.midY - crop.minY
      let gap = top ? line.bounds.minY - neighbor.bounds.maxY : neighbor.bounds.minY - line.bounds.maxY
      guard !line.text.isEmpty, line.text.count <= 120, edge <= crop.height * 0.13,
        gap >= line.bounds.height * 0.55 else { continue }
      if isFolio(line, page: page, neighbor: neighbor) || repeats(line, on: page, top: top) {
        rows.remove(at: top ? 0 : rows.count - 1)
      }
    }
  }

  private static func isFolio(_ line: Line, page: PDFPage, neighbor: Line) -> Bool {
    let value = line.text.trimmingCharacters(in: CharacterSet(charactersIn: "—–- "))
    if value.lowercased().wholeMatch(of: /(?:page\s+)?\d{1,5}\s*(?:of|\/)\s*\d{1,5}|page\s+\d{1,5}/) != nil {
      return true
    }
    guard line.bounds.height <= neighbor.bounds.height * 1.1 else { return false }
    if value.wholeMatch(of: /\d{1,3}/) != nil { return true }
    return value == page.label && value.wholeMatch(of: /\d{4,5}|[ivxlcIVXLC]{2,9}/) != nil
  }

  private static func repeats(_ line: Line, on page: PDFPage, top: Bool) -> Bool {
    guard line.text.count > 3, line.text.contains(where: \.isLetter),
      let document = page.document else { return false }
    let index = document.index(for: page)
    guard index < document.pageCount else { return false }
    func key(_ title: String) -> String {
      let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
      if line.crossesGutter { return name.trimmingCharacters(in: .decimalDigits.union(.whitespaces)) }
      return name.replacing(/^\d+\s*[·—\-|\/]\s*|\s*[·—\-|\/]\s*\d+$/, with: "")
    }
    for offset in [1, 2] {
      let other = index + offset < document.pageCount ? index + offset : index - offset
      guard other >= 0, !Task.isCancelled, let neighbor = document.page(at: other),
        neighbor.numberOfCharacters <= byteLimit else { continue }
      let crop = neighbor.bounds(for: .cropBox)
      let strip = crop.divided(atDistance: crop.height * 0.15, from: top ? .maxYEdge : .minYEdge).slice
      let lines = neighbor.selection(for: strip)?.selectionsByLine()
      if let match = top ? lines?.first : lines?.last,
        let raw = match.string, key(raw) == key(line.text),
        abs(match.bounds(for: neighbor).height - line.bounds.height) <= 1
      {
        return true
      }
    }
    return false
  }

  struct Line {
    let text: String
    let bounds: CGRect
    var crossesGutter = false

    func role(bodyHeight: CGFloat, previous: Line?) -> ReadingBlock.Kind {
      if text.isEmpty { return .image }
      if text.count < 130, text.contains(where: { "=±≤≥≠≈∑∏√∫∂".contains($0) }) {
        return .equation
      }
      if bounds.height >= 1.2 * bodyHeight, text.count < 180 { return .heading }
      if text.starts(with: /(?:[•◦▪‣⁃●–—*-]|\(?[0-9]{1,3}[.)]|[a-zA-Z][.)])\s/) {
        return .listItem
      }
      if text.lowercased().starts(with: /(?:fig\.?|figure|table|plate|listing)\s+\d/),
        text.count < 250
      {
        return .caption
      }
      if let previous, previous.text.isEmpty, bounds.height < 0.95 * bodyHeight,
        previous.bounds.minY - bounds.maxY <= bodyHeight
      {
        return .caption
      }
      return .paragraph
    }

    func join(after previous: Line, in block: ReadingBlock.Kind, column: CGRect) -> String? {
      let height = min(bounds.height, previous.bounds.height)
      guard [.paragraph, .listItem, .caption].contains(block),
        previous.bounds.minY - bounds.maxY < height * 0.55,
        abs(bounds.height - previous.bounds.height) < height * 0.15,
        block == .listItem || bounds.minX - previous.bounds.minX < height * 0.7
      else { return nil }
      if previous.text.last == "-" || previous.text.last == "\u{00ad}" { return "" }
      let remaining = column.maxX - previous.bounds.maxX
      if remaining > max(height * 3, column.width * 0.28) {
        return previous.text.last?.isPunctuation == true ? nil : "\n"
      }
      let boundary = previous.text.suffix(1) + text.prefix(1)
      if boundary.wholeMatch(of: /[\p{Han}\p{Hiragana}\p{Katakana}。、]{2}/) != nil { return "" }
      return " "
    }
  }

  static func compose(_ rows: [Line], crop: CGRect) -> [ReadingBlock]? {
    let lines = rows.filter { !$0.text.isEmpty }
    guard !lines.contains(where: \.crossesGutter),
      lines.contains(where: { $0.text.contains(where: \.isLetter) }) else { return nil }
    let heights = lines.map(\.bounds.height).sorted()
    let bodyHeight = heights[(heights.count - 1) / 2]
    let column = lines.reduce(CGRect.null) { $0.union($1.bounds) }
    var result: [ReadingBlock] = []
    var previous: Line?
    for line in rows {
      guard !Task.isCancelled else { return nil }
      defer { previous = line }
      let kind = line.role(bodyHeight: bodyHeight, previous: previous)
      if let previous, let last = result.last?.kind {
        let gap = previous.bounds.minY - line.bounds.maxY
        let height = min(previous.bounds.height, line.bounds.height)
        guard gap > -height * 0.4 else { return nil }
        if kind == .paragraph, let separator = line.join(after: previous, in: last, column: column)
        {
          if previous.text.last == "\u{00ad}" { result[result.count - 1].text.removeLast() }
          result[result.count - 1].text += separator + line.text
          result[result.count - 1].bounds = result[result.count - 1].bounds.union(line.bounds)
          continue
        }
      }
      let bounds = kind == .equation
        ? line.bounds.insetBy(dx: -2, dy: -2).intersection(crop) : line.bounds
      result.append(ReadingBlock(kind: kind, text: line.text, bounds: bounds))
    }
    return result
  }
}

private extension CGRect {
  var isUsable: Bool {
    !isEmpty && !isInfinite && minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite
  }
}
