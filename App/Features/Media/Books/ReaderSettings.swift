import SwiftUI

#if DEBUG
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
  var failed = false
  var value = ReaderPreferences() {
    didSet {
      guard let access, oldValue != value else { return }
      save?.cancel()
      save = Task { [value] in
        do {
          try await access.storage.saveReaderPreferences(value, access: access)
        } catch is CancellationError {
        } catch { failed = true }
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
    return self == .paper ? Color(red: 0.972, green: 0.948, blue: 0.877) : AppColor.canvas
  }

  var ink: Color {
    if self == .amber { return PDFColors.amber.foreground }
    return self == .paper ? Color(red: 0.2, green: 0.175, blue: 0.137) : .primary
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
      .foregroundStyle(preferences.theme.ink)
  }
}

struct ReaderSettings: View {
  let access: CatalogSnapshotAccess?
  @State private var style = ReaderStyle()

  var body: some View {
    ReaderOptions(style: style, showDefaults: true)
      .navigationTitle("Books").navigationBarTitleDisplayMode(.inline)
      .disabled(!style.loaded)
      .task { await style.load(access) }
  }
}

struct ReaderOptions: View {
  @Bindable var style: ReaderStyle
  var showDefaults = false
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Form {
      if showDefaults {
        Section {
          ReaderModePicker(mode: $style.value.mode)
        } header: {
          Text("Default PDF view")
        } footer: {
          Text("Reader adapts text and illustrations. Scans, complex pages and comics keep their original layout.")
        }
      }
      Section {
        ReaderSample(preferences: style.value)
          .listRowBackground(style.value.theme.paper
            .environment(\.colorScheme, style.value.theme.scheme(following: colorScheme)))
      } header: {
        Text("Reader and EPUB")
      }
      Section("Page color") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 112 : 60))],
          spacing: AppSpacing.group)
        {
          ForEach(ReaderPreferences.Theme.allCases, id: \.self) { theme in
            Button { style.value.theme = theme } label: {
              swatch(theme)
            }
            .buttonStyle(.plain).accessibilityLabel(theme.rawValue)
            .accessibilityIdentifier("reader-theme-\(theme.rawValue)")
            .accessibilityAddTraits(theme == style.value.theme ? .isSelected : [])
          }
        }.padding(.vertical, AppSpacing.compact)
      }
      Section("Type") {
        Stepper("Text size · \(style.value.size)", value: $style.value.size, in: ReaderPreferences.sizes)
          .accessibilityIdentifier("reader-text-size")
        choices("Typeface", $style.value.face, ReaderPreferences.Face.allCases)
        choices("Line spacing", $style.value.spacing, ReaderPreferences.Spacing.allCases)
      }
      if style.failed { Text("Couldn’t save reading preferences.").foregroundStyle(.secondary) }
    }
    .modifier(MusicFormSurface())
  }

  private func swatch(_ theme: ReaderPreferences.Theme) -> some View {
    let selected = theme == style.value.theme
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
    .environment(\.colorScheme, preferences.theme.scheme(following: scheme))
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
