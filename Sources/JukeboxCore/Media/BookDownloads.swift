import CoreGraphics
import Foundation
import Observation

@MainActor @Observable final class BookDownloads {
  struct Request: Identifiable, Sendable {
    enum Phase: Equatable, Sendable {
      case queued, downloading, failed(String)
    }
    let item: LibraryMedia
    var phase: Phase
    var id: DownloadedBook.ID { .init(item) }
  }

  let access: CatalogSnapshotAccess
  private(set) var saved: [DownloadedBook]
  private(set) var requests = [Request]()
  private(set) var removing = Set<DownloadedBook.ID>()
  private var service: (any MediaCatalogServing)?
  private var libraries: Set<String>?
  private var blocked: Set<DownloadedBook.ID>?
  private var pendingRevocations = Set<DownloadedBook.ID>()
  private var retired = false
  private let expired: @MainActor () -> Void
  @ObservationIgnored private var worker: Task<Void, Never>?

  init(
    saved: [DownloadedBook], access: CatalogSnapshotAccess, service: (any MediaCatalogServing)?,
    blocked: Set<DownloadedBook.ID>? = nil, expired: @escaping @MainActor () -> Void = {}
  ) {
    self.saved = saved
    self.blocked = blocked
    self.access = access
    self.service = service
    self.expired = expired
  }

  func connected(to service: (any MediaCatalogServing)?) {
    self.service = service
    if service == nil {
      worker?.cancel()
      requests.removeAll()
    }
  }

  func retire() {
    retired = true
    connected(to: nil)
    saved.removeAll()
  }

  func retainLibraries(_ ids: Set<String>) async throws {
    guard !retired, service != nil else { return }
    libraries = ids
    for request in requests where !ids.contains(request.id.library) {
      pendingRevocations.insert(request.id)
      cancel(request.item)
    }
    pendingRevocations.formUnion(saved.lazy.map(\.id).filter { !ids.contains($0.library) })
    saved.removeAll { !ids.contains($0.id.library) }
    var recovered: DownloadInventory?
    if let blocked {
      pendingRevocations.formUnion(blocked.filter { !ids.contains($0.library) })
      recovered = try? await access.storage.retryDownloadInventory(access)
      guard !retired, libraries == ids, self.blocked != nil else { return }
      if let recovered {
        let visible = recovered.blockedBooks ?? Set(recovered.books.map(\.id))
        pendingRevocations.formUnion(visible.filter { !ids.contains($0.library) })
      }
    }
    if !pendingRevocations.isEmpty {
      let revoked = pendingRevocations
      try await Task { [access] in
        try await access.storage.revokeBooks(revoked, access: access)
      }.value
      pendingRevocations.subtract(revoked)
    }
    guard !retired, libraries == ids, blocked != nil, pendingRevocations.isEmpty else { return }
    guard let recovered, recovered.blockedBooks == nil else { throw DownloadError.storage }
    saved = recovered.books.filter { ids.contains($0.id.library) }
    blocked = nil
  }

  func contains(_ item: LibraryMedia) -> Bool {
    savedItem(for: item) != nil
  }

  func savedItem(for item: LibraryMedia) -> LibraryMedia? {
    let id = DownloadedBook.ID(item)
    return saved.first { $0.id == id && $0.item.kind == item.kind }?.item
  }

  func file(for item: LibraryMedia) async throws -> URL? {
    guard contains(item) else { return nil }
    let url = try await access.storage.downloadedBookFile(item, access: access)
    try Task.checkCancellation()
    guard !retired, contains(item) else { throw CancellationError() }
    if url == nil { try await remove(item) }
    return url
  }

  func remove(_ item: LibraryMedia) async throws {
    let id = DownloadedBook.ID(item)
    guard contains(item), removing.insert(id).inserted else { return }
    defer { removing.remove(id) }
    try await access.storage.removeBook(id, access: access)
    saved.removeAll { $0.id == id }
  }

