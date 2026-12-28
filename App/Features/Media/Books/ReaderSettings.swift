import SwiftUI

#if DEBUG
  #Preview("Books — unified PDF settings") {
    NavigationStack { ReaderOptions(style: ReaderStyle(), format: .pdf) }
  }

  #Preview("Books — unified EPUB settings, advanced appearance") {
    NavigationStack { ReaderOptions(style: ReaderStyle(), format: .epub, initialAdvancedAppearance: true) }
  }

  #Preview("Books — unified EPUB settings, large text") {
    NavigationStack { ReaderOptions(style: ReaderStyle(), format: .epub) }
      .environment(\.dynamicTypeSize, .accessibility2)
  }

  #Preview("Books — Reader in Amber") {
    let style = ReaderStyle()
    let _ = style.value.theme = .amber
    NavigationStack { ReaderOptions(style: style) }
  }

  #Preview("Books — reading appearance, Paper") {
    NavigationStack { ReaderSettings(access: nil) }.preferredColorScheme(.dark)
  }
  #Preview("Books — reading appearance, large text") {
    NavigationStack { ReaderSettings(access: nil) }.environment(\.dynamicTypeSize, .accessibility2)
  }
#endif

@MainActor @Observable final class ReaderStyle {
  private var access: CatalogSnapshotAccess?
  private var save: Task<Void, Never>?
  private(set) var loaded = false
  private(set) var failed = false
  var value = ReaderPreferences() {
    didSet {
      guard let access, oldValue != value else { return }
      save?.cancel()
      save = Task { [value] in
        do {
          try Task.checkCancellation()
          try await access.storage.saveReaderPreferences(value, access: access)
          if !Task.isCancelled { failed = false }
        } catch is CancellationError {
        } catch {
          if !Task.isCancelled { failed = true }
        }
      }
    }
  }

  func load(_ access: CatalogSnapshotAccess?) async {
    guard !loaded else { return }
    if let access {
      let saved = try? await access.storage.readerPreferences(access)
      guard !Task.isCancelled else { return }
      if let saved { value = saved }
    }
    self.access = access
    loaded = true
  }
}

extension ReaderPreferences.Theme {
  func scheme(following system: ColorScheme) -> ColorScheme {
    switch self {
    case .light, .paper: .light
    case .dark, .amber: .dark
    case .system: system
    }
  }

  var paper: Color {
    if self == .amber { return PDFColors.amber.background }
    if self == .paper { return PDFColors.parchment.background }
    if self == .light { return PDFColors.original.background }
    if self == .dark { return PDFColors.black.background }
    return AppColor.canvas
  }

  var ink: Color {
    if self == .amber { return PDFColors.amber.foreground }
    if self == .paper { return PDFColors.parchment.foreground }
    if self == .light { return PDFColors.original.foreground }
    if self == .dark { return PDFColors.black.foreground }
    return .primary
  }
}

extension ReaderPreferences {
  var paper: Color { pageColors?.background ?? theme.paper }
  var ink: Color { pageColors?.foreground ?? theme.ink }

  func scheme(following system: ColorScheme) -> ColorScheme {
    if let pageColors { return pageColors.dark ? .dark : .light }
    return theme.scheme(following: system)
  }

  func palette(_ system: ColorScheme) -> PDFColors {
    if let pageColors { return pageColors }
    switch theme {
    case .paper: return .parchment
    case .amber: return .amber
    case .dark: return .black
    case .light: return .original
    case .system: return system == .dark ? .black : .original
    }
  }
}

struct ReaderText: View {
  let text: String
  let preferences: ReaderPreferences
  @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17

  var body: some View {
    let type = ReaderTypography(preferences: preferences, base: base)
    Text(verbatim: text)
      .font(.system(size: type.size, design: preferences.face == .serif ? .serif : .default))
      .lineSpacing(type.leading)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .foregroundStyle(preferences.ink)
  }
}

struct ReaderSettings: View {
  let access: CatalogSnapshotAccess?
  @State private var style = ReaderStyle()

  var body: some View {
    ReaderOptions(style: style, format: .all)
      .navigationTitle("Books").navigationBarTitleDisplayMode(.inline)
      .disabled(!style.loaded)
      .task { await style.load(access) }
  }
}

