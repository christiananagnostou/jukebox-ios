import CoreGraphics
import Foundation
import Synchronization

extension LibraryMedia {
  var needsPDFCover: Bool {
    kind == .book && imageTag == nil && (format == nil || format?.lowercased() == "pdf")
  }
}

extension MediaCatalogServing {
  func pdfCover(_ item: LibraryMedia) async throws -> CGImage { throw ClientError.unavailable }
}

extension FixtureCatalog {
  func pdfCover(_ item: LibraryMedia) async throws -> CGImage {
    guard item.needsPDFCover else { throw ClientError.invalidResponse }
    return try await PDFCover.file(
      source.deletingLastPathComponent().appendingPathComponent("shores.pdf")
    ).image()
  }
}

extension JellyfinClient {
  func pdfCover(_ item: LibraryMedia) async throws -> CGImage {
    guard item.needsPDFCover, JellyfinID.valid(item.id) else { throw ClientError.invalidResponse }
    var request = try authorizedRequest("Items/\(item.id)/Download")
    request.allowsConstrainedNetworkAccess = false
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    return try await PDFCover.remote(request, pdfCoverTransport).image()
  }
}

enum PDFCover: Sendable {
  case file(URL)
  case remote(URLRequest, any HTTPTransport)

  static let blockSize = 128 * 1024
  static let maximumBlocks = 16
  private static let workers: OperationQueue = {
    let queue = OperationQueue()
    queue.name = "Jukebox.PDFCover"
    queue.qualityOfService = .utility
    queue.maxConcurrentOperationCount = 2
    return queue
  }()

  func image() async throws -> CGImage {
    let cancellation = CoverCancellation()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        Self.workers.addOperation {
          continuation.resume(with: Result {
            try cancellation.check()
            switch self {
            case .file(let url):
              guard url.isFileURL else { throw ClientError.invalidResponse }
              return try Self.render(CGPDFDocument(url as CFURL))
            case .remote(let request, let transport):
              let pages = PDFBlocks(request: request, transport: transport, cancellation: cancellation)
              let bitmap = try Self.render(CGPDFDocument(try pages.provider()))
              if let error = pages.failure { throw error }
              return bitmap
            }
          })
        }
      }
    } onCancel: { cancellation.cancel() }
  }

  private static func render(_ document: CGPDFDocument?) throws -> CGImage {
    guard let document, document.isUnlocked, let first = document.page(at: 1) else {
      throw ClientError.invalidResponse
    }
    let bounds = first.getBoxRect(.cropBox)
    guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0
    else { throw ClientError.invalidResponse }
    let edge = max(bounds.width, bounds.height)
    let rotated = first.rotationAngle % 180 != 0
    let width = Int((((rotated ? bounds.height : bounds.width) / edge) * 480).rounded())
    let height = Int((((rotated ? bounds.width : bounds.height) / edge) * 480).rounded())
    guard width > 0, height > 0,
      let canvas = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw ClientError.invalidResponse }
    let rect = CGRect(x: 0, y: 0, width: width, height: height)
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(rect)
    canvas.concatenate(
      first.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
    canvas.drawPDFPage(first)
    guard let image = canvas.makeImage() else { throw ClientError.invalidResponse }
    return image
  }
}

private final class CoverCancellation: Sendable {
  private let cancelled = Atomic<Bool>(false)
  private let current = Mutex<Task<Void, Never>?>(nil)

  func check() throws {
    if cancelled.load(ordering: .relaxed) { throw CancellationError() }
  }

  func cancel() {
    cancelled.store(true, ordering: .relaxed)
    current.withLock { $0 }?.cancel()
  }

