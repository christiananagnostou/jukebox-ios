import SwiftUI

enum MusicUI {
  static let tint = Color("AccentColor")
  static let supporting = Color.primary.opacity(0.72)
  static let canvas = adaptive(0xFAFAFA, 0x121212)
  static let onTint = canvas
  static let panel = adaptive(0xEFEFEF, 0x222222)
  static let border = adaptive(0xD8D8D8, 0x383838)
  static let quiet = adaptive(0xE8E8E8, 0x292929)
  static let placeholder = LinearGradient(
    colors: [quiet.mix(with: tint, by: 0.30), quiet.mix(with: tint, by: 0.03)],
    startPoint: .topLeading, endPoint: .bottomTrailing)

  private nonisolated static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      uiColor: UIColor { traits in
        let value = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat((value >> 16) & 255) / 255,
          green: CGFloat((value >> 8) & 255) / 255,
          blue: CGFloat(value & 255) / 255, alpha: 1)
      })
  }
  static let artworkRadius: CGFloat = 6
  static let target: CGFloat = 44
  static let sheetTarget: CGFloat = 48
  static let group: CGFloat = 12
  static let section: CGFloat = 24
}

enum MusicType {
  static let section = Font.headline.weight(.semibold)
  static let identity = Font.title3.weight(.semibold)
  static let primary = Font.subheadline
  static let secondary = Font.caption
  static let support = Font.caption2
  static let notice = Font.footnote
  static let control = Font.subheadline.weight(.medium)
}
