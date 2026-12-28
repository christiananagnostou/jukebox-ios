import SwiftUI

extension EPUBSettings {
  var ink: Color { colors?.foreground ?? type.ink }
  var paper: Color { colors?.background ?? type.paper }

  func scheme(_ system: ColorScheme) -> ColorScheme {
    if let colors { return colors.dark ? .dark : .light }
    return type.theme.scheme(following: system)
  }
}

extension ReadingLayoutPreferences {
  var inset: CGFloat {
    switch margins {
    case .narrow: AppSpacing.compact + AppSpacing.detail
    case .standard: AppSpacing.section
    case .wide: 2 * AppSpacing.section
    }
  }
}
