import SwiftUI

#if DEBUG
  #Preview("Theme — compact Collection with the first corner selected") {
    @Previewable @State var theme = ThemeChoice()
    NavigationStack { ThemeCollection(choice: $theme) }
      .environment(\.appTheme, theme).preferredColorScheme(theme.mode.scheme)
  }

  #Preview("Theme — dark Mochi with the whole first row visible") {
    @Previewable @State var theme = ThemeChoice(preset: .mochi)
    NavigationStack { ThemeCollection(choice: $theme) }
      .environment(\.appTheme, theme).preferredColorScheme(.dark)
  }

  #Preview("Theme — final row with Eclipse selected") {
    @Previewable @State var theme = ThemeChoice(preset: .eclipse)
    NavigationStack { ThemeCollection(choice: $theme) }
      .frame(width: 402, height: 1100)
      .environment(\.appTheme, theme).preferredColorScheme(.dark)
  }

  #Preview("Theme — narrow phone with Gradient off") {
    @Previewable @State var theme: ThemeChoice = {
      var value = ThemeChoice(preset: .espresso)
      value.gradient = false
      return value
    }()
    NavigationStack { ThemeCollection(choice: $theme) }
      .frame(width: 320)
      .environment(\.appTheme, theme).preferredColorScheme(.dark)
  }

  #Preview("Theme Collection — first color below Album colors, AX3") {
    @Previewable @State var theme = ThemeChoice()
    NavigationStack { ThemeCollection(choice: $theme) }
      .environment(\.appTheme, theme)
      .environment(\.dynamicTypeSize, .accessibility3)
      .preferredColorScheme(.light)
  }

  #Preview("Theme Collection — large text, RTL") {
    @Previewable @State var theme = ThemeChoice(preset: .mochi)
    NavigationStack { ThemeCollection(choice: $theme) }
      .environment(\.appTheme, theme)
      .environment(\.layoutDirection, .rightToLeft)
      .environment(\.dynamicTypeSize, .accessibility2)
  }

  #Preview("Mixer — three colors over Nocturne") {
    @Previewable @State var theme = ThemeChoice(preset: .nocturne)
    NavigationStack { ThemeMixer(choice: $theme) }
      .environment(\.appTheme, theme).preferredColorScheme(.dark)
  }
#endif

