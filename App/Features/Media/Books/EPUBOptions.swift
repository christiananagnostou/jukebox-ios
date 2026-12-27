import SwiftUI

#if DEBUG
  #Preview("Books — EPUB without inline emphasis") {
    EPUBOptions(settings: EPUBSettings(layout: .simple), defaults: ReaderPreferences()) { _ in }
  }

  #Preview("Books — EPUB typography and layout") {
    EPUBOptions(settings: EPUBSettings(), defaults: ReaderPreferences()) { _ in }
  }

  #Preview("Books — EPUB night reading at large text") {
    EPUBOptions(settings: EPUBSettings(colors: .night), defaults: ReaderPreferences()) { _ in }
      .environment(\.dynamicTypeSize, .accessibility1)
  }
#endif

extension EPUBSettings {
  var ink: Color { colors?.foreground ?? type.theme.ink }
  var paper: Color { colors?.background ?? type.theme.paper }

  func scheme(_ system: ColorScheme) -> ColorScheme {
    if let colors { return colors.dark ? .dark : .light }
    return type.theme.scheme(following: system)
  }

  func palette(_ system: ColorScheme) -> PDFColors {
    if let colors { return colors }
    if type.theme == .amber { return .amber }
    if type.theme == .paper { return .parchment }
    return scheme(system) == .dark ? .black : .original
  }

  var inset: CGFloat {
    switch margins {
    case .narrow: AppSpacing.compact + AppSpacing.detail
    case .standard: AppSpacing.section
    case .wide: 2 * AppSpacing.section
    }
  }
}

struct EPUBOptions: View {
  @State var settings: EPUBSettings
  let defaults: ReaderPreferences
  let apply: (EPUBSettings?) -> Void
  @State private var showColors = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .body) private var base: CGFloat = 17
  @State private var previewWidth: CGFloat = 280
  @State private var interaction = ReaderInteraction()

  private var preview: some View {
    let lines = type.isAccessibilitySize ? ["Low tide.", "A quiet sea."] : [
      "The tide had taken all the footprints but one.",
      "It pointed out to sea from the last dry step of the landing.",
    ]
    var blocks = lines.map { ReadingBlock(kind: .paragraph, text: $0, bounds: .zero) }
    blocks[0].emphasis = [.init(range: NSRange(location: 0, length: lines[0].utf16.count), style: .italic)]
    let sample = ReaderPageContent(blocks: blocks, illustrations: [:])
    return ReaderDocument(content: sample, typography: ReaderTypography(preferences: settings.type,
      base: base, epub: settings), width: previewWidth, interaction: interaction)
      .frame(maxWidth: .infinity)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { previewWidth = max(1, $0) }
      .padding(.horizontal, settings.inset)
      .padding(.vertical, AppSpacing.block)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .environment(\.colorScheme, settings.scheme(scheme))
      .listRowInsets(EdgeInsets())
      .listRowBackground(settings.paper.environment(\.colorScheme, settings.scheme(scheme)))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          preview
        }
        Section {
          Picker("Layout", selection: $settings.layout) {
            ForEach(EPUBSettings.Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          .modifier(LayoutPickerStyle(large: type.isAccessibilitySize))
          .accessibilityIdentifier("epub-layout")
        } footer: {
          Text("Simple removes bold and italics and replaces inline pictures with descriptions when available. Image-only pages keep their pictures.")
        }
        Section {
          Button { showColors = true } label: {
            HStack {
              Text("Page colors")
              Spacer()
              Text("Aa").font(.system(.body, design: .serif))
                .foregroundStyle(settings.ink)
                .padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.compact)
                .background(settings.paper, in: .rect(cornerRadius: AppRadius.tile))
                .environment(\.colorScheme, settings.scheme(scheme))
              Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
            }
          }.foregroundStyle(.primary).accessibilityLabel("Page colors").accessibilityIdentifier("epub-colors")
          Stepper("Text size · \(settings.type.size)", value: $settings.type.size, in: ReaderPreferences.sizes)
            .accessibilityIdentifier("reader-text-size")
          Picker("Typeface", selection: $settings.type.face) {
            ForEach(ReaderPreferences.Face.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          Picker("Line spacing", selection: $settings.type.spacing) {
            ForEach(ReaderPreferences.Spacing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          Picker("Paragraph spacing", selection: $settings.paragraphs) {
            ForEach(ReaderPreferences.Spacing.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }
          Picker("Margins", selection: $settings.margins) {
            ForEach(EPUBSettings.Margins.allCases, id: \.self) { Text($0.rawValue).tag($0) }
          }.accessibilityIdentifier("epub-margins")
          Toggle("Justify paragraphs", isOn: $settings.justified).accessibilityIdentifier("epub-justify")
          Toggle("Hyphenation", isOn: $settings.hyphenate)
        } header: {
          Text("This book")
        }
        Button("Restore reading defaults") { settings = EPUBSettings(type: defaults) }
          .accessibilityIdentifier("epub-reset")
      }
      .navigationTitle("Reading appearance").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", systemImage: "xmark") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", systemImage: "checkmark") {
            apply(settings == EPUBSettings(type: defaults) ? nil : settings)
            dismiss()
          }.accessibilityIdentifier("reader-style-done")
        }
      }
      .sheet(isPresented: $showColors) {
        PDFColorsView(colors: settings.palette(scheme), forEPUB: true) { settings.colors = $0 }
          .environment(\.dynamicTypeSize, type)
      }
    }
  }

  private struct LayoutPickerStyle: ViewModifier {
    let large: Bool

    @ViewBuilder func body(content: Content) -> some View {
      if large { content.pickerStyle(.menu) } else { content.pickerStyle(.segmented) }
    }
  }
}
