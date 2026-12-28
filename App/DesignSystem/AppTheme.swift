import SwiftUI

enum AppColor {
  enum SampleCover {
    static let sky = Color(red: 0.14, green: 0.23, blue: 0.34)
    static let moon = Color(red: 0.88, green: 0.82, blue: 0.68)
    static let ridge = Color(red: 0.32, green: 0.46, blue: 0.53)
    static let horizon = Color(red: 0.19, green: 0.33, blue: 0.40)
  }

  static let foreground = Color(ThemeRole.foreground)
  static let onPanel = foreground
  static let selected = Color(ThemeRole.selection)
  static let subdued = foreground.opacity(0.08)
  static let onArtwork = Color.white
  static let artworkBadge = scrim.opacity(0.65)
  static let artworkFade = scrim.opacity(0.85)
  static let artworkFallback = Color(white: 0.16)
  static let progressTrack = foreground.opacity(0.21)
  static let artworkTrack = scrim.opacity(0.55)
  static let artworkStroke = onArtwork.opacity(0.11)
  static let artworkSilhouette = onArtwork.opacity(0.16)
  static let inactiveTime = supporting.opacity(0.22)
  static let playbackTint = tint.opacity(0.85)
  static let portraitShade = LinearGradient(
    stops: [
      .init(color: scrim.opacity(0.32), location: 0),
      .init(color: .clear, location: 0.36),
      .init(color: scrim.opacity(0.14), location: 0.56),
      .init(color: artworkFade, location: 1),
    ], startPoint: .top, endPoint: .bottom)
  static let highlight = tint.opacity(0.12)
  static let danger = Color.red
  static let warning = Color.orange
  static let document = adaptive(0xFAFAFA, 0x121212)
  static let raised = Color(ThemeRole.raised)
  static let paper = Color(red: 0.972, green: 0.948, blue: 0.877)
  static let onPaper = Color(red: 0.2, green: 0.175, blue: 0.137)
  static let scrim = Color.black
  static let tint = Color(ThemeRole.accent)
  static let switchOn = Color(ThemeRole.switchOn)
  static let supporting = Color(ThemeRole.supporting)
  static let canvas = Color(ThemeRole.canvas)
  static let onTint = canvas
  static let panel = Color(ThemeRole.panel)
  static let border = Color(ThemeRole.border)
  static let destructiveAction = adaptive(0xBA2434, 0xC5323F)
  static let desktopTime = Color(ThemeRole.desktopTime)
  static let phoneTime = Color(ThemeRole.phoneTime)
  static let quiet = Color(ThemeRole.quiet)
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

struct AppShadow {
  let color: Color
  let radius, offset: CGFloat

  static let subtle = Self(color: AppColor.scrim.opacity(0.14), radius: 8, offset: 3)
  static let cover = Self(color: AppColor.scrim.opacity(0.20), radius: 9, offset: 5)
  static let largeCover = Self(color: AppColor.scrim.opacity(0.22), radius: 14, offset: 8)
}

extension View {
  func appShadow(_ shadow: AppShadow, enabled: Bool = true) -> some View {
    self.shadow(color: enabled ? shadow.color : .clear, radius: shadow.radius, y: shadow.offset)
  }
}

enum AppRadius {
  static let thumbnail: CGFloat = 3
  static let artwork: CGFloat = 6
  static let tile: CGFloat = 8
  static let panel: CGFloat = 12
  static let album: CGFloat = 14
  static let feature: CGFloat = 18
  static let menu: CGFloat = 26
  static let pill = AppSize.target / 2
  static let menuRow = menu - AppSpacing.compact
}

enum AppSymbol {
  static let home = "house"
  static let search = "magnifyingglass"
  static let library = "rectangle.stack"
  static let settings = "gearshape"
  static let downloads = "arrow.down.circle"
  static let information = "info.circle"
  static let close = "xmark"
  static let more = "ellipsis"
  static let forward = "chevron.forward"
  static let back = "chevron.backward"
  static let add = "plus"
  static let share = "square.and.arrow.up"
  static let badge = Font.system(size: 12, weight: .semibold)
  static let inlineSize: CGFloat = 16
  static let skipSize: CGFloat = 18
  static let navigationSize: CGFloat = 19
  static let navigationStroke: CGFloat = 1.5
  static let navigationStrokeBold: CGFloat = 2
  static let transportSize: CGFloat = 20
  static let largeTransportSize: CGFloat = 24
  static let primaryAction = Font.title3.weight(.medium)
  static let portrait = Font.system(size: 28)
  static let navigation = Font.system(size: navigationSize, weight: .regular)
  static let navigationBold = Font.system(size: navigationSize, weight: .medium)
  static let toolbar = Font.body
  static let disclosure = Font.caption.weight(.medium)
}

enum AppSize {
  static let indexColumn: CGFloat = 20
  static let captionLine: CGFloat = 20
  static let chartGlyph = CGSize(width: 16, height: 14)
  static let badge: CGFloat = 28
  static let accessory: CGFloat = 32
  static let filter: CGFloat = 34
  static let control: CGFloat = 36
  static let target: CGFloat = 44
  static let trackCover = target
  static let recentAlbumCover: CGFloat = 46
  static let sheetTarget: CGFloat = 48
  static let largeControl: CGFloat = 52
  static let folder: CGFloat = 54
  static let thumbnail: CGFloat = 56
  static let mediaRow: CGFloat = 60
  static let primaryAction: CGFloat = 64
  static let playlistRow: CGFloat = 68
  static let loadingRow: CGFloat = 80
  static let devicePlaceholder: CGFloat = 112
  static let bookPlaceholder = CGSize(width: 96, height: 135)
  static let captionPlaceholder = CGSize(width: 72, height: 10)
  static let progressBar: CGFloat = 4
  static let summaryBar: CGFloat = 6
  static let artworkTile: CGFloat = 120
  static let musicShelfItem: CGFloat = 146
  static let chartHeight: CGFloat = 162
  static let featuredCover: CGFloat = 168
  static let albumHero: CGFloat = 216
  static let albumSheet: CGFloat = 440
  static let previewWidth: CGFloat = 300
  static let playerOptionsWidth: CGFloat = 400
  static let formWidth: CGFloat = 490
  static let detailWidth: CGFloat = 640
  static let readingWidth: CGFloat = 690
  static let wideContent: CGFloat = 960
}

enum AppSpacing {
  static let hair: CGFloat = 2
  static let detail: CGFloat = 4
  static let inset: CGFloat = 6
  static let compact: CGFloat = 8
  static let group: CGFloat = 12
  static let edge: CGFloat = 14
  static let block: CGFloat = 16
  static let roomy: CGFloat = 20
  static let section: CGFloat = 24
  static let wide: CGFloat = 32

