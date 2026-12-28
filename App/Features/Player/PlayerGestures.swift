import SwiftUI

struct PlayerPull: UIViewControllerRepresentable {
  let enabled: Bool
  let dismiss: () -> Void

  func makeUIViewController(context: Context) -> Controller { Controller() }

  func updateUIViewController(_ controller: Controller, context: Context) {
    if controller.pan.isEnabled != enabled { controller.pan.isEnabled = enabled }
    controller.dismissPlayer = dismiss
  }

  static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
    controller.detach()
  }

  final class Controller: UIViewController, UIGestureRecognizerDelegate {
    private var restingY: CGFloat = 0
    private var start = CGPoint.zero
    private var peak: CGFloat = 0
    private var interruptedOffset: CGFloat = 0
    private var rebound: UIViewPropertyAnimator?
    var dismissPlayer: (() -> Void)?
    lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(pull))

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      var owner: UIViewController = self
      while let parent = owner.parent { owner = parent }
      guard let sheet = owner.presentationController?.presentedView, view.isDescendant(of: sheet),
        pan.view !== sheet else { return }
      pan.maximumNumberOfTouches = 1
      pan.delegate = self
      sheet.addGestureRecognizer(pan)
    }

    func detach() {
      rebound?.stopAnimation(true)
      rebound = nil
      pan.view?.removeGestureRecognizer(pan)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      var target = touch.view
      while let current = target, current !== pan.view {
        if current is UISlider { return false }
        target = current.superview
      }
      start = touch.location(in: pan.view?.window)
      return true
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let sheet = pan.view, presentedViewController == nil else { return false }
      let velocity = pan.velocity(in: sheet.window)
      return velocity.y > AppPull.verticalBias * abs(velocity.x)
    }

    private func begin(in sheet: UIView) {
      interruptedOffset = 0
      if let rebound, rebound.isRunning {
        let displayed = sheet.layer.presentation()?.position.y ?? restingY
        rebound.stopAnimation(true)
        interruptedOffset = max(0, displayed - restingY)
      } else {
        restingY = sheet.center.y
      }
      rebound = nil
      peak = 0
    }

    func gestureRecognizer(
      _ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      other is UIPanGestureRecognizer
    }

    @objc private func pull() {
      guard let sheet = pan.view else { return }
      let location = pan.location(in: sheet.window)
      let delta = CGPoint(x: location.x - start.x, y: location.y - start.y)
      switch pan.state {
      case .began:
        begin(in: sheet)
        fallthrough
      case .changed:
        peak = max(peak, delta.y)
        sheet.center.y = restingY + max(0, delta.y + interruptedOffset)
      case .ended, .cancelled:
        let speed = pan.velocity(in: sheet.window).y
        let threshold: CGFloat = speed > AppPull.flickVelocity ? AppPull.flickDistance : AppPull.dragDistance
        if pan.state == .ended, delta.y >= threshold, delta.y > AppPull.verticalBias * abs(delta.x),
          peak - delta.y < AppPull.reversalDistance, speed > AppPull.reversalVelocity
        {
          dismissPlayer?()
        } else {
          let duration = UIAccessibility.isReduceMotionEnabled ? AppMotion.reducedDuration : AppMotion.returnDuration
          let home = restingY
          let animator = UIViewPropertyAnimator(duration: duration, curve: .easeOut) { [weak sheet] in
            sheet?.center.y = home
          }
          animator.isUserInteractionEnabled = true
          rebound = animator
          animator.startAnimation()
        }
      default: break
      }
    }
  }
}

struct CoverSwipe: UIGestureRecognizerRepresentable {
  let onSwipe: (CGFloat) -> Void

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    return pan
  }

  func makeCoordinator(converter: CoordinateSpaceConverter) -> AxisFilter {
    AxisFilter()
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    guard pan.state == .ended else { return }
    let delta = pan.translation(in: pan.view?.window)
    guard abs(delta.x) >= 56, Self.isHorizontal(delta) else { return }
    onSwipe(delta.x)
  }

  private static func isHorizontal(_ delta: CGPoint) -> Bool {
    abs(delta.x) > AppPull.horizontalBias * abs(delta.y)
  }

  final class AxisFilter: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer else { return false }
      return CoverSwipe.isHorizontal(pan.velocity(in: pan.view?.window))
    }
  }
}
