import PDFKit
import Vision

struct ScannedPage: Codable, Equatable, Sendable {
  let rotation: Int
  let paragraphs: [String]
  var readerPreferred = false

  var text: String { paragraphs.joined(separator: "\n\n") }
  var content: ReaderPageContent {
    ReaderPageContent(blocks: paragraphs.map {
      ReadingBlock(kind: .paragraph, text: $0, bounds: .zero)
    }, illustrations: [:])
  }

  static func image(of page: PDFPage) -> CGImage? {
    guard page.document?.allowsCopying == true, let pdf = page.pageRef else { return nil }
    let box = pdf.getBoxRect(.cropBox).intersection(pdf.getBoxRect(.mediaBox))
    guard box.width.isFinite, box.height.isFinite, !box.isEmpty,
      (0.1...10).contains(box.width / box.height) else { return nil }
    let scale = 2048 / max(box.width, box.height)
    let rotated = !page.rotation.isMultiple(of: 180)
    let width = Int(((rotated ? box.height : box.width) * scale).rounded())
    let height = Int(((rotated ? box.width : box.height) * scale).rounded())
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(bounds)
    context.concatenate(pdf.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
    context.clip(to: box)
    context.drawPDFPage(pdf)
    return context.makeImage()
  }

  @concurrent static func recognize(_ image: CGImage, rotation: Int) async throws -> ScannedPage {
    try Task.checkCancellation()
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    request.automaticallyDetectsLanguage = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    try Task.checkCancellation()
    let rows = (request.results ?? []).compactMap { observation -> PDFReadingText.Line? in
      guard let candidate = observation.topCandidates(1).first,
        !candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
      let box = VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height)
      return .init(text: candidate.string, bounds: box)
    }
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    let lines = PDFReadingText.proseColumns(rows, crop: bounds)
      ?? PDFReadingText.compose(rows, crop: bounds)
    let strings = lines?.map(\.text) ?? rows.map(\.text)
    guard strings.count <= 1024, strings.reduce(0, { $0 + $1.utf8.count }) <= 65_536 else {
      throw ClientError.invalidResponse
    }
    return ScannedPage(rotation: rotation, paragraphs: strings)
  }
}

struct ReaderAccess: Sendable {
  private let account: CatalogSnapshotAccess
  private let library: String?
  let cache: ScanCache?

  init?(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    guard let access else { return nil }
    account = access
    library = item.libraryID
    cache = ScanCache(item, access: access)
  }

  var isAccessible: Bool {
    get async { await account.storage.allowsReading(account, in: library) }
  }
}

struct ScanCache: Sendable {
  let access: CatalogSnapshotAccess
  let library: String
  let prefix: String

  static func owns(_ filename: String) -> Bool {
    let bytes = filename.utf8
    let suffix = bytes.dropFirst(64)
    guard suffix.first == 45, pageIndex(suffix.dropFirst()) != nil else { return false }
    return bytes.prefix(64).allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  private static func pageIndex(_ suffix: String.UTF8View.SubSequence) -> Int? {
    let name = String(decoding: suffix, as: UTF8.self)
    guard let index = Int(name), index >= 0, name == String(index) else { return nil }
    return index
  }

  func index(of filename: String) -> Int? {
    guard filename.hasPrefix(prefix) else { return nil }
    return Self.pageIndex(filename.utf8.dropFirst(prefix.utf8.count))
  }

  init?(_ item: LibraryMedia, access: CatalogSnapshotAccess?) {
    guard let access, item.kind == .book, item.canDownload != false,
      let library = item.libraryID, !library.isEmpty, let revision = item.revision, !revision.isEmpty
    else { return nil }
    self.access = access
    self.library = library
    prefix = storageKey(["local-text-1", library, item.id, item.sourceID ?? "", revision,
      String(item.fileSize ?? 0), Locale.current.identifier]) + "-"
  }

  func storedPages() async throws -> Set<Int> {
    try await access.storage.storedScans(self)
  }

  func read(at index: Int) async throws -> ScannedPage? {
    try await access.storage.readScan(self, at: index)
  }

  func write(_ scan: ScannedPage, at index: Int) async throws {
    try await access.storage.writeScan(scan, at: index, cache: self)
  }
}
