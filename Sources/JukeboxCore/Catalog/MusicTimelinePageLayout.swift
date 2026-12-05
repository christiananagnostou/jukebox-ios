import Foundation

struct MusicTimelinePageLayout: Equatable {
  let size: CGSize
  let count: Int
  let largeText: Bool

  static func rulerY(height: CGFloat) -> CGFloat {
    height < 158 ? max(0, height - 26) : floor(height / 2)
  }

  var ruler: ClosedRange<CGFloat> {
    let y = Self.rulerY(height: size.height)
    return max(0, y - 22)...max(0, min(size.height, y + 32))
  }

  private var columns: Int { min(6, max(1, Int((size.width - 20) / (largeText ? 145 : 103)))) }
  private var rows: Int { size.height < 158 ? 1 : 2 }
  var capacity: Int { columns * rows }
  var pages: Int { (count + capacity - 1) / capacity }

  func page(containing index: Int) -> Int { index / capacity }

  func anchor(on page: Int, keeping index: Int?) -> Int? {
    let range = albums(on: page)
    if let index, range.contains(index) { return index }
    return range.first
  }

  func albums(on page: Int) -> Range<Int> {
    guard page >= 0, page < pages else { return count..<count }
    let first = page * capacity
    return first..<min(count, first + capacity)
  }

  func visibleAlbums(in rect: CGRect) -> Range<Int> {
    guard size.width > 0, rect.maxX > 0, pages > 0 else { return 0..<0 }
    let first = min(pages, max(0, Int(floor(rect.minX / size.width))))
    let end = min(pages, max(first, Int(ceil(rect.maxX / size.width))))
    return min(count, first * capacity)..<min(count, end * capacity)
  }

  private var rowHeight: CGFloat {
    rows == 1 ? ruler.lowerBound : min(ruler.lowerBound, size.height - ruler.upperBound)
  }

  var captionHeight: CGFloat {
    rowHeight >= (largeText ? 105 : 83) ? (largeText ? 46 : 32) : 0
  }

  func frame(for index: Int) -> CGRect {
    guard index >= 0, index < count, size.width > 0, size.height > 0 else { return .zero }
    let page = page(containing: index)
    let total = albums(on: page).count
    let slot = index % capacity
    let upperCount = rows == 1 ? total : (total + 1) / 2
    let upper = slot < upperCount
    let rowCount = upper ? upperCount : total - upperCount
    let column = upper ? slot : slot - upperCount
    let stride = min(168, (size.width - 20) / CGFloat(upperCount))
    let width = max(1, stride - 10)
    let art = max(1, min(144, width, rowHeight - captionHeight - 12))
    let height = min(rowHeight, max(44, art + captionHeight))
    let stagger = rows == 2 ? min(9, max(0, (size.width - CGFloat(rowCount) * stride) / 3)) : 0
    let x =
      size.width * (CGFloat(page) + 0.5) + (CGFloat(column) - CGFloat(rowCount - 1) / 2) * stride
      + (upper ? -stagger : stagger)
    let offset = min(max(0, rowHeight - height), column.isMultiple(of: 2) ? 5 : 11)
    let y = upper ? ruler.lowerBound - height - offset : ruler.upperBound + offset
    return CGRect(x: x - width / 2, y: y, width: width, height: height)
  }
}