struct ReaderOptions: View {
  enum Format: Equatable { case pdf, epub, all }
  @Bindable var style: ReaderStyle
  var format = Format.all
  var previous: Int?
  var goBack: (() -> Void)?
  var initialAdvancedAppearance = false
  @State private var showColors = false
  @State private var advancedAppearance = false
  @State private var advancedLayout = false
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.colorScheme) private var colorScheme

  private var fixed: Bool { format == .pdf && style.value.mode == .original }

  var body: some View {
    Form {
      Section("Layout") {
        if format != .epub {
          ReaderModePicker(mode: $style.value.mode)
          if format == .all || fixed {
            PDFZoomChoices(zoom: $style.value.zoom)
          }
          if let previous, let goBack {
            Button("Back to page \(previous + 1)", systemImage: "arrow.uturn.backward", action: goBack)
          }
        }
        if format != .pdf {
          choices("Layout", $style.value.flow.layout, EPUBSettings.Layout.allCases)
            .accessibilityIdentifier("epub-layout")
          Picker("Margins", selection: $style.value.flow.margins) {
            ForEach(EPUBSettings.Margins.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.accessibilityIdentifier("epub-margins")
        }
      }
      if !fixed {
        Section("Type") {
          Stepper("Text size · \(style.value.size)", value: $style.value.size, in: ReaderPreferences.sizes)
            .accessibilityIdentifier("reader-text-size")
        }
      }
      Section("Page color") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 112 : 60))],
          spacing: AppSpacing.group) {
          ForEach(ReaderPreferences.Theme.allCases, id: \.self) { theme in
            Button {
              var preferences = style.value
              preferences.theme = theme
              preferences.pageColors = nil
              style.value = preferences
            } label: { swatch(theme) }
            .buttonStyle(.plain).accessibilityLabel(theme.rawValue)
            .accessibilityIdentifier("reader-theme-\(theme.rawValue)")
            .accessibilityAddTraits(theme == style.value.theme && style.value.pageColors == nil ? .isSelected : [])
          }
        }.padding(.vertical, AppSpacing.compact)
      }
      Section("Advanced") {
        DisclosureGroup("Advanced appearance", isExpanded: $advancedAppearance) {
          Button {
            showColors = true
          } label: {
            LabeledContent("Page colors") {
              Text("Aa").font(.system(.body, design: .serif))
                .foregroundStyle(style.value.ink)
                .padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.compact)
                .background(style.value.paper, in: .rect(cornerRadius: AppRadius.tile))
                .environment(\.colorScheme, style.value.scheme(following: colorScheme))
              Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
            }
          }.foregroundStyle(.primary).accessibilityIdentifier("reader-colors")
          if !fixed {
            choices("Typeface", $style.value.face, ReaderPreferences.Face.allCases)
            choices("Line spacing", $style.value.spacing, ReaderPreferences.Spacing.allCases)
            if format != .pdf {
              Picker("Paragraph spacing", selection: $style.value.flow.paragraphs) {
                ForEach(ReaderPreferences.Spacing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
              }
            }
            ReaderSample(preferences: style.value)
              .listRowBackground(style.value.paper.environment(\.colorScheme,
                style.value.scheme(following: colorScheme)))
          }
        }.accessibilityIdentifier("reader-advanced-appearance")
        if format != .pdf {
          DisclosureGroup("Advanced layout", isExpanded: $advancedLayout) {
            Toggle("Justify paragraphs", isOn: $style.value.flow.justified)
              .accessibilityIdentifier("epub-justify")
            Toggle("Hyphenation", isOn: $style.value.flow.hyphenate)
          }.accessibilityIdentifier("reader-advanced-layout")
        }
      }
      Button("Restore reading defaults") { style.value = ReaderPreferences() }
        .accessibilityIdentifier("reader-reset")
      if style.failed { Text("Couldn’t save reading preferences.").foregroundStyle(.secondary) }
    }
    .modifier(MusicFormSurface())
    .onAppear {
      if initialAdvancedAppearance { advancedAppearance = true }
    }
    .sheet(isPresented: $showColors) {
      PDFColorsView(colors: style.value.palette(colorScheme), forEPUB: format == .epub) { style.value.pageColors = $0 }
        .environment(\.dynamicTypeSize, type)
    }
  }

  private func swatch(_ theme: ReaderPreferences.Theme) -> some View {
    let selected = theme == style.value.theme && style.value.pageColors == nil
    return VStack(spacing: AppSpacing.compact) {
      Text("Aa").font(.system(.title3, design: .serif)).foregroundStyle(theme.ink)
        .frame(maxWidth: .infinity, minHeight: AppSize.sheetTarget)
        .background(theme.paper, in: .rect(cornerRadius: AppRadius.tile))
        .environment(\.colorScheme, theme.scheme(following: colorScheme))
        .overlay {
          RoundedRectangle(cornerRadius: AppRadius.tile).inset(by: selected ? -2 : 0)
            .stroke(selected ? AppColor.tint : AppColor.border, lineWidth: selected ? 2 : 1)
        }
      Text(theme.rawValue).font(AppType.secondary)
    }
  }

  @ViewBuilder private func choices<Choice: Hashable & RawRepresentable>(
    _ title: String, _ selection: Binding<Choice>, _ values: [Choice]
  ) -> some View where Choice.RawValue == String {
    let picker = Picker(title, selection: selection) {
      ForEach(values, id: \.self) { Text($0.rawValue).tag($0) }
    }
    if type >= .xxLarge { picker } else { picker.pickerStyle(.segmented) }
  }
}

private struct ReaderSample: View {
  let preferences: ReaderPreferences
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    ReaderText(
      text: "The tide had taken all the footprints but one. It pointed out to sea from the last dry step of the landing.",
      preferences: preferences)
    .padding(.vertical, AppSpacing.compact)
    .environment(\.colorScheme, preferences.scheme(following: scheme))
  }
}

struct ReaderModePicker: View {
  @Binding var mode: ReaderPreferences.Mode
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    let picker = Picker("PDF view", selection: $mode) {
      ForEach(ReaderPreferences.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }
    .accessibilityIdentifier("book-mode")
    if type.isAccessibilitySize { picker.pickerStyle(.menu) }
    else { picker.pickerStyle(.segmented) }
  }
}
