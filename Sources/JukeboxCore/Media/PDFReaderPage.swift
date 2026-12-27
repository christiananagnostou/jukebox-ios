import PDFKit

extension ReaderPageContent {
  init?(_ page: PDFPage) {
    guard let source = page.pageRef else { return nil }
    let artwork = PDFArtwork(source: source, crop: page.bounds(for: .cropBox))
    let rows: [ReadingBlock]
    if let regular = PDFReadingText.blocks(on: page, images: artwork.figures) {
      rows = regular
    } else {
      guard !Task.isCancelled, artwork.hasBorder, let text = page.string,
        let recovered = PDFReadingText.blocks(on: page, images: artwork.withoutBorder),
        Self.retainsBody(recovered, of: text) else { return nil }
      rows = recovered
    }
    blocks = rows
    var images: [Int: CGImage] = [:]
    var pixelsLeft = Self.pixelBudget
    for (index, row) in rows.enumerated() where row.kind == .image || row.kind == .equation {
      guard !Task.isCancelled, images.count < Self.imageLimit,
        let image = artwork.render(row.bounds, pixelsLeft: pixelsLeft) else { return nil }
      pixelsLeft -= image.width * image.height
      images[index] = image
    }
    illustrations = images
  }

  static func retainsBody(_ blocks: [ReadingBlock], of source: String) -> Bool {
    let text = source.filter { !$0.isWhitespace }
    let body = blocks.map(\.text).joined().filter { !$0.isWhitespace }
    return text.count >= 160 && body.count * 100 >= text.count * 95 && text.contains(body)
  }
}

private final class PDFArtwork {
  let source: CGPDFPage
  let crop: CGRect
  private(set) var hasBorder = false

  init(source: CGPDFPage, crop: CGRect) {
    self.source = source
    self.crop = crop
  }

  func figures(excluding text: [CGRect]) -> [CGRect]? {
    detect(text, removeBorder: false)
  }

  func withoutBorder(excluding text: [CGRect]) -> [CGRect]? {
    detect(text, removeBorder: true)
  }

  private func detect(_ text: [CGRect], removeBorder: Bool) -> [CGRect]? {
    guard !Task.isCancelled, (0.1...10).contains(crop.width / crop.height) else { return nil }
    let scale = 384 / max(crop.width, crop.height)
    guard scale.isFinite, scale > 0 else { return nil }
    let width = Int((crop.width * scale).rounded(.up))
    let height = Int((crop.height * scale).rounded(.up))
    guard let canvas = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let data = canvas.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    draw(into: canvas, rect: crop, scale: scale)
    let stride = canvas.bytesPerRow
    let samples = [2, width / 2, width - 3].flatMap { x in
      [2, height - 3].map { y in Int(data[y * stride + x]) }
    }
    var paper = samples.sorted()[samples.count / 2]
    if removeBorder {
      let background = [width / 10, width / 2, width - width / 10].flatMap { x in
        [height / 16, height - height / 16].map { y in Int(data[y * stride + x]) }
      }
      paper = background.sorted()[background.count / 2]
    }
    for right in [false, true] {
      let edge = right ? width - 1 : 0
      var extent = 0
      for distance in 0..<max(1, width / 12) {
        let x = right ? edge - distance : distance
        let dark = (0..<height).count { data[$0 * stride + x] < 96 }
        if dark * 10 > height * 8 { extent = distance + 1 }
        else if distance > 0 { break }
      }
      guard extent >= 3, extent < width / 12 else { continue }
      hasBorder = true
      guard removeBorder else { continue }
      extent += 1
      let left = right ? width - extent : 0
      for y in 0..<height {
        for x in left..<(left + extent) { data[y * stride + x] = UInt8(paper) }
      }
    }
    canvas.setShouldAntialias(false)
    canvas.setFillColor(gray: CGFloat(paper) / 255, alpha: 1)
    for rect in text {
      canvas.fill(rect.insetBy(dx: -1 / scale, dy: -1 / scale))
    }

    var bands: [CGRect] = []
    for y in 0..<height {
      guard !Task.isCancelled else { return nil }
      let row = data.advanced(by: y * stride)
      var left = width
      var right = -1
      for x in 0..<width where abs(Int(row[x]) - paper) > 22 {
        left = min(x, left)
        right = x
      }
      guard right > left else { continue }
      let line = CGRect(x: left, y: y, width: right - left + 1, height: 1)
      if let last = bands.last, line.minY - last.maxY <= 3 {
        bands[bands.count - 1] = last.union(line)
      } else {
        bands.append(line)
      }
    }
    return bands.compactMap { band in
      guard band.width >= 12, band.height >= 6 else { return nil }
      let rect = CGRect(x: crop.minX + band.minX / scale,
        y: crop.minY + (CGFloat(height) - band.maxY) / scale,
        width: band.width / scale, height: band.height / scale)
        .insetBy(dx: -1 / scale, dy: -1 / scale).intersection(crop)
      if text.lazy.filter({ rect.contains($0) }).prefix(3).count == 3,
        isTextPanel(band, data: data, stride: stride, paper: paper) { return nil }
      return rect
    }
  }

  private func isTextPanel(
    _ box: CGRect, data: UnsafePointer<UInt8>, stride: Int, paper: Int
  ) -> Bool {
    let left = Int(box.minX), right = Int(box.maxX)
    var sides = 0
    var flatTint: Int?
    var outlined = true
    var shaded = true
    for y in Int(box.minY)..<Int(box.maxY) {
      let row = data.advanced(by: y * stride)
      func marked(_ x: Int) -> Bool { abs(Int(row[x]) - paper) > 22 }
      if (left..<(left + 3)).contains(where: marked), ((right - 3)..<right).contains(where: marked) {
        sides += 1
      }
      let inside = (left + 3)..<(right - 3)
      var marks = 0
      for x in inside where marked(x) {
        marks += 1
        let sample = Int(row[x])
        if let tint = flatTint {
          if abs(tint - sample) > 4 { shaded = false }
        } else {
          flatTint = sample
          shaded = abs(paper - sample) < 110
        }
      }
      if marks > 0 && marks < inside.count - 2 { outlined = false }
      if !outlined && !shaded { return false }
    }
    return (outlined || shaded) && sides * 10 >= 9 * Int(box.height)
  }

  func render(_ rect: CGRect, pixelsLeft: Int) -> CGImage? {
    let edge = CGFloat(ReaderPageContent.maximumEdge)
    let scale = min(4, edge / max(rect.width, rect.height))
    guard scale.isFinite, scale > 0 else { return nil }
    let width = Int(min(edge, ceil(rect.width * scale)))
    let height = Int(min(edge, ceil(rect.height * scale)))
    guard width > 0, height > 0, width * height <= pixelsLeft,
      let canvas = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    draw(into: canvas, rect: rect, scale: scale)
    return canvas.makeImage()
  }

  private func draw(into canvas: CGContext, rect: CGRect, scale: CGFloat) {
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
    canvas.scaleBy(x: scale, y: scale)
    canvas.translateBy(x: -rect.minX, y: -rect.minY)
    canvas.drawPDFPage(source)
  }
}
