import CoreGraphics

struct ReadingBlock: Equatable, Sendable {
  enum Kind: Equatable, Sendable {
    case paragraph, heading, listItem, subentry, code, caption, equation, image
  }

  let kind: Kind
  var text: String
  var bounds: CGRect
}

struct ReaderPageContent: Sendable {
  static let imageLimit = 16
  static let pixelBudget = 2_500_000
  static let maximumEdge = 1_152

  let blocks: [ReadingBlock]
  let illustrations: [Int: CGImage]
}
