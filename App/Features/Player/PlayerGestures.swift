import SwiftUI

struct PlayerPull: UIViewControllerRepresentable {
  let enabled: Bool
  let dismiss: () -> Void

  func makeUIViewController(context: Context) -> Controller { Controller() }

  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.pan.isEnabled = enabled
    controller.dismissPlayer = dismiss
  }

  static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
    controller.detach()
  }

  final class Controller: UIViewController, UIGestureRecognizerDelegate {
    private var restingY: CGFloat = 0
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
      pan.view?.removeGestureRecognizer(pan)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      var target = touch.view
      while let current = target, current !== pan.view {
        if current is UISlider { return false }
        target = current.superview
      }
      return true
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let sheet = pan.view, presentedViewController == nil else { return false }
      let velocity = pan.velocity(in: sheet.window)
      guard velocity.y > 1.25 * abs(velocity.x) else { return false }
      restingY = sheet.center.y
      return true
    }

    func gestureRecognizer(
      _ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      other is UIPanGestureRecognizer
    }

    @objc private func pull() {
      guard let sheet = pan.view else { return }
      let delta = pan.translation(in: sheet.window)
      switch pan.state {
      case .began, .changed:
        sheet.center.y = restingY + max(0, delta.y)
      case .ended, .cancelled:
        let speed = pan.velocity(in: sheet.window).y
        let projected = delta.y + 0.1 * speed
        if pan.state == .ended, delta.y >= 44, delta.y > abs(delta.x), speed > -120, projected >= 88 {
          dismissPlayer?()
        } else {
          let duration = UIAccessibility.isReduceMotionEnabled ? 0.12 : 0.24
          UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            sheet.center.y = self.restingY
          }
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
    abs(delta.x) > 1.6 * abs(delta.y)
  }

  final class AxisFilter: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer else { return false }
      return CoverSwipe.isHorizontal(pan.velocity(in: pan.view?.window))
    }
  }
}
