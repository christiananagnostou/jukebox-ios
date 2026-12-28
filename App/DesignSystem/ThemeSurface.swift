import SwiftUI
import UIKit

extension Color {
  init(rgb: UInt32) {
    self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
      blue: Double(rgb & 255) / 255)
  }
}

enum ThemeRole: Hashable, ShapeStyle {
  case canvas, panel, raised, foreground, supporting, accent, border, quiet, switchOn, selection, phoneTime, desktopTime

  func resolve(in environment: EnvironmentValues) -> Color.Resolved {
    let choice = environment.appTheme
    let dark = environment.colorScheme == .dark
    let colors = choice.preset.palette(dark: dark)
    let ink = Color(rgb: colors.foreground)
    let base = Color(rgb: colors.canvas)
    let highContrast = environment.colorSchemeContrast == .increased
    let amount = environment.accessibilityReduceTransparency ? 0 : choice.intensity
    let reinforce = highContrast ? 1 : min(0.82, amount / ThemeMix.maximum)
    let accent = Color(rgb: colors.accent)
    let finish = choice.preset.finish
    let value: Color
    switch self {
    case .canvas: value = base
    case .panel:
      let panel = Color(rgb: colors.panel)
      value = finish == .tinted ? panel.mix(with: accent, by: 0.05) : panel
    case .raised: value = Color(rgb: colors.raised)
    case .foreground: value = ink
    case .supporting: value = Color(rgb: colors.supporting).mix(with: ink, by: reinforce)
    case .accent: value = accent.mix(with: ink, by: reinforce)
    case .border:
      value = base.mix(with: finish == .outlined ? accent : ink, by: highContrast ? 0.65 : (finish == .outlined ? 0.45 : 0.16))
    case .selection:
      value = (finish == .soft ? ink : accent).opacity(highContrast ? 0.28 : (finish == .soft ? 0.13 : 0.19))
    case .phoneTime, .desktopTime:
      let swatch = choice.preset.colors[self == .phoneTime ? 0 : 1]
      let legibility = (dark ? 0.28 : 0.59) + (dark ? 0.17 : 0.11) * amount / ThemeMix.maximum
      value = Color(rgb: swatch).mix(with: ink, by: legibility, in: .device)
    case .quiet: value = base.mix(with: ink, by: dark ? 0.095 : 0.07)
    case .switchOn:
      value = choice.preset == .jukebox ? Color(rgb: dark ? 0x858585 : 0x525252) : accent
    }
    return value.resolve(in: environment)
  }
}

extension EnvironmentValues {
  @Entry var themeSelection: Binding<ThemeChoice> = .constant(ThemeChoice())
}

private struct ThemeHost: ViewModifier {
  @AppStorage(ThemeChoice.key) private var bytes = Data()
  let forcedAppearance: ColorScheme?

  func body(content: Content) -> some View {
    let snapshot = bytes
    let choice = ThemeChoice.read(snapshot)
    let selection = Binding(get: {
      bytes == snapshot ? choice : ThemeChoice.read(bytes)
    }, set: { updated in
      if let data = try? JSONEncoder().encode(updated), data != bytes { bytes = data }
    })
    content
      .environment(\.themeSelection, selection)
      .tint(AppColor.tint)
      .environment(\.appTheme, choice)
      .background {
        WindowAppearance(scheme: forcedAppearance ?? choice.mode.scheme)
          .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
      }
  }
}

private struct WindowAppearance: UIViewRepresentable {
  let scheme: ColorScheme?

  final class Anchor: UIView {
    var style: UIUserInterfaceStyle = .unspecified {
      didSet { apply() }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      apply()
    }

    private func apply() {
      guard let window, window.overrideUserInterfaceStyle != style else { return }
      window.overrideUserInterfaceStyle = style
    }
  }

  func makeUIView(context: Context) -> Anchor { Anchor() }

  func updateUIView(_ view: Anchor, context: Context) {
    view.style = scheme.map { $0 == .dark ? .dark : .light } ?? .unspecified
  }
}

extension View {
  func jukeboxTheme(appearance: ColorScheme?) -> some View {
    modifier(ThemeHost(forcedAppearance: appearance))
  }

