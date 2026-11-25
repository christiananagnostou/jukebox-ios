import AVFoundation
import CoreAudio
import Darwin
import Foundation

private enum InputError: Int32, Error {
  case permission = 20
  case device, format, stream
}

private func builtInInput() throws -> AudioDeviceID {
  func property(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> UInt32 {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else {
      throw InputError.device
    }
    return value
  }
  let device = try property(
    AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
  guard device != kAudioObjectUnknown,
    try property(device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn
  else { throw InputError.device }
  return device
}

private final class Meter: @unchecked Sendable {
  private let rate: Double
  private let length: Int
  private let alpha: SIMD8<Double>
  private var low = SIMD8<Double>.zero
  private var filtered = SIMD8<Double>.zero
  private var energy = SIMD8<Double>.zero
  private var count = 0
  private var next: AVAudioFramePosition?
  private let lock = NSLock()
  private var cells: [Float] = []
  private var valid = true

  init(rate: Double) {
    self.rate = rate
    length = Int((rate * 0.020).rounded())
    alpha = SIMD8([200, 500, 1_200, 2_800, 6_000, 0, 0, 0].map { 1 - exp(-2 * .pi * $0 / rate) })
  }
  func measure(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
    guard time.isSampleTimeValid, next == nil || next == time.sampleTime,
      buffer.format.sampleRate == rate, let samples = buffer.floatChannelData?[0]
    else {
      lock.withLock { valid = false }
      return
    }
    next = time.sampleTime + Int64(buffer.frameLength)
    var ready: [Float] = []
    for i in 0..<Int(buffer.frameLength) {
      let x = Double(samples[i])
      low += alpha * (SIMD8(repeating: x) - low)
      filtered += alpha * (low - filtered)
      let b = SIMD8(
        filtered[0], filtered[1] - filtered[0], filtered[2] - filtered[1],
        filtered[3] - filtered[2], filtered[4] - filtered[3], x - filtered[4], 0, 0)
      energy += b * b
      count += 1
      if count == length {
        for k in 0..<6 { ready.append(Float(energy[k] / Double(count))) }
        energy = .zero
        count = 0
      }
    }
    lock.withLock {
      if cells.count + ready.count <= 600 { cells.append(contentsOf: ready) } else { valid = false }
    }
  }
  func drain() throws -> [Float] {
    try lock.withLock {
      guard valid else { throw InputError.stream }
      let value = cells
      cells.removeAll(keepingCapacity: true)
      return value
    }
  }
}

@main private enum AlbumSeamInput {
  static func main() {
    do { try run() } catch { exit((error as? InputError)?.rawValue ?? 24) }
  }
  private static func run() throws {
    guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
      throw InputError.permission
    }
    let device = try builtInInput()
    let engine = AVAudioEngine()
    let input = engine.inputNode
    try input.auAudioUnit.setDeviceID(device)
    guard input.auAudioUnit.deviceID == device else { throw InputError.device }
    let format = input.outputFormat(forBus: 0)
    guard format.channelCount > 0, !format.isInterleaved || format.channelCount == 1,
      format.commonFormat == .pcmFormatFloat32, (24_000...96_000).contains(format.sampleRate)
    else { throw InputError.format }
    if Array(CommandLine.arguments.dropFirst()) == ["--preflight"] { return }
    var fd = stat()
    guard Array(CommandLine.arguments.dropFirst()) == ["--boundary"],
      fstat(STDOUT_FILENO, &fd) == 0, fd.st_mode & S_IFMT == S_IFIFO
    else { throw InputError.stream }
    let meter = Meter(rate: format.sampleRate)
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, time in
      meter.measure(buffer, time: time)
    }
    defer {
      engine.stop()
      input.removeTap(onBus: 0)
    }
    let parent = getppid()
    try engine.start()
    guard input.auAudioUnit.deviceID == device else { throw InputError.device }
    try FileHandle.standardOutput.write(contentsOf: Data("ARMED\n".utf8))
    let end = ContinuousClock.now.advanced(by: .seconds(42))
    var pipe = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN | POLLHUP), revents: 0)
    while ContinuousClock.now < end, getppid() == parent, poll(&pipe, 1, 0) == 0 {
      Thread.sleep(forTimeInterval: 0.08)
      guard engine.isRunning, try builtInInput() == device, input.auAudioUnit.deviceID == device
      else { throw InputError.device }
      let data = try meter.drain().withUnsafeBytes { Data($0) }
      if !data.isEmpty { try FileHandle.standardOutput.write(contentsOf: data) }
    }
  }
}
