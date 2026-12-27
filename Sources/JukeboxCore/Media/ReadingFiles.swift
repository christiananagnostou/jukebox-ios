import Foundation

final class ReadingFile: Sendable {
  let url: URL
  let temporary: Bool

  init(_ url: URL, temporary: Bool) {
    self.url = url
    self.temporary = temporary
  }

  deinit { if temporary { try? FileManager.default.removeItem(at: url) } }
}

@MainActor final class ReadingFiles {
  @MainActor private final class Request {
    let item: LibraryMedia
    let read = MediaRead()
    var result: Result<ReadingFile, Error>?

    init(_ item: LibraryMedia) { self.item = item }

    func matches(_ other: LibraryMedia) -> Bool {
      guard DownloadedBook.ID(item) == DownloadedBook.ID(other),
        item.sourceID == other.sourceID, item.revision == other.revision,
        item.format == other.format, item.fileSize == other.fileSize else { return false }
      switch result {
      case nil: return true
      case .failure: return false
      case .success(let file):
        return item.libraryID?.isEmpty == false && item.revision?.isEmpty == false
          && FileManager.default.fileExists(atPath: file.url.path)
      }
    }
  }

  private var current: Request?
  private var expiry: Task<Void, Never>?

  func invalidate() {
    expiry?.cancel()
    expiry = nil
    current?.read.cancel()
    current = nil
  }

  func discard(_ url: URL) {
    if case .success(let file) = current?.result, file.url == url { invalidate() }
  }

  func open(_ item: LibraryMedia, fetch: @escaping @MainActor () async throws -> URL) async throws -> ReadingFile {
    try Task.checkCancellation()
    guard item.kind == .book, item.canDownload != false else {
      invalidate()
      throw ClientError.forbidden
    }
    let request: Request
    if let current, current.matches(item) {
      request = current
    } else {
      invalidate()
      request = Request(item)
      current = request
    }
    if request.result == nil {
      await request.read.run {
        do {
          let file = ReadingFile(try await fetch(), temporary: true)
          guard !Task.isCancelled else { return }
          request.result = .success(file)
        } catch {
          if !Task.isCancelled { request.result = .failure(error) }
        }
      }
    }
    guard request === current, let result = request.result else { throw CancellationError() }
    if case .success = result {
      expiry?.cancel()
      expiry = Task { [weak self, weak request] in
        do { try await Task.sleep(for: .seconds(90)) } catch { return }
        if !Task.isCancelled, self?.current === request { self?.invalidate() }
      }
    }
    try Task.checkCancellation()
    return try result.get()
  }
}
