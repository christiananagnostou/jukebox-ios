import Foundation
import ImageIO
import UniformTypeIdentifiers

private func imageSource(_ data: Data) -> CGImageSource? {
  guard !Task.isCancelled else { return nil }
  return CGImageSourceCreateWithData(
    data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
}

func artworkThumbnail(_ source: CGImageSource, edge: Int) -> CGImage? {
  guard !Task.isCancelled else { return nil }
  return CGImageSourceCreateThumbnailAtIndex(
    source, 0,
    [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: edge,
    ] as CFDictionary)
}

func artworkPNG(_ image: CGImage) -> Data? {
  guard !Task.isCancelled else { return nil }
  let output = NSMutableData()
  guard let destination = CGImageDestinationCreateWithData(
    output, UTType.png.identifier as CFString, 1, nil) else { return nil }
  CGImageDestinationAddImage(destination, image, nil)
  return CGImageDestinationFinalize(destination) ? output as Data : nil
}

enum MusicCoverThumbnail {
  @concurrent static func prepare(_ data: Data) async -> Data? {
    let result = make(data)
    return Task.isCancelled ? nil : result
  }

  nonisolated static func make(_ data: Data, edge: Int = 600) -> Data? {
    guard data.count <= 3_000_000, let source = imageSource(data),
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
      let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
      width.doubleValue > 0, height.doubleValue > 0,
      width.doubleValue * height.doubleValue <= 100_000_000
    else { return nil }
    let type = CGImageSourceGetType(source) as String?
    if [UTType.jpeg.identifier, UTType.png.identifier].contains(type ?? ""),
      CGImageSourceGetCount(source) == 1, max(width.doubleValue, height.doubleValue) <= Double(edge),
      CGImageSourceGetStatus(source) == .statusComplete
    {
      return data
    }
    guard let image = artworkThumbnail(source, edge: edge), !Task.isCancelled else { return nil }
    return artworkPNG(image)
  }
}

struct ArtworkTone: Equatable, Sendable {
  let red: Double
  let green: Double
  let blue: Double

  @concurrent static func extract(from data: Data) async -> Self? {
    guard let source = imageSource(data), let image = artworkThumbnail(source, edge: 16) else { return nil }
    return await extract(from: image)
  }

  @concurrent static func extract(from image: CGImage) async -> Self? {
    guard !Task.isCancelled else { return nil }
    var pixels = [UInt8](repeating: 0, count: 16 * 16 * 4)
    let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: 16, height: 16,
          bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
      return true
    }
    guard drawn, !Task.isCancelled else { return nil }
    var red = 0.0
    var green = 0.0
    var blue = 0.0
    var count = 0.0
    for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] > 32 {
      red += Double(pixels[index])
      green += Double(pixels[index + 1])
      blue += Double(pixels[index + 2])
      count += 255
    }
    guard count > 0 else { return nil }
    return ArtworkTone(red: red / count, green: green / count, blue: blue / count)
  }
}