  func themePanel(radius: CGFloat = AppRadius.panel) -> some View {
    background { ThemePanel(radius: radius) }
  }

  func themeRow() -> some View {
    listRowBackground(AppColor.panel).listRowSeparatorTint(AppColor.border)
  }

  func themeCanvas() -> some View {
    foregroundStyle(AppColor.foreground)
      .background { ThemeBackdrop().ignoresSafeArea() }
  }
}

private struct ThemePanel: View {
  let radius: CGFloat
  @Environment(\.appTheme) private var choice
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    let outline = choice.preset.finish == .outlined || contrast == .increased
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    shape.fill(AppColor.panel)
      .overlay { if outline { shape.strokeBorder(AppColor.border, lineWidth: 1) } }
      .allowsHitTesting(false)
  }
}

struct ThemeBackdrop: View {
  @Environment(\.appTheme) private var choice
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorScheme) private var scheme
  @Environment(\.colorSchemeContrast) private var contrast

  var body: some View {
    AppColor.canvas.overlay {
      if !opaque, contrast == .standard, choice.intensity > 0 {
        ThemeWash(points: choice.mix.points, background: scheme)
          .equatable()
          .opacity(choice.intensity / 100)
      }
    }
    .allowsHitTesting(false).accessibilityHidden(true)
  }
}

struct ThemeWash: View, Equatable {
  let points: [ThemeMix.Point]
  var background: ColorScheme?
  private static let side = 9
  private static let grid = (0 ..< side * side).map { i in
    SIMD2<Float>(Float(i % side), Float(i / side)) / Float(side - 1)
  }

  var body: some View {
    let stops = points.map { point in
      (SIMD2<Float>(Float(point.x), Float(point.y)),
       SIMD3<Float>(Float(point.color >> 16 & 255), Float(point.color >> 8 & 255), Float(point.color & 255)) / 255)
    }
    let samples = Self.grid.map { position in
      var total: Float = 0
      var rgb = SIMD3<Float>.zero
      for (center, color) in stops {
        let d = position - center
        let weight = max(0, 1 - (d.x * d.x + d.y * d.y) * 2.4)
        total += weight * weight
        rgb += color * (weight * weight)
      }
      rgb /= max(0.0001, total)
      let sample = Color.Resolved(red: rgb.x, green: rgb.y, blue: rgb.z, opacity: min(1, total))
      return background.map { Self.readable(sample, on: $0) } ?? sample
    }
    MeshGradient(width: Self.side, height: Self.side, points: Self.grid, resolvedColors: samples)
  }

  static func readable(_ color: Color.Resolved, on scheme: ColorScheme) -> Color.Resolved {
    var result = color
    if scheme == .dark {
      let luminance = color.linearRed * 0.2126 + color.linearGreen * 0.7152 + color.linearBlue * 0.0722
      let scale = 0.095 / max(0.095, luminance)
      result.linearRed *= scale
      result.linearGreen *= scale
      result.linearBlue *= scale
    } else {
      let luma = color.red * 0.2126 + color.green * 0.7152 + color.blue * 0.0722
      let scale = 0.24 / max(0.24, 1 - luma)
      result = Color.Resolved(red: 1 - (1 - color.red) * scale, green: 1 - (1 - color.green) * scale,
        blue: 1 - (1 - color.blue) * scale, opacity: color.opacity)
    }
    return result
  }
}

#if DEBUG
  #Preview("Theme surfaces — Arcade and Listening at full intensity") {
    @Previewable @State var choice = ThemeChoice(preset: .arcade)
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      Text("This week").font(AppType.section)
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        Label("Phone", systemImage: "iphone").foregroundStyle(AppColor.phoneTime)
        Label("Desktop", systemImage: "desktopcomputer").foregroundStyle(AppColor.desktopTime)
        Text("Listening history").font(AppType.primary).foregroundStyle(AppColor.supporting)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(AppSpacing.block)
      .themePanel()
      Text("Playback devices").foregroundStyle(AppColor.tint)
    }
    .padding(AppSpacing.roomy)
    .frame(maxHeight: .infinity)
    .themeCanvas().environment(\.appTheme, choice)
    .onAppear { choice.strength = ThemeMix.maximum }
  }
#endif