  func read(_ request: URLRequest, using transport: any HTTPTransport, until deadline: DispatchTime)
    throws -> HTTPReply
  {
    try check()
    let available = DispatchSemaphore(value: 0)
    let reply = Mutex<Result<HTTPReply, Error>?>(nil)
    let fetch = Task {
      defer { available.signal() }
      do {
        try check()
        let value = try await transport.send(request)
        reply.withLock { $0 = .success(value) }
      } catch {
        reply.withLock { $0 = .failure(error) }
      }
    }
    current.withLock { $0 = fetch }
    defer { current.withLock { $0 = nil } }
    if cancelled.load(ordering: .relaxed) { fetch.cancel() }
    guard available.wait(timeout: deadline) == .success else {
      fetch.cancel()
      throw URLError(.timedOut)
    }
    try check()
    guard let result = reply.withLock({ $0 }) else { throw ClientError.invalidResponse }
    return try result.get()
  }
}

private final class PDFBlocks {
  let request: URLRequest
  let transport: any HTTPTransport
  let cancellation: CoverCancellation
  private let deadline = DispatchTime.now() + 8
  private let lock = NSLock()
  private var size: Int?
  private var blocks: [Int: Data] = [:]
  private(set) var failure: (any Error)?

  init(request: URLRequest, transport: any HTTPTransport, cancellation: CoverCancellation) {
    self.request = request
    self.transport = transport
    self.cancellation = cancellation
  }

  func provider() throws -> CGDataProvider {
    let head = try block(at: 0)
    guard head.starts(with: "%PDF-".utf8), let size else { throw ClientError.invalidResponse }
    if size == head.count {
      guard let provider = CGDataProvider(data: head as CFData) else { throw ClientError.invalidResponse }
      return provider
    }
    var callbacks = CGDataProviderDirectCallbacks(
      version: 0, getBytePointer: nil, releaseBytePointer: nil,
      getBytesAtPosition: { context, buffer, offset, count in
        guard let context else { return 0 }
        return Unmanaged<PDFBlocks>.fromOpaque(context).takeUnretainedValue()
          .read(buffer, offset: Int(offset), count: count)
      },
      releaseInfo: { context in
        if let context { Unmanaged<PDFBlocks>.fromOpaque(context).release() }
      })
    let retained = Unmanaged.passRetained(self)
    guard let provider = CGDataProvider(
      directInfo: retained.toOpaque(), size: off_t(size), callbacks: &callbacks)
    else {
      retained.release()
      throw ClientError.invalidResponse
    }
    return provider
  }

  private func read(_ buffer: UnsafeMutableRawPointer, offset: Int, count: Int) -> Int {
    lock.lock()
    defer { lock.unlock() }
    guard failure == nil, let size, offset >= 0, offset < size else { return 0 }
    let length = min(count, size - offset)
    var copied = 0
    do {
      while copied < length {
        let cursor = offset + copied
        let base = cursor - cursor % PDFCover.blockSize
        let chunk = try block(at: base)
        let start = cursor - base
        let amount = min(length - copied, chunk.count - start)
        chunk.copyBytes(to: buffer.advanced(by: copied).assumingMemoryBound(to: UInt8.self),
          from: start..<(start + amount))
        copied += amount
      }
      return length
    } catch {
      failure = error
      return 0
    }
  }

  private func block(at start: Int) throws -> Data {
    try cancellation.check()
    if let block = blocks[start] { return block }
    guard blocks.count < PDFCover.maximumBlocks else { throw URLError(.dataLengthExceedsMaximum) }
    guard DispatchTime.now() < deadline else { throw URLError(.timedOut) }
    var query = request
    let end = min(size ?? Int.max, start + PDFCover.blockSize) - 1
    query.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
    let reply = try cancellation.read(query, using: transport, until: deadline)
    if reply.status == 200, start == 0, reply.contentRange == nil,
      reply.data.count <= PDFCover.blockSize
    {
      size = reply.data.count
    } else {
      guard reply.status == 206, let range = reply.contentRange,
        let suffix = range.split(separator: "/").last, let total = Int(suffix),
        (1...512 * 1024 * 1024).contains(total), size == nil || size == total,
        range == "bytes \(start)-\(min(end, total - 1))/\(total)",
        reply.data.count == min(end + 1, total) - start
      else { throw ClientError.invalidResponse }
      size = total
    }
    blocks[start] = reply.data
    return reply.data
  }
}
