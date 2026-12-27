import PDFKit

extension PDFReadingText {
  static func proseColumns(_ rows: [Line], crop: CGRect) -> [ReadingBlock]? {
    guard rows.count >= 12, !rows.contains(where: { $0.code || $0.crossesGutter }) else { return nil }
    let height = rows.map(\.bounds.height).sorted()[rows.count / 2]
    let left = rows.filter { $0.bounds.maxX < crop.midX }.sorted { $0.bounds.midY > $1.bounds.midY }
    let right = rows.filter { $0.bounds.minX > crop.midX }.sorted { $0.bounds.midY > $1.bounds.midY }
    guard left.count + right.count == rows.count, min(left.count, right.count) >= 6,
      let end = left.map(\.bounds.maxX).max(), let start = right.map(\.bounds.minX).min(),
      (height...height * 6).contains(start - end) else { return nil }
    func paragraph(_ lines: [Line]) -> Bool {
      let full = lines.count { line in
        line.bounds.width >= crop.width * 0.23
          && line.text.split(whereSeparator: \.isWhitespace).count >= 4
          && line.text.filter(\.isLetter).count >= 16
      }
      return full * 3 >= lines.count * 2
        && lines.contains { $0.text.last?.isPunctuation == true }
        && lines.allSatisfy { !$0.text.contains(/[\p{Arabic}\p{Hebrew}]/) }
    }
    guard paragraph(left), paragraph(right),
      let first = compose(left, crop: crop), let second = compose(right, crop: crop) else { return nil }
    return first + second
  }
}

enum PDFContents {
  static func chapters(in document: PDFDocument) -> [BookGuide.Chapter] {
    guard document.allowsCopying else { return [] }
    var chapters: [BookGuide.Chapter] = []
    var seen = Set<Int>()
    for index in 0..<min(24, document.pageCount) {
      guard !Task.isCancelled, let page = document.page(at: index) else { break }
      var links: [BookGuide.Chapter] = []
      for link in page.annotations.prefix(512) {
        let area = link.bounds.intersection(page.bounds(for: .cropBox))
        guard !area.isEmpty, !area.isInfinite,
          let jump = link.action as? PDFActionGoTo,
          let target = jump.destination.page, target.document === document,
          let line = page.selection(for: area)?.string
        else { continue }
        let title = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let destination = document.index(for: target)
        guard (2...180).contains(title.count), title.contains(where: \.isLetter),
          destination > index, destination < document.pageCount else { continue }
        links.append(.init(page: destination, title: title))
      }
      guard Set(links.map(\.page)).count >= 2 else {
        if !chapters.isEmpty { break }
        continue
      }
      for link in links where seen.insert(link.page).inserted {
        chapters.append(link)
        if chapters.count == BookGuide.chapterLimit { break }
      }
      if chapters.count == BookGuide.chapterLimit { break }
    }
    return chapters.sorted { $0.page < $1.page }
  }
}
