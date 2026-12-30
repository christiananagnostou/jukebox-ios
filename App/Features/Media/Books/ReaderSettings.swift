import SwiftUI

#if DEBUG
  #Preview("Books — unreadable reading settings") {
    @Previewable @State var style = ReaderStyle()
    NavigationStack {
      ReaderOptions(style: style, format: .pdf)
        .task {
          let store = LibraryStorage()
          let account = String(repeating: "a", count: 64)
          let access = CatalogSnapshotAccess(storage: store, account: account, lease: await store.lease(account: account))
          try? await store.seedUnreadableReaderPreferences(access)
          await style.load(access)
        }
    }
  }

  #Preview("Books — shared layout switches on, dark") {
    let style = ReaderStyle()
    let _ = style.value.mode = .reader
    let _ = style.value.flow.justified = true
    let _ = style.value.flow.hyphenate = true
    NavigationStack { ReaderOptions(style: style, format: .pdf, advancedLayout: true) }
      .preferredColorScheme(.dark)
  }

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
  private(set) var unreadable = false
  private(set) var resetting = false
  var value = ReaderPreferences() {
    didSet {
      guard let access, !unreadable, oldValue != value else { return }
      save?.cancel()
      save = Task { [value] in
        do {
          try Task.checkCancellation()
          try await access.storage.saveReaderPreferences(value, access: access)
          if !Task.isCancelled { failed = false }
        } catch is CancellationError {
        } catch is ReaderPreferences.Unreadable {
          guard !Task.isCancelled else { return }
          unreadable = true
          failed = false
        } catch {
          if !Task.isCancelled { failed = true }
        }
      }
    }
  }

  func load(_ access: CatalogSnapshotAccess?) async {
    guard !loaded else { return }
    if let access {
      do {
        let saved = try await access.storage.readerPreferences(access)
        try Task.checkCancellation()
        value = saved
      } catch is CancellationError {
        return
      } catch {
        unreadable = true
      }
    }
    self.access = access
    loaded = true
  }

  func replaceUnreadableSettings() async {
    guard let access, unreadable, !resetting else { return }
    resetting = true
    defer { resetting = false }
    do {
      try await access.storage.resetReaderPreferences(access)
      value = ReaderPreferences()
      unreadable = false
      failed = false
    } catch is CancellationError {
    } catch {
      failed = true
    }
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
    return AppColor.document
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
      .navigationTitle("Books").pageHeader()
      .disabled(!style.loaded)
      .task { await style.load(access) }
  }
}

struct ReaderOptions: View {
  enum Format: Equatable { case pdf, epub, all }
  @Bindable var style: ReaderStyle
  var format = Format.all
  var initialAdvancedAppearance = false
  @State private var unreadableColors: PDFColors?
  @State private var confirmingReset = false
  @State private var advancedAppearance = false
  @State var advancedLayout = false
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.colorScheme) private var colorScheme

  private var fixed: Bool { format == .pdf && style.value.mode == .original }

  private var adjustments: Binding<PDFColors> {
    Binding {
      unreadableColors ?? style.value.palette(colorScheme).editablePreset
    } set: { colors in
      guard colors.contrast >= 4.5 else {
        unreadableColors = colors
        return
      }
      unreadableColors = nil
      style.value.pageColors = colors
    }
  }

  var body: some View {
    Form {
      if style.unreadable {
        Section {
          Text("Jukebox couldn’t read your saved settings. Changes are temporary until you restore reading defaults.")
            .accessibilityIdentifier("reader-settings-unreadable")
          restoreDefaults
          if style.failed { Text("Couldn’t restore reading defaults.").foregroundStyle(.secondary) }
        }.themeRow()
      }
      Section("Layout") {
        if format != .epub {
          ReaderModePicker(mode: $style.value.mode)
          if format == .all || fixed {
            PDFLayoutChoices(zoom: $style.value.zoom)
          }
        }
        if format != .pdf {
          choices("EPUB layout", $style.value.flow.layout, EPUBSettings.Layout.allCases)
            .accessibilityIdentifier("epub-layout")
        }
        if !fixed {
          Picker("Margins", selection: $style.value.flow.margins) {
            ForEach(EPUBSettings.Margins.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.accessibilityIdentifier("reader-margins")
          Stepper("Text size · \(style.value.size)", value: $style.value.size, in: ReaderPreferences.sizes)
            .accessibilityIdentifier("reader-text-size")
        }
      }.themeRow()
      Section("Page color") {
        ReaderPresetRow(selected: style.value.preset) { preset in
          unreadableColors = nil
          style.value.select(preset)
        }
      }.themeRow()
      Section {
        DisclosureGroup("Advanced appearance", isExpanded: $advancedAppearance) {
          if !fixed {
            choices("Typeface", $style.value.face, ReaderPreferences.Face.allCases)
            choices("Line spacing", $style.value.spacing, ReaderPreferences.Spacing.allCases)
          }
          if format == .all {
            ReaderSample(preferences: style.value)
              .listRowBackground(style.value.paper.environment(\.colorScheme,
                style.value.scheme(following: colorScheme)))
          }
          ReaderColorAdjustments(colors: adjustments)
          if unreadableColors != nil {
            Button("Use last readable colors") { unreadableColors = nil }
          }
        }
        if !fixed {
          DisclosureGroup("Advanced layout", isExpanded: $advancedLayout) {
            Picker("Paragraph spacing", selection: $style.value.flow.paragraphs) {
              ForEach(ReaderPreferences.Spacing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Justify paragraphs", isOn: $style.value.flow.justified)
              .tint(AppColor.switchOn)
              .accessibilityIdentifier("epub-justify")
            Toggle("Hyphenation", isOn: $style.value.flow.hyphenate)
              .tint(AppColor.switchOn)
          }
        }
      } footer: {
        if advancedAppearance {
          Text("Page colors affect the entire printed PDF. EPUB illustrations keep their colors.")
        }
      }.themeRow()
      if !style.unreadable {
        restoreDefaults.themeRow()
        if style.failed { Text("Couldn’t save reading preferences.").foregroundStyle(.secondary) }
      }
    }
    .disabled(style.resetting)
    .modifier(MusicFormSurface())
    .onAppear {
      if initialAdvancedAppearance { advancedAppearance = true }
    }
  }

  private var restoreDefaults: some View {
    Button("Restore reading defaults") {
      if style.unreadable {
        confirmingReset = true
      } else {
        unreadableColors = nil
        style.value = ReaderPreferences()
      }
    }
    .accessibilityIdentifier("reader-reset")
    .alert("Replace saved reading settings?", isPresented: $confirmingReset) {
      Button("Restore defaults", role: .destructive) {
        Task {
          await style.replaceUnreadableSettings()
          if !style.unreadable { unreadableColors = nil }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This replaces the PDF and EPUB settings saved on this device. Bookmarks and reading progress stay the same.")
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
