import Foundation

#if os(iOS)
  import UIKit
#endif

struct MusicTransferKey: Hashable, Sendable {
  let account: String
  let job: UUID
  let song: String

  init(account: String, job: MusicDownloadJob, track: MusicItem) {
    self.account = account
    self.job = job.id
    song = DownloadKey(library: job.group.library, track: track.id).stem
  }

  init?(_ value: String?) {
    guard let parts = value?.split(separator: ".", omittingEmptySubsequences: false),
      parts.count == 3, let job = UUID(uuidString: String(parts[1])),
      [parts[0], parts[2]].allSatisfy({ $0.count == 64 && $0.allSatisfy(\.isHexDigit) })
    else { return nil }
    self.account = String(parts[0])
    self.job = job
    song = String(parts[2])
  }

  var tag: String { "\(account).\(job.uuidString).\(song)" }

  func directory(_ root: URL) -> URL {
    root.appendingPathComponent(account + ".downloads", isDirectory: true)
      .appendingPathComponent(job.uuidString + ".job", isDirectory: true)
  }
}

@MainActor final class MusicTransferBatch {
  typealias Delivery = (MusicItem, Result<URL, Error>)
  let deliveries: AsyncStream<Delivery>
  private let sink: AsyncStream<Delivery>.Continuation
  let job: UUID
  private var waiting: [MusicTransferKey: MusicItem]
  private var tasks: [MusicTransferKey: URLSessionDownloadTask] = [:]
  var hasOutstandingRequests: Bool { !tasks.isEmpty }

  init(job: UUID, waiting: [MusicTransferKey: MusicItem]) {
    self.job = job
    self.waiting = waiting
    (deliveries, sink) = AsyncStream.makeStream()
  }

  func associate(_ task: URLSessionDownloadTask, key: MusicTransferKey) {
    tasks[key] = task
    if task.state == .suspended { task.resume() }
  }

  func expects(_ task: URLSessionTask, for key: MusicTransferKey) -> Bool {
    tasks[key]?.taskIdentifier == task.taskIdentifier
  }

  func deliver(_ result: Result<URL, Error>, key: MusicTransferKey, task: URLSessionTask? = nil) {
    if let task, !expects(task, for: key) { return }
    guard let track = waiting.removeValue(forKey: key) else { return }
    tasks[key] = nil
    sink.yield((track, result))
    if waiting.isEmpty { sink.finish() }
  }

  func cancel() {
    for task in tasks.values { task.cancel() }
    tasks = [:]
    waiting = [:]
    sink.finish()
  }
}

@MainActor final class MusicTransferSession: NSObject, @preconcurrency URLSessionDownloadDelegate {
  var identifier: String? { configuration.identifier }
  private let root: URL
  private let configuration: URLSessionConfiguration
  let batchSize: Int
  private lazy var session = URLSession(
    configuration: configuration, delegate: self, delegateQueue: .main)
  private var active: MusicTransferBatch?
  private var completion: (() -> Void)?
  private var receivedEvents = false
  private var handedOff = false
  private var deadline: Task<Void, Never>?
  #if os(iOS)
    private var preparation = UIBackgroundTaskIdentifier.invalid
  #endif

  static func configuration(identifier: String = "dev.jukebox.ios.music.downloads")
    -> URLSessionConfiguration
  {
    let value = URLSessionConfiguration.background(withIdentifier: identifier)
    value.isDiscretionary = false
    #if os(iOS)
      value.sessionSendsLaunchEvents = true
    #endif
    value.httpMaximumConnectionsPerHost = 3
    value.httpCookieStorage = nil
    value.urlCredentialStorage = nil
    value.urlCache = nil
    value.timeoutIntervalForResource = 24 * 60 * 60
    return value
  }

  init(
    root: URL, configuration: URLSessionConfiguration = MusicTransferSession.configuration(),
    batchSize: Int = 40
  ) {
    self.root = root
    self.configuration = configuration
    self.batchSize = min(max(batchSize, 1), 40)
  }

  func prepare() {
    #if os(iOS)
      guard preparation == .invalid, UIApplication.shared.applicationState == .active else {
        return
      }
      preparation = UIApplication.shared.beginBackgroundTask(withName: "Queue music downloads") {
        [weak self] in self?.endPreparation()
      }
    #endif
  }

  private func endPreparation() {
    #if os(iOS)
      guard preparation != .invalid else { return }
      UIApplication.shared.endBackgroundTask(preparation)
      preparation = .invalid
    #endif
  }