  func canSave(_ item: LibraryMedia) -> Bool {
    !retired && blocked == nil && service != nil && DownloadedBook.supports(item)
      && libraries?.contains(item.libraryID ?? "") != false
      && !pendingRevocations.contains(.init(item))
  }

  func phase(for item: LibraryMedia) -> Request.Phase? {
    requests.first { $0.id == DownloadedBook.ID(item) }?.phase
  }

  func add(_ item: LibraryMedia) {
    guard canSave(item), !contains(item) else { return }
    if case .failed = phase(for: item) { cancel(item) }
    guard phase(for: item) == nil else { return }
    requests.append(Request(item: item, phase: .queued))
    runNext()
  }

  func cancel(_ item: LibraryMedia) {
    if phase(for: item) == .downloading { worker?.cancel() }
    requests.removeAll { $0.id == DownloadedBook.ID(item) }
  }

  private func runNext() {
    guard worker == nil, let service, !retired,
      let index = requests.firstIndex(where: { $0.phase == .queued }) else { return }
    requests[index].phase = .downloading
    let request = requests[index]
    worker = Task(priority: .utility) {
      defer {
        worker = nil
        runNext()
      }
      do {
        let book = try await Self.transfer(request, using: service, access: access)
        guard !retired else { return }
        guard !Task.isCancelled, libraries?.contains(request.id.library) != false else {
          _ = await Task { [access] in try? await access.storage.removeBook(book.id, access: access) }.value
          return
        }
        saved.insert(book, at: 0)
        requests.removeAll { $0.id == request.id }
      } catch {
        guard !Task.isCancelled, let index = requests.firstIndex(where: { $0.id == request.id })
        else { return }
        if error as? ClientError == .unauthorized {
          retire()
          expired()
          return
        }
        requests[index].phase = .failed(Self.reason(error))
      }
    }
  }

  private static func reason(_ error: Error) -> String {
    switch error {
    case ClientError.forbidden: "Jellyfin didn’t allow this download."
    case ClientError.invalidResponse, DownloadError.unsupported: "This file can’t be opened offline."
    case URLError.dataLengthExceedsMaximum: "This file exceeds the 512 MB download limit."
    case is URLError, ClientError.unavailable: "Check your connection and try again."
    default: "Check available storage and try again."
    }
  }

  @concurrent private static func transfer(
    _ request: Request, using service: any MediaCatalogServing, access: CatalogSnapshotAccess
  ) async throws -> DownloadedBook {
    try Task.checkCancellation()
    let library = MediaLibrary(id: request.id.library, title: "", section: .books)
    let item = try await service.verifiedItem(request.item.id, kind: request.item.kind, in: library)
    guard DownloadedBook.ID(item) == request.id, DownloadedBook.supports(item)
    else { throw ClientError.forbidden }
    if let advertised = item.fileSize { try MediaDownload.checkLimit(advertised) }
    try Task.checkCancellation()
    let url = try await service.originalBook(item)
    defer { try? FileManager.default.removeItem(at: url) }
    try Task.checkCancellation()
    try MediaDownload.checkSize(url)
    let format = url.pathExtension.lowercased()
    if item.kind == .audioBook {
      guard DownloadedBook.audioFormats.contains(format) else { throw DownloadError.unsupported }
      try await SongExport(staged: url).checkPlayable()
    } else if format == "pdf" {
      guard let document = CGPDFDocument(url as CFURL), document.isUnlocked,
        document.numberOfPages > 0 else { throw ClientError.invalidResponse }
    } else {
      try BookArchive.validate(url, format: format)
    }
    try Task.checkCancellation()
    let cover = try await thumbnail(item, using: service, access: access)
    try Task.checkCancellation()
    return try await access.storage.installBook(item, staged: url, cover: cover, access: access)
  }

