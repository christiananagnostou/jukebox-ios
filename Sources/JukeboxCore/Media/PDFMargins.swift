import CoreGraphics

enum PDFMargins {
  static func crop(_ content: CGRect, within box: CGRect, transform: CGAffineTransform) -> CGRect {
    let display = box.applying(transform)
    let visible = CGRect(x: display.minX + display.width * content.minX,
      y: display.minY + display.height * (1 - content.maxY),
      width: display.width * content.width, height: display.height * content.height)
    let result = visible.applying(transform.inverted()).intersection(box)
    return result.isEmpty || !result.isFiniteRect ? box : result
  }

  static func content(in image: CGImage) -> CGRect {
    let w = image.width, h = image.height
    guard (16...1024).contains(w), (16...1024).contains(h) else { return .unitPage }
    var pixels = [UInt8](repeating: 255, count: w * h)
    return pixels.withUnsafeMutableBytes { buffer in
      guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return .unitPage }
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return content(UnsafeBufferPointer(buffer.bindMemory(to: UInt8.self)), width: w, height: h)
    }
  }

  static func content(_ pixels: UnsafeBufferPointer<UInt8>, width w: Int, height h: Int) -> CGRect {
    guard (16...1024).contains(w), (16...1024).contains(h), pixels.count == w * h else { return .unitPage }
    var edges = [Int]()
    for x in 0..<w {
      edges.append(Int(pixels[x]))
      edges.append(Int(pixels[(h - 1) * w + x]))
    }
    for y in 0..<h {
      edges.append(Int(pixels[y * w]))
      edges.append(Int(pixels[y * w + w - 1]))
    }
    edges.sort()
    let paper = edges[edges.count / 2]
    guard paper >= 175 else { return .unitPage }
    var left = w, top = h, right = 0, bottom = 0, count = 0
    for y in 0..<h {
      for x in 0..<w where Int(pixels[y * w + x]) < paper - 24 {
        left = min(left, x)
        right = max(right, x)
        top = min(top, y)
        bottom = max(bottom, y)
        count += 1
      }
    }
    guard count >= 24, right - left >= w / 4, bottom - top >= h / 6 else { return .unitPage }
    func inset(_ distance: Int, _ side: Int) -> CGFloat {
      min(0.22, max(0, CGFloat(distance) / CGFloat(side) - 0.018))
    }
    let x = inset(left, w), y = inset(top, h)
    return CGRect(x: x, y: y, width: 1 - x - inset(w - 1 - right, w),
      height: 1 - y - inset(h - 1 - bottom, h))
  }
}

extension CGRect {
  static let unitPage = CGRect(x: 0, y: 0, width: 1, height: 1)
  fileprivate var isFiniteRect: Bool { minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite }
}