  static func pageInset(for sizeClass: UserInterfaceSizeClass?) -> CGFloat {
    sizeClass == .regular ? section : block
  }
}

enum AppMotion {
  static let lyric = Animation.easeInOut(duration: 0.25)
  static let textPause: TimeInterval = 1.6
  static let textPointsPerSecond: Double = 24
  static let refreshDelay: TimeInterval = 0.55
  static let selection = Animation.easeOut(duration: 0.10)
  static let feedback = Animation.easeOut(duration: 0.16)
  static let reveal = Animation.easeOut(duration: 0.22)
  static let peripheralScale: CGFloat = 0.84
  static let peripheralOpacity = 0.65
  static let photo = Animation.smooth(duration: 0.28)
  static let tab = Animation.smooth(duration: 0.16)
  static let settle = Animation.smooth(duration: 0.18)
  static let presentation = Animation.smooth(duration: 0.22)
  static let tuck = Animation.smooth(duration: 0.25)
  static let menuOpen = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
  static let menuCloseDuration: TimeInterval = 0.15
  static let menuClose = Animation.easeOut(duration: menuCloseDuration)
  static let reducedDuration: TimeInterval = 0.12
  static let reduced = Animation.easeOut(duration: reducedDuration)
  static let returnDuration: TimeInterval = 0.20
}

enum AppPull {
  static let verticalBias: CGFloat = 1.25
  static let horizontalBias: CGFloat = 1.6
  static let flickVelocity: CGFloat = 420
  static let reversalVelocity: CGFloat = -120
  static let flickDistance: CGFloat = 72
  static let dragDistance = 2 * AppSize.target
  static let reversalDistance = AppSpacing.block
}

enum AppMenu {
  static let hold: TimeInterval = 0.23
  static let slop: CGFloat = 4
  static let impact: CGFloat = 0.8
  static let width: CGFloat = 223
  static let maxWidth: CGFloat = 316
  static let row: CGFloat = 46
  static let icon: CGFloat = 26
  static let closedScale: CGFloat = 0.90
  static let widthRatio: CGFloat = 0.6
}

enum AppBar {
  static let lookahead: CGFloat = 0.085
  static let cornerScale: CGFloat = 0.51
  static let dragBias: CGFloat = 0.6
  static let spacing: CGFloat = 10
  static let artworkDestination: CGFloat = 12
  static let minimumDrag: CGFloat = 12
  static let openDistance: CGFloat = 32
  static let cover = AppSize.control
  static let progress: CGFloat = 42
  static let textHeight: CGFloat = 42
  static let minDiameter: CGFloat = 46
  static let height: CGFloat = 54
  static let bottomInset = AppSpacing.inset
  static let standaloneDock: CGFloat = 99
  static let flickVelocity: CGFloat = 200
  static let cornerThreshold: CGFloat = 205
  static let standaloneMax: CGFloat = 520
  static let maxWidth: CGFloat = 540
  static let minTabs = 3 * AppSize.target + 2 * AppSpacing.detail
  static let inset = (height - AppSize.target) / 2
  static let dockWidth = 2 * (AppSize.target + AppSpacing.compact)
  static let pause: TimeInterval = 0.1
  static let metadataInset = 3 * AppSize.target + 2 * AppSpacing.block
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

private struct ControlGlass<Outline: Shape>: ViewModifier {
  let shape: Outline
  let interactive: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityReduceTransparency) private var solid

  func body(content: Content) -> some View {
    if solid {
      content.foregroundStyle(AppColor.onPanel).background(AppColor.raised, in: shape)
    } else {
      content.glassEffect(.regular.interactive(interactive && !reduced), in: shape)
    }
  }
}

extension View {
  func controlGlass(in shape: some Shape, interactive: Bool = false) -> some View {
    modifier(ControlGlass(shape: shape, interactive: interactive))
  }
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
