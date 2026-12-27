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
  @State var colors: PDFColors
  let apply: (PDFColors) -> Void
  @Environment(\.dismiss) private var dismiss
  @Environment(\.self) private var environment
  @Environment(\.dynamicTypeSize) private var type

  private var choices: [(String, PDFColors)] {
    [("Original", .original), ("Paper", .parchment), ("Dusk", .dusk), ("Night", .night)]
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Text("At the water’s edge").font(.system(.title2, design: .serif, weight: .semibold))
            Text("The last light of the day fell across the shallows.").font(.system(.body, design: .serif))
          }
          .padding(.vertical, AppSpacing.compact)
          .foregroundStyle(colors.foreground)
          .listRowBackground(colors.background)
        }
        Section {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 110 : 60))],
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
                  Text(title).font(AppType.secondary)
                }
              }
              .buttonStyle(.plain).accessibilityLabel(title)
              .accessibilityIdentifier("pdf-theme-\(title)")
              .accessibilityAddTraits(selected ? .isSelected : [])
            }
          }
          .padding(.vertical, AppSpacing.compact)
          ColorPicker("Page", selection: picker(\.paper), supportsOpacity: false)
          ColorPicker("Ink", selection: picker(\.ink), supportsOpacity: false)
        } footer: {
          if colors.contrast < 4.5 {
            Text("Low contrast. Choose a darker or lighter ink before saving.")
          } else {
            Text("Colors affect the whole PDF, including photos and diagrams. Choose Original to restore printed colors.")
          }
        }
        Section {
          VStack(spacing: AppSpacing.compact) {
            HStack {
              Text("Dim page")
              Spacer()
              Text(colors.dim, format: .percent.precision(.fractionLength(0))).monospacedDigit()
            }
            Slider(value: $colors.dim, in: 0...0.45, step: 0.01)
              .accessibilityLabel("Dim page").accessibilityValue(colors.dim.formatted(.percent))
              .accessibilityIdentifier("pdf-dimming")
          }
        } footer: {
          Text("Applies only to this book. Your screen brightness stays the same.")
        }
      }
      .navigationTitle("PDF colors").navigationBarTitleDisplayMode(.inline)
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

  private func picker(_ key: WritableKeyPath<PDFColors, UInt32>) -> Binding<Color> {
    Binding(get: { PDFColors.original.color(colors[keyPath: key]) }, set: { value in
      let rgb = value.resolve(in: environment)
      func byte(_ component: Float) -> UInt32 { UInt32((min(1, max(0, component)) * 255).rounded()) }
      colors[keyPath: key] = byte(rgb.red) << 16 | byte(rgb.green) << 8 | byte(rgb.blue)
    })
  }
}

#if DEBUG
  #Preview("Books — warm PDF night colors") {
    PDFColorsView(colors: .night) { _ in }
  }
#endif
