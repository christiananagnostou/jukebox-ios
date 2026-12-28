import CoreGraphics
import Foundation

struct ReaderReference: Identifiable, Sendable {
  enum Target: Sendable {
    case page(Int), note(String)
  }
  let block: Int
  let range: NSRange
  let label: String
  let target: Target
  var body: String? { if case .note(let text) = target { text } else { nil } }
  var id: String { "\(block)-\(range.location)" }
}

struct ReadingBlock: Equatable, Sendable {
  struct Emphasis: Equatable, Sendable {
    struct Style: OptionSet, Sendable {
      let rawValue: UInt8
      static let bold = Style(rawValue: 1)
      static let italic = Style(rawValue: 2)
      static let code = Style(rawValue: 4)
    }
    var range: NSRange
    let style: Style
  }
  enum Kind: Equatable, Sendable {
    case paragraph, heading, listItem, subentry, code, caption, equation, image
  }

  let kind: Kind
  var text: String
  var bounds: CGRect
  var emphasis: [Emphasis] = []
}

struct ReaderPageContent: Sendable {
  static let imageLimit = 16
  static let pixelBudget = 2_500_000
  static let maximumEdge = 1_152

  let blocks: [ReadingBlock]
  let illustrations: [Int: CGImage]
  var references: [ReaderReference] = []
}
