import SwiftUI

enum AppColor {
  static let tint = Color("AccentColor")
  static let switchOn = adaptive(0x525252, 0x858585)
  static let supporting = Color.primary.opacity(0.72)
  static let canvas = adaptive(0xFAFAFA, 0x121212)
  static let onTint = canvas
  static let panel = adaptive(0xEFEFEF, 0x222222)
  static let border = adaptive(0xD8D8D8, 0x383838)
  static let destructiveAction = adaptive(0xBA2434, 0xC5323F)
  static let desktopTime = adaptive(0x688BBF, 0xA8C1EB)
  static let phoneTime = adaptive(0x7657AF, 0x907CCE)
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
}

enum AppRadius {
  static let thumbnail: CGFloat = 3
  static let artwork: CGFloat = 6
  static let tile: CGFloat = 8
  static let panel: CGFloat = 12
  static let album: CGFloat = 14
  static let feature: CGFloat = 18
}

enum AppSize {
  static let musicShelfItem: CGFloat = 146
  static let recentAlbumCover: CGFloat = 46
  static let trackCover: CGFloat = 44
  static let target: CGFloat = 44
  static let sheetTarget: CGFloat = 48
}

enum AppSpacing {
  static let detail: CGFloat = 4
  static let compact: CGFloat = 8
  static let group: CGFloat = 12
  static let block: CGFloat = 16
  static let section: CGFloat = 24

  static func pageInset(for sizeClass: UserInterfaceSizeClass?) -> CGFloat {
    sizeClass == .regular ? section : block
  }
}

enum AppType {
  static let identity = Font.title3.weight(.semibold)
  static let section = Font.headline
  static let body = Font.body
  static let primary = Font.subheadline
  static let control = primary.weight(.medium)
  static let notice = Font.footnote
  static let secondary = Font.caption
  static let support = Font.caption2
}

#if DEBUG
  struct AppTypePreview: View {
    @State private var query = "North Window"
    @FocusState private var focused: Bool

    var body: some View {
      ScrollView {
        VStack(alignment: .leading, spacing: AppSpacing.block) {
          MediaSearchField(title: "Search music", text: $query, focused: $focused)
          MusicHeroTitle(text: "A field guide to distant weather")
          AlbumCardLabels(title: "The quiet hours", artist: "North Window")
          MusicIdentityLabel(title: "A place to return", subtitle: "North Window")
          MediaCardCaption(title: "Far shores", subtitle: "Documentary", rating: 8.4)
        }
        .padding(AppSpacing.block)
      }
      .background(AppColor.canvas)
    }
  }

  #Preview("Typography study — search and media labels") { AppTypePreview() }
  #Preview("Typography study — large text and RTL") {
    AppTypePreview()
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif
