import AVFoundation
import AudioToolbox
import Foundation

enum QueuedTranscode {
  static let maximumBytes = 16 * 1024 * 1024

  static func canPrepare(_ source: MediaSource) -> Bool {
    guard source.serverTimeSeek, source.quality != .original, source.timeOrigin == 0,
      let scheme = source.url.scheme, ["http", "https"].contains(scheme),
      let seconds = source.serverDuration, seconds.isFinite, seconds > 0
    else { return false }
    return seconds * Double(source.quality.bitrate) / 8 <= Double(maximumBytes)
  }

  @discardableResult static func write(
    _ source: MediaSource, to file: URL, configuration: URLSessionConfiguration = .ephemeral
  ) async throws -> AVURLAsset {
    guard canPrepare(source), let expectedDuration = source.serverDuration else {
      throw ClientError.unavailable
    }
    try Task.checkCancellation()
    var request = source.upstreamRequest
    request.networkServiceType = .background
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    let recording: Completed = try await withCancellableDataTask { completion in
      let sink = FileReceiver(file: file, completion: completion)
      let session = URLSession(configuration: configuration, delegate: sink, delegateQueue: nil)
      let task = session.dataTask(with: request)
      task.priority = URLSessionTask.lowPriority
      return task
    }
    return try await recording.asset(expectedDuration: expectedDuration)
  }

  struct Completed: Sendable {
    let file: URL
    let encodedDuration: Double

    func asset(expectedDuration: Double) async throws -> AVURLAsset {
      try Task.checkCancellation()
      guard abs(encodedDuration - expectedDuration) <= 0.25 else { throw ClientError.invalidResponse }
      let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      let duration = try await asset.load(.duration).seconds
      try Task.checkCancellation()
      guard duration.isFinite, duration > 0, abs(encodedDuration - duration) <= 0.25 else {
        throw ClientError.invalidResponse
      }
      return asset
    }

    @MainActor func resumeItem(at seconds: Double, source: MediaSource) async throws -> AVPlayerItem {
      guard QueuedTranscode.canPrepare(source), let duration = source.serverDuration,
        seconds > 0, seconds < duration - 0.5
      else { throw PlaybackProblem.seek }
      let local = AVPlayerItem(asset: try await asset(expectedDuration: duration))
      let time = CMTime(seconds: seconds, preferredTimescale: 48_000)
      guard await local.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero),
        abs(local.currentTime().seconds - seconds) <= 0.001
      else { throw PlaybackProblem.seek }
      try Task.checkCancellation()
      return local
    }
  }

  final class Writer {
    private let file: URL
    private let handle: FileHandle
    private var parser: AudioFileStreamID?
    private var packets: UInt64 = 0
    private var count = 0

    init(file: URL) throws {
      self.file = file
      handle = try FileHandle(forWritingTo: file)
      guard try handle.seekToEnd() == 0,
        AudioFileStreamOpen(
          Unmanaged.passUnretained(self).toOpaque(), { _, _, _, _ in },
          { context, _, packetCount, _, _ in
            Unmanaged<Writer>.fromOpaque(context).takeUnretainedValue().packets += UInt64(packetCount)
          }, kAudioFileMP3Type, &parser) == noErr
      else { throw ClientError.invalidResponse }
    }

    deinit {
      if let parser { AudioFileStreamClose(parser) }
    }

    func append(_ data: Data) throws {
      guard !data.isEmpty else { return }
      guard data.count <= maximumBytes - count, let parser,
        data.withUnsafeBytes({
          AudioFileStreamParseBytes(parser, UInt32($0.count), $0.baseAddress, [])
        }) == noErr
      else { throw ClientError.invalidResponse }
      try handle.write(contentsOf: data)
      count += data.count
    }

    func discard() {
      try? handle.truncate(atOffset: 0)
      try? handle.close()
    }

    func finish(expected: Int64?) throws -> Completed {
      guard count > 0, expected.map({ $0 == Int64(count) }) ?? true, let parser,
        AudioFileStreamParseBytes(parser, 0, nil, []) == noErr
      else { throw ClientError.invalidResponse }
      var format = AudioStreamBasicDescription()
      var size = UInt32(MemoryLayout.size(ofValue: format))
      guard
        AudioFileStreamGetProperty(parser, kAudioFileStreamProperty_DataFormat, &size, &format) == noErr,
        format.mFormatID == kAudioFormatMPEGLayer3, format.mSampleRate > 0,
        format.mFramesPerPacket > 0, packets > 0
      else { throw ClientError.invalidResponse }
      try handle.close()
      return Completed(
        file: file, encodedDuration: Double(packets) * Double(format.mFramesPerPacket) / format.mSampleRate)
    }
  }

  private final class FileReceiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    let file: URL
    let completion: CheckedContinuation<Completed, any Error>
    var writer: Writer?
    var expected: Int64?
    var failure: (any Error)?

    init(file: URL, completion: CheckedContinuation<Completed, any Error>) {
      self.file = file
      self.completion = completion
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse,
      newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }

    func urlSession(
      _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
      completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
      do {
        guard let http = response as? HTTPURLResponse else { throw ClientError.invalidResponse }
        if http.statusCode == 401 { throw ClientError.unauthorized }
        if http.statusCode == 403 { throw ClientError.forbidden }
        guard http.statusCode == 200, http.value(forHTTPHeaderField: "Content-Range") == nil,
          ["audio/mpeg", "audio/mp3", "application/octet-stream"].contains(
            http.mimeType?.lowercased() ?? "application/octet-stream")
        else { throw ClientError.invalidResponse }
        let request = MediaBridgeRequest(method: "GET", path: "", range: nil)
        expected = try MediaBridgeResponse(http, request: request).bodyLength
        guard expected.map({ $0 > 0 && $0 <= maximumBytes }) ?? true else {
          throw ClientError.invalidResponse
        }
        guard writer == nil else { throw ClientError.invalidResponse }
        writer = try Writer(file: file)
        completionHandler(.allow)
      } catch {
        failure = error
        completionHandler(.cancel)
      }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
      guard failure == nil else { return }
      do {
        guard let writer else { throw ClientError.invalidResponse }
        try writer.append(data)
      } catch {
        failure = error
        dataTask.cancel()
      }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?)
    {
      defer { session.finishTasksAndInvalidate() }
      do {
        if let error = failure ?? error { throw error }
        guard let writer else { throw ClientError.invalidResponse }
        completion.resume(returning: try writer.finish(expected: expected))
      } catch {
        writer?.discard()
        completion.resume(throwing: error)
      }
    }
  }
}
