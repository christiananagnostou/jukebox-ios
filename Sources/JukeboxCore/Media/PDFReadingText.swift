import CoreText
import PDFKit

enum PDFReadingText {
  private static let byteLimit = 65_536
  private static let lineLimit = 512

  private struct Source {
    let text: String
    let crop: CGRect
    let characterCount: Int
  }

  private static func source(_ page: PDFPage) -> Source? {
    guard !Task.isCancelled, page.rotation == 0, page.document?.allowsCopying != false else { return nil }
    let crop = page.bounds(for: .cropBox)
    guard crop.isUsable else { return nil }
    let count = page.numberOfCharacters
    guard count <= byteLimit, let raw = page.string, raw.utf8.count <= byteLimit,
      raw.contains(where: \.isLetter) else { return nil }
    return Source(text: raw, crop: crop, characterCount: count)
  }

  static func blocks(
    on page: PDFPage, images: ([CGRect]) -> [CGRect]? = { _ in [] }
  ) -> [ReadingBlock]? {
    blocks(on: page, images: images, withoutBorder: { _ in nil })
  }

  static func blocks(
    on page: PDFPage, images: ([CGRect]) -> [CGRect]?, withoutBorder: ([CGRect]) -> [CGRect]?
  ) -> [ReadingBlock]? {
    guard let source = source(page), let rows = extract(page, source: source) else { return nil }
    let masks = rows.map(\.bounds)
    if let regular = layout(rows, on: page, source: source, pictures: images(masks)) { return regular }
    guard !Task.isCancelled,
      let recovered = layout(rows, on: page, source: source, pictures: withoutBorder(masks)),
      ReaderPageContent.retainsBody(recovered, of: source.text) else { return nil }
    return recovered
  }

  private static func extract(_ page: PDFPage, source: Source) -> [Line]? {
    guard let selection = page.selection(for: source.crop) else { return nil }
    let lines = selection.selectionsByLine()
    guard lines.count <= lineLimit else { return nil }
    let styled = page.attributedString
    var rows: [Line] = []
    var extracted = ""
    for line in lines {
      guard !Task.isCancelled, let value = line.string else { return nil }
      let code = fixedPitch(line, on: page, text: styled)
      let text = code ? value.trimmingCharacters(in: .whitespacesAndNewlines)
        : value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      if text.isEmpty { continue }
      let bounds = line.bounds(for: page).intersection(source.crop)
      guard bounds.isUsable else { return nil }
      let numbered = code && text.starts(with: /^\d{1,5}(?:\s|$)/)
      let gutter = !numbered && crossesGutter(page, line: line, value: value,
        height: bounds.height, characterCount: source.characterCount)
      rows.append(Line(text: text, bounds: bounds, crossesGutter: gutter, code: code))
      extracted += text.filter { !$0.isWhitespace }
    }
    guard !Task.isCancelled, extracted == source.text.filter({ !$0.isWhitespace }) else { return nil }
    return rows
  }

  private static func layout(
    _ lines: [Line], on page: PDFPage, source: Source, pictures: [CGRect]?
  ) -> [ReadingBlock]? {
    guard !Task.isCancelled, let pictures, pictures.count <= ReaderPageContent.imageLimit else { return nil }
    let crop = source.crop
    var rows = lines
    if pictures.isEmpty, canRead(source.text) {
      if let index = indexBlocks(rows, page: page, crop: crop) { return index }
      if let columns = proseColumns(rows, crop: crop) { return columns }
    }
    for index in rows.indices where rows[index].text.contains("\u{fffd}") {
      let bounds = rows[index].bounds.insetBy(dx: -1, dy: -1).intersection(crop)
      rows[index] = Line(text: "", bounds: bounds)
    }
    for image in pictures {
      let bounds = image.intersection(crop)
      guard bounds.isUsable else { return nil }
      rows.append(Line(text: "", bounds: bounds))
    }
    rows = joinedRuns(rows)
    removeMargins(&rows, page: page, crop: crop)
    return compose(preserveLayout(rows), crop: crop)
  }

  static func canRead(_ raw: String) -> Bool {
    raw.utf8.count <= byteLimit && !raw.contains("\u{fffd}") && raw.contains(where: \.isLetter)
  }

  private static func fixedPitch(_ line: PDFSelection, on page: PDFPage, text: NSAttributedString?) -> Bool {
    guard let text, line.numberOfTextRanges(on: page) == 1 else { return false }
    let range = line.range(at: 0, on: page)
    guard range.length > 0, range.location >= 0, range.location <= text.length - range.length else { return false }
    var fixed = 0
    text.enumerateAttribute(.font, in: range) { value, run, stop in
      #if canImport(UIKit)
        guard let font = value as? UIFont else { return }
      #else
        guard let font = value as? NSFont else { return }
      #endif
      if CTFontGetSymbolicTraits(font).contains(.traitMonoSpace) {
        fixed += run.length
      } else if run.length * 5 > range.length {
        stop.pointee = true
      }
    }
    return fixed * 5 >= range.length * 4
  }

  private static func crossesGutter(
    _ page: PDFPage, line: PDFSelection, value: String, height: CGFloat, characterCount: Int
  ) -> Bool {
    guard line.numberOfTextRanges(on: page) == 1 else { return true }
    let range = line.range(at: 0, on: page)
    let length = value.utf16.count
    guard (length...length + 1).contains(range.length), range.location >= 0,
      range.location <= characterCount - range.length else { return false }
    return value.utf16.enumerated().contains { offset, code in
      (code == 32 || code == 9 || code == 160)
        && page.characterBounds(at: range.location + offset).width > 1.8 * height
    }
  }

