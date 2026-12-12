import Foundation

final class BookDownload: NSObject, URLSessionDownloadDelegate, Sendable {
  private static let maximumBytes: Int64 = 512 * 1024 * 1024
  private static let formats: Set<String> = [
    "pdf", "epub", "cbz", "cbr", "cb7", "cbt", "mobi", "azw", "azw3", "zip", "rar", "7z",
  ]

  static func fetch(_ request: URLRequest) async throws -> URL {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 600
    let session = URLSession(configuration: configuration)
    defer { session.finishTasksAndInvalidate() }
    let (url, response) = try await session.download(for: request, delegate: BookDownload())
    defer { try? FileManager.default.removeItem(at: url) }
    try Task.checkCancellation()
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
      throw ClientError.forbidden
    }
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard size > 0, size <= maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
    let suffix = (response.suggestedFilename as NSString?)?.pathExtension.lowercased() ?? ""
    let format = response.mimeType == "application/pdf" ? "pdf" : suffix
    guard formats.contains(format) else { throw ClientError.invalidResponse }
    let target = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString
    ).appendingPathExtension(format)
    try FileManager.default.moveItem(at: url, to: target)
    return target
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    if totalBytesWritten > Self.maximumBytes || totalBytesExpectedToWrite > Self.maximumBytes {
      downloadTask.cancel()
    }
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {}
}
