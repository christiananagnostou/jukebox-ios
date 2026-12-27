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
      .background(Color.white)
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

struct PDFColorsView: View {
  @State private var colors: PDFColors
  let forEPUB: Bool
  let apply: (PDFColors) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.self) private var environment
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.verticalSizeClass) private var height

  init(colors: PDFColors, forEPUB: Bool = false, apply: @escaping (PDFColors) -> Void) {
    _colors = State(initialValue: colors.editablePreset)
    self.forEPUB = forEPUB
    self.apply = apply
  }

  private var choices: [(String, PDFColors)] {
    [(forEPUB ? "White" : "Original", .original), ("Paper", .parchment), ("Sage", .sage), ("Mist", .mist),
      ("Slate", .slate), ("Dusk", .dusk), ("Night", .night), ("Amber", .amber), ("Black", .black)]
  }

  private var preview: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text("At the water’s edge").font(.system(.title2, design: .serif, weight: .semibold))
      Text("The last light of the day fell across the shallows.").font(.system(.body, design: .serif))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(AppSpacing.block)
    .foregroundStyle(colors.foreground)
    .background(colors.background, ignoresSafeAreaEdges: [])
    .accessibilityHidden(true)
  }

  private var pinPreview: Bool { height != .compact && !type.isAccessibilitySize }

  private var baseline: PDFColors {
    choices.first { $0.1.paper == colors.paper && $0.1.ink == colors.ink }?.1
      ?? PDFColors(paper: colors.paper, ink: colors.ink)
  }

  var body: some View {
    NavigationStack {
      Form {
        if !pinPreview {
          preview.listRowInsets(EdgeInsets())
        }
        Section {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 110 : 86))],
            spacing: AppSpacing.block) {
            ForEach(choices, id: \.0) { title, option in
              let selected = colors.paper == option.paper && colors.ink == option.ink
              Button { colors = option } label: {
                VStack(spacing: AppSpacing.compact) {
                  Text("Aa").font(.system(.title3, design: .serif))
                    .foregroundStyle(option.foreground)
                    .frame(maxWidth: .infinity, minHeight: AppSize.sheetTarget)
                    .background(option.background, in: .rect(cornerRadius: AppRadius.tile))
                    .overlay {
                      RoundedRectangle(cornerRadius: AppRadius.tile).inset(by: selected ? -2 : 0)
                        .stroke(selected ? AppColor.tint : AppColor.border, lineWidth: selected ? 2 : 1)
                    }
                  Text(title).font(AppType.secondary).fontWeight(selected ? .semibold : .regular)
                }
              }
              .buttonStyle(.plain).accessibilityLabel(title)
              .accessibilityIdentifier("pdf-theme-\(title)")
              .accessibilityAddTraits(selected ? .isSelected : [])
              .accessibilityRemoveTraits(selected ? [] : .isSelected)
            }
          }
          .padding(.vertical, AppSpacing.compact)
          ColorPicker("Page", selection: picker(\.paper), supportsOpacity: false)
          ColorPicker("Ink", selection: picker(\.ink), supportsOpacity: false)
        }
        Section {
          adjustment("Warmth", value: level(\.warmth), range: 0...1, id: "pdf-warmth")
          adjustment("Ink contrast", value: level(\.contrastAdjustment), range: -0.5...0.5, id: "pdf-contrast")
          adjustment("Dim page", value: $colors.dim, range: 0...0.45, id: "pdf-dimming")
          Button("Reset adjustments") { colors = baseline }
            .disabled(colors == baseline)
            .accessibilityIdentifier("pdf-reset-adjustments")
        } footer: {
          if forEPUB {
            Text("Only the page and type change. Illustrations keep their colors. Your screen brightness stays the same.")
          } else {
            Text("Colors affect this PDF, including photos and diagrams. Choose Original to restore printed colors. Your screen brightness stays the same.")
          }
        }
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        if pinPreview { preview }
        else if colors.contrast < 4.5 { warning }
      }
      .safeAreaInset(edge: .bottom) {
        if pinPreview && colors.contrast < 4.5 { warning }
      }
      .navigationTitle(forEPUB ? "Page colors" : "PDF colors").navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(Color(uiColor: .systemGroupedBackground), for: .navigationBar)
      .toolbarBackgroundVisibility(.visible, for: .navigationBar)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", systemImage: "xmark") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", systemImage: "checkmark") { apply(colors); dismiss() }
            .disabled(colors.contrast < 4.5)
            .accessibilityIdentifier("pdf-colors-done")
        }
      }
    }
    .preferredColorScheme(colors.dark ? .dark : nil)
  }

  private var warning: some View {
    Text("Increase ink contrast or choose different colors to reach 4.5:1.")
      .font(AppType.secondary).padding(AppSpacing.compact)
      .frame(maxWidth: .infinity).background(.regularMaterial)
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
  #Preview("Books — preset warmth, contrast and dimming") {
    PDFColorsView(colors: .night, forEPUB: true) { _ in }
  }

  #Preview("Books — low-blue amber reading") {
    PDFColorsView(colors: .amber) { _ in }
  }

  #Preview("Books — custom PDF ink and warmth") {
    PDFColorsView(colors: .parchment) { _ in }
  }

  #Preview("Books — warm PDF night colors") {
    PDFColorsView(colors: .night) { _ in }
  }
#endif