  private static func joinedRuns(_ lines: [Line]) -> [Line] {
    var result: [Line] = []
    for line in lines.sorted(by: { $0.bounds.maxY > $1.bounds.maxY }) {
      if let last = result.last, let combined = last.joined(with: line) {
        result[result.count - 1] = combined
      } else {
        result.append(line)
      }
    }
    return result
  }

  private static func preserveLayout(_ rows: [Line]) -> [Line] {
    var result: [Line] = []
    for row in rows {
      var current = row
      if row.crossesGutter {
        let tail = row.text.split(whereSeparator: \.isWhitespace).last
        if tail?.wholeMatch(of: /\d{1,4}/) != nil {
          current.crossesGutter = false
        } else {
          current = Line(text: "", bounds: row.bounds)
        }
      }
      while let last = result.last, current.overlaps(last) {
        current = Line(text: "", bounds: current.bounds.union(last.bounds))
        result.removeLast()
      }
      result.append(current)
    }
    return result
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

  static func repeats(_ line: Line, on page: PDFPage, top: Bool) -> Bool {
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
      guard let selection = neighbor.selection(for: strip) else { continue }
      let lines = joinedRuns(selection.selectionsByLine().compactMap { run -> Line? in
        guard let value = run.string else { return nil }
        let text = value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : Line(text: text, bounds: run.bounds(for: neighbor))
      })
      if let match = top ? lines.first : lines.last,
        key(match.text) == key(line.text), abs(match.bounds.height - line.bounds.height) <= 1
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
    var code = false

    func overlaps(_ previous: Line) -> Bool {
      previous.bounds.minY - bounds.maxY <= -0.4 * min(bounds.height, previous.bounds.height)
    }

    func joined(with other: Line) -> Line? {
      let height = min(bounds.height, other.bounds.height)
      guard !text.isEmpty, !other.text.isEmpty, !crossesGutter, !other.crossesGutter,
        abs(bounds.midY - other.bounds.midY) <= height * 0.26,
        max(bounds.height, other.bounds.height) < height * 1.5 else { return nil }
      let (left, right) = bounds.minX < other.bounds.minX ? (self, other) : (other, self)
      let gap = right.bounds.minX - left.bounds.maxX
      guard gap >= -0.2 * height else { return nil }
      if left.code && right.code && left.text.wholeMatch(of: /\d{1,5}/) != nil {
        let unit = left.bounds.width / CGFloat(left.text.count)
        let padding = Int(min(24, max(1, (gap / unit).rounded())))
        return Line(text: left.text + String(repeating: " ", count: padding) + right.text,
          bounds: bounds.union(other.bounds), code: true)
      }
      let wide = gap > 1.8 * height
      if wide && !left.isPageLabel && !right.isPageLabel { return nil }
      guard !left.text.contains(/[\p{Hebrew}\p{Arabic}]/), !right.text.contains(/[\p{Hebrew}\p{Arabic}]/)
      else { return nil }
      let separator = right.unspaced(after: left) || gap < 0.1 * height ? "" : " "
      return Line(text: left.text + separator + right.text, bounds: bounds.union(other.bounds),
        crossesGutter: wide, code: code && other.code)
    }

    private var isPageLabel: Bool {
      text.wholeMatch(of: /\d{1,5}|[ivxlcIVXLC]{1,8}/) != nil
    }

    private func unspaced(after previous: Line) -> Bool {
      let boundary = previous.text.suffix(1) + text.prefix(1)
      return boundary.wholeMatch(of: /[\p{Han}\p{Hiragana}\p{Katakana}。、]{2}/) != nil
    }

    func role(bodyHeight: CGFloat, previous: Line?) -> ReadingBlock.Kind {
      if text.isEmpty { return .image }
      if code { return .code }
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
      return unspaced(after: previous) ? "" : " "
    }
  }

  static func compose(_ rows: [Line], crop: CGRect) -> [ReadingBlock]? {
    let lines = rows.filter { !$0.text.isEmpty }
    guard !lines.contains(where: \.crossesGutter),
      lines.contains(where: { $0.text.contains(where: \.isLetter) }) else { return nil }
    let prose = lines.filter { !$0.code }
    let heights = (prose.isEmpty ? lines : prose).map(\.bounds.height).sorted()
    let bodyHeight = heights[(heights.count - 1) / 2]
    let column = lines.reduce(CGRect.null) { $0.union($1.bounds) }
    var result: [ReadingBlock] = []
    var previous: Line?
    for line in rows {
      guard !Task.isCancelled else { return nil }
      defer { previous = line }
      let kind = line.role(bodyHeight: bodyHeight, previous: previous)
      if let previous, let last = result.last?.kind {
        guard !line.overlaps(previous) else { return nil }
        if kind == .code, last == .code, previous.bounds.minY - line.bounds.maxY < line.bounds.height {
          let index = result.count - 1
          let unit = max(1, line.bounds.width / CGFloat(max(1, line.text.count)))
          let inset = (line.bounds.minX - result[index].bounds.minX) / unit
          let spaces = Int(min(24, max(0, inset.rounded())))
          result[index].text += "\n" + String(repeating: " ", count: spaces) + line.text
          result[index].bounds = result[index].bounds.union(line.bounds)
          continue
        }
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
