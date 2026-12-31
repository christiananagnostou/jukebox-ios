import SwiftUI

struct PhotoFolderFrame: ViewModifier {
  @ScaledMetric(relativeTo: .subheadline) var width: CGFloat = 128
  static func side(_ width: CGFloat) -> CGFloat { min(width, 220) }

  func body(content: Content) -> some View {
    let side = Self.side(width)
    content.frame(width: side, height: side * 98 / 128)
  }
}

extension View {
  func photoFolderFrame() -> some View { modifier(PhotoFolderFrame()) }
}

struct PhotoFolderArt<Print: View>: View {
  let id: String
  @ViewBuilder let photo: (CGFloat) -> Print
  @Environment(\.appTheme) private var theme
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let color = PhotoFolderTint(id: id, preset: theme.preset, scheme: scheme).face
    Color.clear.photoFolderFrame()
      .overlay {
        GeometryReader { area in
          let width = area.size.width, height = area.size.height
          FolderTab().fill(LinearGradient(
            colors: [color.mix(with: .white, by: 0.1, in: .device), color.mix(with: .black, by: 0.12, in: .device)],
            startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(height: height * 0.98)
          let printWidth = width * 0.81, printHeight = height * 0.8
          photo(max(1, printWidth - 4) / max(1, printHeight - 4))
            .padding(2)
            .frame(width: printWidth, height: printHeight)
            .background {
              RoundedRectangle(cornerRadius: AppRadius.artwork).fill(color.mix(with: .white, by: 0.82))
                .shadow(color: AppColor.scrim.opacity(0.26), radius: 4.5, y: 3)
            }
            .rotationEffect(.degrees(-3))
            .position(x: width * 0.505, y: height * 0.54)
          let pocket = UnevenRoundedRectangle(
            topLeadingRadius: 7, bottomLeadingRadius: 11, bottomTrailingRadius: 11, topTrailingRadius: 7)
          pocket.fill(LinearGradient(
            colors: [color.mix(with: .white, by: scheme == .light ? 0.05 : 0.12, in: .device), color],
            startPoint: .top, endPoint: .bottom))
            .shadow(color: AppColor.scrim.opacity(0.13), radius: 4, y: -3)
            .overlay {
              let edge = scheme == .light ? Color.black.opacity(0.10) : Color.white.opacity(0.18)
              pocket.strokeBorder(edge, lineWidth: 0.75)
              pocket.strokeBorder(Color.white.opacity(0.26)).mask(alignment: .top) { Color.white.frame(height: 1) }
            }
            .frame(height: 0.42 * height)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
      }
      .compositingGroup()
      .shadow(color: AppColor.scrim.opacity(0.13), radius: 4, y: 4)
      .accessibilityHidden(true)
  }
}

struct PhotoFolderTint {
  let panel: Color
  let tone: Color
  var face: Color { panel.mix(with: tone, by: 0.46) }

  init(id: String, preset: ThemePreset, scheme: ColorScheme) {
    let colors = preset.colors
    let slot = id.utf8.reduce(UInt(0)) { $0 &* 31 &+ UInt($1) }
    let index = Int(slot % UInt(colors.count))
    let transition = Double((slot / UInt(colors.count)) &* 23 % 82) / 100
    tone = Color(rgb: colors[index]).mix(with: Color(rgb: colors[(index + 1) % colors.count]), by: transition)
    panel = scheme == .light ? AppColor.panel.mix(with: AppColor.canvas, by: 0.25) : AppColor.panel
  }
}

private struct FolderTab: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: CGPoint(x: 0, y: 10))
    path.addQuadCurve(to: CGPoint(x: 9, y: 1), control: CGPoint(x: 0, y: 1))
    path.addLine(to: CGPoint(x: 43, y: 1))
    path.addCurve(to: CGPoint(x: 62, y: 12), control1: CGPoint(x: 52, y: 1), control2: CGPoint(x: 53, y: 12))
    path.addLine(to: CGPoint(x: 117, y: 12))
    path.addQuadCurve(to: CGPoint(x: 128, y: 23), control: CGPoint(x: 128, y: 12))
    path.addLine(to: CGPoint(x: 128, y: 84))
    path.addQuadCurve(to: CGPoint(x: 116, y: 96), control: CGPoint(x: 128, y: 96))
    path.addLine(to: CGPoint(x: 12, y: 96))
    path.addQuadCurve(to: CGPoint(x: 0, y: 84), control: CGPoint(x: 0, y: 96))
    path.closeSubpath()
    return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
      .scaledBy(x: rect.width / 128, y: rect.height / 96))
  }
}
