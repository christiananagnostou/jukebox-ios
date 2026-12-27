import CoreGraphics

enum BookCoverFrame {
  static func display(_ image: CGImage) -> CGImage {
    let width = image.width
    let height = image.height
    guard (64...480).contains(width), (64...480).contains(height),
      let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self)
    else { return image }
    let page = CGRect(x: 0, y: 0, width: width, height: height)
    canvas.draw(image, in: page)
    let stride = canvas.bytesPerRow
    guard pixels[0] >= 242, pixels[width - 1] >= 242, pixels[(height - 1) * stride] >= 242,
      pixels[(height - 1) * stride + width - 1] >= 242 else { return image }
    var columns = Array(repeating: 0, count: width)
    var rows = Array(repeating: 0, count: height)
    for y in 0..<height {
      let row = pixels.advanced(by: y * stride)
      for x in 0..<width where row[x] < 231 {
        columns[x] += 1
        rows[y] += 1
      }
    }
    guard let x = innerEdges(columns, length: height), let y = innerEdges(rows, length: width),
      hasSolidSides(columns, edges: x, span: y.count), hasSolidSides(rows, edges: y, span: x.count),
      abs(CGFloat(x.count) / CGFloat(y.count) - 2 / 3) < 0.1
    else { return image }
    let rect = CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count)
    return image.cropping(to: rect) ?? image
  }

  private static func innerEdges(_ counts: [Int], length: Int) -> ClosedRange<Int>? {
    let threshold = length / 50
    guard let first = counts.firstIndex(where: { $0 > threshold }),
      let last = counts.lastIndex(where: { $0 > threshold }) else { return nil }
    let trailing = counts.count - 1 - last
    guard min(first, trailing) >= max(2, counts.count / 100),
      max(first, trailing) * 6 <= counts.count,
      abs(first - trailing) <= max(2, counts.count / 40)
    else { return nil }
    return first...last
  }

  private static func hasSolidSides(_ counts: [Int], edges: ClosedRange<Int>, span: Int) -> Bool {
    let inside = counts[edges]
    let solid = { (count: Int) in count * 5 >= span * 4 }
    return inside.prefix(3).contains(where: solid) && inside.suffix(3).contains(where: solid)
  }
}
