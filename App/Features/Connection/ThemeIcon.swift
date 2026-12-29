import Observation
import UIKit

extension ThemePreset {
  var iconName: String? { self == .jukebox ? nil : "Icon" + rawValue.capitalized }
  var iconPreview: String { "IconPreview" + rawValue.capitalized }
}

@MainActor protocol ThemeIconApplication: AnyObject {
  var supportsAlternateIcons: Bool { get }
  var alternateIconName: String? { get }
  func setAlternateIconName(_ name: String?) async throws
}

extension UIApplication: ThemeIconApplication {}

@MainActor @Observable final class ThemeIcon {
  static let shared = ThemeIcon(application: UIApplication.shared)

  enum Status { case matched, updating, unavailable, unmatched }

  private let application: any ThemeIconApplication
  private var updating = false
  private var pending: ThemePreset?

  init(application: any ThemeIconApplication) {
    self.application = application
  }

  func status(for preset: ThemePreset) -> Status {
    guard application.supportsAlternateIcons else { return .unavailable }
    if updating { return .updating }
    return application.alternateIconName == preset.iconName ? .matched : .unmatched
  }

  func match(_ preset: ThemePreset) async {
    guard application.supportsAlternateIcons else { return }
    pending = preset
    guard !updating else { return }
    updating = true
    defer { updating = false }
    while let target = pending {
      pending = nil
      guard application.alternateIconName != target.iconName else { continue }
      try? await application.setAlternateIconName(target.iconName)
    }
  }
}
