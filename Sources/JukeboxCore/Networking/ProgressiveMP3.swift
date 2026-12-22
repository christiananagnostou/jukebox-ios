import CryptoKit
import Foundation

struct ProgressiveMP3 {
  private enum Phase {
    case streaming
    case verifying(remaining: Int, hash: SHA256)
    case resumed
  }

  private static let headerLength = 10
  private var phase = Phase.streaming
  private var digest = SHA256()
  private var written = 0
  private var opening = Data()
  private var pending = Data()

  var buffered: Int { pending.count }

  var resumed: Bool {
    if case .resumed = phase { return true }
    return false
  }

  mutating func retry() -> Bool {
    guard case .streaming = phase, written > 0, written <= QueuedTranscode.maximumBytes else { return false }
    pending.removeAll()
    phase = .verifying(remaining: written, hash: SHA256())
    return true
  }

  private mutating func verify(_ input: inout Data, remaining: Int, hash: SHA256) throws {
    var hash = hash
    let count = min(remaining, input.count)
    hash.update(data: input.prefix(count))
    input = input.dropFirst(count)
    if count < remaining {
      phase = .verifying(remaining: remaining - count, hash: hash)
      return
    }
    guard hash.finalize() == digest.finalize() else { throw Self.changed }
    phase = .resumed
  }

  mutating func consume(_ chunk: Data, final: Bool) throws -> Data {
    var input = pending.isEmpty ? chunk : pending + chunk
    pending.removeAll()
    var output = Data()
    while !input.isEmpty {
      if case .verifying(let remaining, let hash) = phase {
        try verify(&input, remaining: remaining, hash: hash)
        continue
      }

      let initial = max(0, Self.headerLength - written)
      if initial > 0 { opening.append(input.prefix(initial)) }
      if opening.count == Self.headerLength, opening.starts(with: "ID3".utf8), (2...4).contains(opening[3]) {
        let searchable = input.dropFirst(initial)
        if let marker = searchable.range(of: opening) {
          append(input[..<marker.lowerBound], to: &output)
          guard case .streaming = phase else { throw Self.changed }
          phase = .verifying(remaining: written, hash: SHA256())
          input = input[marker.lowerBound...]
          continue
        }
        if !final, let start = searchable.suffix(opening.count - 1).indices.first(where: {
          input[$0] == opening[0] && opening.starts(with: input[$0...])
        }) {
          pending = Data(input[start...])
          input = input[..<start]
        }
      }
      append(input, to: &output)
      break
    }
    if final, case .verifying = phase { throw Self.changed }
    return output
  }

  private mutating func append(_ bytes: Data, to output: inout Data) {
    if case .streaming = phase { digest.update(data: bytes) }
    written += bytes.count
    if output.isEmpty { output = bytes } else { output.append(bytes) }
  }

  private static var changed: MediaBridgeResponse.Rejection {
    .init(status: 200, reason: .changedPrefix)
  }
}
