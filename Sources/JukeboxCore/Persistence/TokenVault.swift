import CryptoKit
import Foundation

protocol TokenVault: Sendable {
  func read(account: String) async throws -> String?
  func write(_ token: String, account: String) async throws
  func erase(account: String) async throws
}
actor MemoryVault: TokenVault {
  private var tokens: [String: String] = [:]
  func read(account: String) -> String? { tokens[account] }
  func write(_ token: String, account: String) { tokens[account] = token }
  func erase(account: String) { tokens[account] = nil }
}

func storageKey(_ parts: [String]) -> String {
  let digits = Array("0123456789abcdef".utf8)
  var result: [UInt8] = []
  result.reserveCapacity(64)
  for byte in SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8)) {
    result.append(digits[Int(byte >> 4)])
    result.append(digits[Int(byte & 15)])
  }
  return String(decoding: result, as: UTF8.self)
}