  @concurrent private static func thumbnail(
    _ item: LibraryMedia, using service: any MediaCatalogServing, access: CatalogSnapshotAccess
  ) async throws -> Data? {
    guard item.imageTag != nil else { return nil }
    if let cached = try? await access.storage.cachedArtwork(item.thumbnailKey, access: access) {
      return cached
    }
    try Task.checkCancellation()
    do {
      return MusicCoverThumbnail.make(try await service.mediaImage(item, fullSize: false))
    } catch ClientError.unauthorized {
      throw ClientError.unauthorized
    } catch {
      return nil
    }
  }
}

@MainActor struct OfflineBooksCatalog: MediaCatalogServing {
  let downloads: BookDownloads

  func mediaLibraries(for section: MediaSection) async throws -> [MediaLibrary] {
    guard section == .books else { return [] }
    return Set(downloads.saved.map(\.id.library)).sorted().map {
      MediaLibrary(id: $0, title: "Downloads", section: .books)
    }
  }

  func mediaFolders(_ library: MediaLibrary) async throws -> [MediaFolder] { [] }
  func mediaIndex(_ library: MediaLibrary) async throws -> MediaIndex { MediaIndex(years: [], genres: []) }
  func setMediaMark(_ mark: MediaMark, item: LibraryMedia, in library: MediaLibrary, value: Bool)
    async throws { throw ClientError.unavailable }
  func setBookFinished(id: String, kind: LibraryMedia.Kind?, in library: MediaLibrary, value: Bool, at date: Date?)
    async throws -> Date? { throw ClientError.unavailable }

  func mediaPage(_ query: MediaQuery, offset: Int) async throws -> MediaPage {
    var matches = downloads.saved.map(\.item).filter { item in
      item.libraryID == query.library.id && query.kinds.contains(item.kind)
        && (query.ids.isEmpty || query.ids.contains(item.id))
        && (query.selection?.contains(item.id) != false)
        && (query.credit.map { item.bookCredits.contains($0) } ?? true)
        && (!query.favorites || item.favorite)
    }
    if !query.text.isEmpty {
      let exact = matches.filter { $0.title.localizedStandardContains(query.text) }
      if exact.isEmpty {
        let ids = try await BookTitleIndex.matches(query.text, in: matches)
        try Task.checkCancellation()
        let current = Dictionary(downloads.saved.map { ($0.id, $0.item) }, uniquingKeysWith: { first, _ in first })
        matches = ids.compactMap { current[.init(library: query.library.id, item: $0)] }
      } else {
        matches = exact
      }
    }
    let page = Array(matches.dropFirst(offset).prefix(query.limit))
    let end = offset + page.count
    return MediaPage(items: page, next: end < matches.count ? end : nil, total: matches.count)
  }

  func mediaImage(_ item: LibraryMedia, fullSize: Bool) async throws -> Data {
    let access = downloads.access
    guard downloads.contains(item), let data = try await access.storage.bookCover(item, access: access)
    else { throw ClientError.unavailable }
    return data
  }

  func pdfCover(_ item: LibraryMedia) async throws -> CGImage {
    guard item.needsPDFCover, let url = try await downloads.file(for: item)
    else { throw ClientError.unavailable }
    return try await PDFCover.file(url).image()
  }

  func stream(_ item: LibraryMedia, transcode: Bool) async throws -> MediaSource {
    guard item.kind == .audioBook, let url = try await downloads.file(for: item)
    else { throw ClientError.unavailable }
    return MediaSource(url: url, quality: .original, preferPreciseTiming: true, serverDuration: item.duration)
  }

  func document(_ item: LibraryMedia) async throws -> URL { throw ClientError.unavailable }
}

private extension MediaCatalogServing {
  func originalBook(_ item: LibraryMedia) async throws -> URL {
    if item.kind == .book { return try await document(item) }
    if let client = self as? JellyfinClient {
      let request = try await client.authorizedRequest("Items/\(item.id)/Download")
      return try await MediaDownload.audiobook(request, format: item.format)
    }
    let source = try await stream(item, transcode: false).url
    guard source.isFileURL else { throw ClientError.unavailable }
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .appendingPathExtension(source.pathExtension)
    try FileManager.default.copyItem(at: source, to: copy)
    return copy
  }
}