  func reconnect(completion: @escaping () -> Void) {
    finishEvents()
    self.completion = completion
    _ = session
    deadline = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(20)) } catch { return }
      self?.finishEvents()
    }
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    receivedEvents = true
    if handedOff { finishEvents() }
  }

  func checkpoint() {
    endPreparation()
    guard completion != nil else { return }
    handedOff = true
    if receivedEvents { finishEvents() }
  }

  private func finishEvents() {
    deadline?.cancel()
    deadline = nil
    let handler = completion
    completion = nil
    receivedEvents = false
    handedOff = false
    handler?()
  }

  func begin(
    job: MusicDownloadJob, account: String,
    requests: [(MusicItem, URLRequest)]
  ) async throws -> MusicTransferBatch {
    try Task.checkCancellation()
    let existing = await session.allTasks
    try Task.checkCancellation()
    let entries = requests.map { track, request in
      (MusicTransferKey(account: account, job: job, track: track), track, request)
    }
    guard let first = entries.first, active == nil else { throw CancellationError() }
    guard Set(entries.map { $0.0 }).count == entries.count else {
      throw ClientError.invalidResponse
    }
    let folder = first.0.directory(root)
    let staged = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil)
    var saved: [String: URL] = [:]
    for file in staged where SongExport.supportsFormat(file.pathExtension) {
      saved[file.deletingPathExtension().lastPathComponent] = file
    }
    let batch = MusicTransferBatch(
      job: job.id, waiting: Dictionary(uniqueKeysWithValues: entries.map { ($0.0, $0.1) }))
    active = batch
    var reusable: [MusicTransferKey: URLSessionDownloadTask] = [:]
    for task in existing {
      guard let download = task as? URLSessionDownloadTask,
        let key = MusicTransferKey(task.taskDescription), key.account == account,
        key.job == job.id, reusable[key] == nil, saved[key.song] == nil,
        task.state == .running || task.state == .suspended,
        entries.contains(where: { $0.0 == key && $0.2.url == task.originalRequest?.url })
      else {
        task.cancel()
        continue
      }
      reusable[key] = download
    }
    for (key, _, request) in entries {
      if let url = saved[key.song] {
        batch.deliver(.success(url), key: key)
      } else {
        let task = reusable[key] ?? session.downloadTask(with: request)
        task.taskDescription = key.tag
        batch.associate(task, key: key)
      }
    }
    if batch.hasOutstandingRequests { checkpoint() }
    return batch
  }

  func cancel(_ job: UUID) {
    guard let active, active.job == job else { return }
    active.cancel()
    self.active = nil
  }

  func cancelDetached(_ jobs: Set<UUID>) {
    guard !jobs.isEmpty else { return }
    session.getAllTasks { tasks in
      for task in tasks {
        if let key = MusicTransferKey(task.taskDescription), jobs.contains(key.job) {
          task.cancel()
        }
      }
    }
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    guard
      totalBytesWritten > MediaDownload.maximumBytes
        || totalBytesExpectedToWrite > MediaDownload.maximumBytes
    else { return }
    downloadTask.cancel()
    if let key = MusicTransferKey(downloadTask.taskDescription) {
      active?.deliver(.failure(URLError(.dataLengthExceedsMaximum)), key: key, task: downloadTask)
    }
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    guard let key = MusicTransferKey(downloadTask.taskDescription) else { return }
    if let active, active.job == key.job, !active.expects(downloadTask, for: key) { return }
    let result = Result<URL, Error> {
      guard let response = downloadTask.response, let url = downloadTask.originalRequest?.url,
        response.url == url, downloadTask.currentRequest?.url == url
      else { throw ClientError.invalidResponse }
      let http = try MediaDownload.validate(response)
      let format = try SongExport.format(http)
      try MediaDownload.checkSize(location)
      let folder = key.directory(root)
      guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("intent").path)
      else { throw CancellationError() }
      let target = folder.appendingPathComponent(key.song).appendingPathExtension(format)
      #if os(iOS)
        try FileManager.default.setAttributes(
          [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
          ofItemAtPath: location.path)
      #endif
      try FileManager.default.moveItem(at: location, to: target)
      return target
    }
    active?.deliver(result, key: key, task: downloadTask)
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let key = MusicTransferKey(task.taskDescription) else { return }
    active?.deliver(.failure(error ?? ClientError.invalidResponse), key: key, task: task)
  }

  func invalidate() {
    active?.cancel()
    active = nil
    session.invalidateAndCancel()
    endPreparation()
    finishEvents()
  }
}