struct ThemeCollection: View {
  @Binding var choice: ThemeChoice
  @State private var adjustment: Double?
  @Environment(\.scenePhase) private var phase
  @State private var confirmingReset = false
  @State private var sleeping = false
  @State private var columns = 4
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .footnote) private var tileWidth: CGFloat = AppSize.primaryAction + AppSpacing.detail

  var body: some View {
    Form {
      Picker("Appearance", selection: $choice.mode) {
        Label("System", systemImage: "circle.lefthalf.filled").tag(ThemeMode.system)
        Label("Light", systemImage: "sun.max").tag(ThemeMode.light)
        Label("Dark", systemImage: "moon").tag(ThemeMode.dark)
      }
      .labelsHidden().labelStyle(.iconOnly).pickerStyle(.segmented)
      .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
      .accessibilityIdentifier("theme-appearance")
      controls
      collection
    }
    .selectionHaptic(trigger: choice.preset)
    .modifier(MusicFormSurface())
    .environment(\.appTheme, preview)
    .navigationTitle("Theme").pageHeader()
    .onChange(of: phase) { if phase != .active { commitIntensity() } }
    .onDisappear { commitIntensity() }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Reset") { confirmingReset = true }
          .accessibilityIdentifier("theme-reset")
          .confirmationDialog("Reset all theme settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset Theme", role: .destructive) {
              adjustment = nil
              sleeping = false
              choice = ThemeChoice()
            }
          } message: {
            Text("Restore Jukebox, follow the system appearance, and clear all custom color mixes.")
          }
      }
    }
  }

  private var controls: some View {
    Section {
      Toggle(isOn: $choice.gradient) {
        Label("Gradient", systemImage: "swatchpalette")
      }
      .tint(AppColor.switchOn)
      .accessibilityIdentifier("theme-mesh")
      .onChange(of: choice.gradient) { if !choice.gradient { commitIntensity() } }
      if choice.gradient {
        intensity
        NavigationLink { ThemeMixer(choice: $choice) } label: {
          HStack {
            Label("Mix colors", systemImage: "slider.horizontal.3")
            Spacer()
            let points = choice.mix.points
            HStack(spacing: AppSpacing.detail) {
              ForEach(0..<3) { index in
                Circle().fill(Color(rgb: points[index].color))
                  .frame(width: AppSpacing.group, height: AppSpacing.group)
                  .overlay { Circle().strokeBorder(AppColor.border) }
              }
            }.accessibilityHidden(true)
          }
        }
        .accessibilityIdentifier("theme-mixer")
      }
      Toggle(isOn: $choice.albumColors) {
        Label("Album colors", systemImage: "opticaldisc")
      }
      .tint(AppColor.switchOn)
      .accessibilityHint("Use the cover colors on album pages")
      .accessibilityIdentifier("theme-album-colors")
    }
    .foregroundStyle(AppColor.foreground)
    .themeRow()
  }

  private var collection: some View {
    Section {
      if type.isAccessibilitySize {
        ForEach(ThemePreset.allCases) { preset in
          tile(preset)
            .padding(.vertical, AppSpacing.inset)
            .padding(.horizontal, AppSpacing.block)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
      } else {
        let presets = ThemePreset.allCases
        let gap = AppSpacing.group
        let minimum = tileWidth
        Grid(horizontalSpacing: gap, verticalSpacing: gap) {
          ForEach(Array(stride(from: 0, to: presets.count, by: columns)), id: \.self) { start in
            GridRow(alignment: .top) {
              ForEach(presets.dropFirst(start).prefix(columns)) { preset in
                tile(preset).frame(minWidth: 0, maxWidth: .infinity)
              }
            }
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: Int.self) { proxy in
          min(4, max(1, Int((proxy.size.width + gap) / (minimum + gap))))
        } action: { columns = $0 }
        .padding(gap)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
      }
    } header: {
      HStack {
        Text("Color theme").foregroundStyle(AppColor.supporting)
        Spacer()
        if choice.preset == .mochi {
          Button { sleeping.toggle() } label: {
            MochiCat(sleeping: sleeping).frame(width: AppSize.target, height: AppSize.target)
          }
          .buttonStyle(.plain).accessibilityLabel(sleeping ? "Wake Mochi" : "Let Mochi sleep")
        }
      }.frame(minHeight: AppSize.target)
    }
  }

  private func tile(_ preset: ThemePreset) -> some View {
    ThemeTile(preset: preset, selected: choice.preset == preset) { choice.preset = preset }
  }

  private var preview: ThemeChoice {
    var value = choice
    if let adjustment { value.strength = adjustment }
    return value
  }

  private func commitIntensity() {
    guard let adjustment else { return }
    self.adjustment = nil
    if choice.strength != adjustment { choice.strength = adjustment }
  }

  private var intensity: some View {
    let strength = Binding(get: { adjustment ?? choice.strength }, set: { value in
      if adjustment == nil { choice.strength = value } else { adjustment = value }
    })
    let layout = type >= .xxLarge
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
      : AnyLayout(HStackLayout(spacing: AppSpacing.group))
    return layout {
      Label("Intensity", systemImage: "dial.medium").accessibilityHidden(true)
      Slider(value: strength, in: 0...ThemeMix.maximum, step: 1) { editing in
        if editing {
          adjustment = choice.strength
        } else {
          commitIntensity()
        }
      }
      .accessibilityLabel("Intensity")
      .accessibilityValue("\(Int(strength.wrappedValue)) percent")
      .accessibilityIdentifier("theme-intensity")
      Text(strength.wrappedValue / 100, format: .percent.precision(.fractionLength(0)))
        .monospacedDigit().font(AppType.notice).foregroundStyle(AppColor.supporting)
        .frame(minWidth: AppSize.target, alignment: .trailing).accessibilityHidden(true)
    }
  }
}

private struct ThemeTile: View {
  let preset: ThemePreset
  let selected: Bool
  let select: () -> Void
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let large = type.isAccessibilitySize
    let layout = large
      ? AnyLayout(HStackLayout(spacing: AppSpacing.group))
      : AnyLayout(VStackLayout(spacing: AppSpacing.detail))
    Button(action: select) {
      layout {
        ThemePrint(preset: preset).equatable()
          .aspectRatio(1.8, contentMode: .fit)
          .frame(maxWidth: large ? AppSize.loadingRow : .infinity)
          .clipShape(.rect(cornerRadius: AppRadius.tile))
          .overlay {
            if selected {
              RoundedRectangle(cornerRadius: AppRadius.tile + AppSpacing.detail)
                .strokeBorder(AppColor.tint, lineWidth: 2).padding(-AppSpacing.detail)
            }
          }
          .overlay(alignment: .topTrailing) {
            if selected {
              Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(AppColor.canvas, AppColor.foreground)
                .font(AppSymbol.badge).padding(AppSpacing.detail)
            }
          }
        Text(preset.title).font(large ? AppType.primary : AppType.notice)
          .foregroundStyle(AppColor.foreground)
          .fixedSize(horizontal: false, vertical: true)
        if large { Spacer(minLength: 0) }
      }
      .frame(minHeight: AppSize.target)
      .contentShape(.rect)
    }
    .buttonStyle(ThemeCoverTap())
    .accessibilityLabel(preset.title)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("theme-" + preset.rawValue)
  }
}

private struct ThemeCoverTap: PrimitiveButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .onTapGesture(coordinateSpace: .global) { _ in configuration.trigger() }
      .accessibilityAction { configuration.trigger() }
  }
}
