import SwiftUI

extension PDFColors {
  func color(_ value: UInt32) -> Color {
    Color(red: channel(value, 16), green: channel(value, 8), blue: channel(value, 0))
  }

  var background: Color { color(paper) }
  var foreground: Color { color(ink) }
  var dark: Bool { luminance(paper) < luminance(ink) }

  private func mix(_ transform: (Double, Double) -> Double) -> Color {
    func component(_ shift: Int) -> Double { transform(channel(paper, shift), channel(ink, shift)) }
    return Color(red: component(16), green: component(8), blue: component(0))
  }

  var inversion: Color { mix { $0 < $1 ? 1 : 0 } }
  var gain: Color { mix { abs($0 - $1) } }
  var floor: Color { mix(min) }
}

struct PDFPageColors: ViewModifier {
  let colors: PDFColors

  func body(content: Content) -> some View {
    content
      .background(Color.white, ignoresSafeAreaEdges: [])
      .overlay {
        if colors != .original {
          colors.inversion.blendMode(.difference).allowsHitTesting(false)
          colors.gain.blendMode(.multiply).allowsHitTesting(false)
          colors.floor.blendMode(.plusLighter).allowsHitTesting(false)
        }
      }
      .compositingGroup()
  }
}

struct ReaderPresetRow: View {
  let selected: ReaderPreset?
  let select: (ReaderPreset) -> Void
  @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 64

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: AppSpacing.group) {
          ForEach(ReaderPreset.allCases, id: \.self) { preset in
            let active = selected == preset
            Button { select(preset) } label: {
              VStack(spacing: AppSpacing.compact) {
                Group {
                  if let colors = preset.colors {
                    Text("Aa").foregroundStyle(colors.foreground)
                  } else {
                    Image(systemName: "circle.lefthalf.filled")
                  }
                }
                .font(.system(.title3, design: .serif))
                .frame(width: width).frame(minHeight: AppSize.target)
                .background(preset.colors?.background ?? AppColor.document, in: .rect(cornerRadius: AppRadius.tile))
                .overlay {
                  RoundedRectangle(cornerRadius: AppRadius.tile).inset(by: active ? -2 : 0)
                    .stroke(active ? AppColor.tint : AppColor.border, lineWidth: active ? 2 : 1)
                }
                Text(preset.rawValue).font(AppType.secondary).fontWeight(active ? .bold : .regular)
              }
            }
            .buttonStyle(.plain).accessibilityLabel(preset.rawValue)
            .accessibilityIdentifier("reader-theme-\(preset.rawValue)")
            .accessibilityAddTraits(active ? .isSelected : [])
            .id(preset)
          }
        }.padding(AppSpacing.detail)
      }
      .scrollIndicators(.hidden)
      .accessibilityIdentifier("reader-presets")
      .onChange(of: selected, initial: true) { _, value in
        if let value { proxy.scrollTo(value, anchor: .center) }
      }
    }
  }
}

struct ReaderColorAdjustments: View {
  @Binding var colors: PDFColors
  @Environment(\.self) private var environment

  var body: some View {
    ColorPicker("Page", selection: picker(\.paper), supportsOpacity: false)
    ColorPicker("Ink", selection: picker(\.ink), supportsOpacity: false)
    if !colors.isReadable {
      Text("Changes paused. Increase ink contrast or change the colors to reach 4.5:1.")
        .font(AppType.notice)
    }
    adjustment("Warmth", value: level(\.warmth), range: PDFColors.warmthRange, id: "pdf-warmth")
    adjustment("Ink contrast", value: level(\.contrastAdjustment), range: PDFColors.contrastRange, id: "pdf-contrast")
    adjustment("Dim page", value: $colors.dim, range: PDFColors.dimRange, id: "pdf-dimming")
    Button("Reset adjustments") { colors = colors.baseline }
      .disabled(colors == colors.baseline)
      .accessibilityIdentifier("pdf-reset-adjustments")
  }

  private func level(_ key: WritableKeyPath<PDFColors, Double?>) -> Binding<Double> {
    Binding(get: { colors[keyPath: key] ?? 0 }, set: { value in
      colors[keyPath: key] = abs(value) < 0.005 ? nil : value
    })
  }

  private func adjustment(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, id: String) -> some View {
    let percent = value.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
    return VStack(spacing: AppSpacing.detail) {
      HStack {
        Text(title)
        Spacer()
        Text(percent).monospacedDigit()
      }
      Slider(value: value, in: range, step: 0.01)
        .accessibilityLabel(title).accessibilityValue(percent).accessibilityIdentifier(id)
    }
  }

  private func picker(_ key: WritableKeyPath<PDFColors, UInt32>) -> Binding<Color> {
    Binding(get: { PDFColors.original.color(colors[keyPath: key]) }, set: { value in
      let rgb = value.resolve(in: environment)
      func byte(_ component: Float) -> UInt32 { UInt32((min(1, max(0, component)) * 255).rounded()) }
      colors[keyPath: key] = byte(rgb.red) << 16 | byte(rgb.green) << 8 | byte(rgb.blue)
    })
  }
}

#if DEBUG
  #Preview("Books — inline Night adjustments") {
    let style = ReaderStyle()
    let _ = style.value.select(.night)
    NavigationStack { ReaderOptions(style: style, format: .pdf, initialAdvancedAppearance: true) }
  }
#endif
