import UIKit

class HorizontalTimelineCollection: UICollectionView {
  override init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout) {
    super.init(frame: frame, collectionViewLayout: layout)
    backgroundColor = .clear
    semanticContentAttribute = .forceLeftToRight
    contentInsetAdjustmentBehavior = .never
    isDirectionalLockEnabled = true
    alwaysBounceVertical = false
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    scrollsToTop = false
    allowsSelection = false
  }
  required init?(coder: NSCoder) { nil }

  override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
    if recognizer === panGestureRecognizer {
      let velocity = panGestureRecognizer.velocity(in: self)
      if abs(velocity.y) > abs(velocity.x) { return false }
    }
    return super.gestureRecognizerShouldBegin(recognizer)
  }
}

final class TimelineCell: UICollectionViewCell {
  var activate: (() -> Void)?
  override init(frame: CGRect) {
    super.init(frame: frame)
    clipsToBounds = false
    contentView.clipsToBounds = false
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
  }
  required init?(coder: NSCoder) { nil }
  override func prepareForReuse() {
    super.prepareForReuse()
    activate = nil
    contentView.layer.removeAllAnimations()
    contentView.transform = .identity
    contentView.alpha = 1
  }
  @objc private func tap() { activate?() }
  override func accessibilityActivate() -> Bool {
    guard let activate else { return false }
    activate()
    return true
  }
}
