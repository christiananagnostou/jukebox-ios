import SwiftUI

struct ReleaseYearControl: View {
  let years: CatalogYearFacet
  let selection: CatalogYearRange
  @Environment(\.selectionHapticsEnabled) private var haptics
  let isCurrent: () -> Bool
  let commit: (CatalogYearRange) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @ScaledMetric(relativeTo: .subheadline) private var column = 76.0
  @State private var feedback = 0
  @State private var gate = CatalogSelectionFeedback()

  private var columns: [GridItem] {
    [GridItem(.adaptive(minimum: min(145, column)), spacing: AppSpacing.compact)]
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.group) {
      HStack {
        Text(selection.label).font(AppType.section.monospacedDigit()).textSwap(selection)
          .accessibilityIdentifier("browse-years-caption")
        Spacer()
        if let bounds = years.bounds {
          NavigationLink {
            ReleaseYearEditor(
              selection: selection, bounds: bounds, isCurrent: isCurrent, accept: accept)
          } label: {
            HStack(spacing: AppSpacing.detail) {
              Text("Custom range")
              Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).accessibilityHidden(true)
            }.font(AppType.control).frame(minHeight: AppSize.sheetTarget)
          }.accessibilityIdentifier("browse-years-from")
        }
      }
      LazyVGrid(columns: columns, spacing: AppSpacing.compact) {
        option("All", selected: selection.isAll, id: "all") { accept(.all) }
        ForEach(years.decades.reversed(), id: \.self) { decade in
          let start = decade.lowerBound / 10 * 10
          option("\(start)s", selected: selectedDecade == start, id: "decade-\(start)") {
            if let range = CatalogYearRange(lower: decade.lowerBound, upper: decade.upperBound) {
              accept(range)
            }
          }
        }
      }
      if let start = selectedDecade {
        Text("Year").font(AppType.control).foregroundStyle(AppColor.supporting).padding(.top, AppSpacing.compact)
        LazyVGrid(columns: columns, spacing: AppSpacing.compact) {
          ForEach(years.values.filter { $0 / 10 * 10 == start }, id: \.self) { year in
            option(
              String(year), selected: selection.lower == year && selection.upper == year,
              id: String(year)
            ) {
              if let range = CatalogYearRange(lower: year, upper: year) { accept(range) }
            }
          }
        }
      }
    }
    .animation(reduced ? nil : AppMotion.selection, value: selection)
    .selectionHaptic(trigger: feedback)
  }

  private var selectedDecade: Int? {
    guard let low = selection.lower, let high = selection.upper, low / 10 == high / 10 else {
      return nil
    }
    return low / 10 * 10
  }

  private func option(_ title: String, selected: Bool, id: String, action: @escaping () -> Void)
    -> some View
  {
    Button(action: action) {
      Text(title).font(AppType.control.monospacedDigit())
        .frame(maxWidth: .infinity, minHeight: AppSize.sheetTarget)
        .foregroundStyle(selected ? AppColor.onTint : AppColor.tint)
        .background(selected ? AppColor.tint : AppColor.quiet, in: .rect(cornerRadius: AppRadius.panel))
    }.buttonStyle(SelectionButtonStyle())
      .accessibilityIdentifier("browse-years-" + id)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func accept(_ range: CatalogYearRange) {
    guard isCurrent(), range != selection else { return }
    if gate.admit(enabled: { haptics }, at: ProcessInfo.processInfo.systemUptime) {
      feedback += 1
    }
    commit(range)
  }
}

private enum YearEndpoint: Hashable { case from, to }

private struct ReleaseYearEditor: View {
  let isCurrent: () -> Bool
  let accept: (CatalogYearRange) -> Void
  @State private var draft: CatalogYearDraft
  @FocusState private var focused: YearEndpoint?
  @Environment(\.dismiss) private var dismiss
  init(
    selection: CatalogYearRange, bounds: ClosedRange<Int>,
    isCurrent: @escaping () -> Bool,
    accept: @escaping (CatalogYearRange) -> Void
  ) {
    self.isCurrent = isCurrent
    self.accept = accept
    _draft = State(initialValue: CatalogYearDraft(selection: selection, bounds: bounds))
  }
  var body: some View {
    Form {
      Section {
        LabeledContent("From") {
          TextField("Year", text: $draft.from).font(AppType.body).focused($focused, equals: .from)
            .multilineTextAlignment(.trailing).accessibilityLabel("From release year")
            .accessibilityIdentifier("year-editor-from")
        }
        LabeledContent("To") {
          TextField("Year", text: $draft.to).font(AppType.body).focused($focused, equals: .to)
            .multilineTextAlignment(.trailing).accessibilityLabel("To release year")
            .accessibilityIdentifier("year-editor-to")
        }
      } footer: {
        if draft.accepted == nil { Text("Enter years 1–9999, earliest first.") }
      }.themeRow()
    }
    .themeListCanvas()
    .drawerContent()
    .keyboardType(.numberPad).monospacedDigit()
    .navigationBarBackButtonHidden()
    .navigationTitle("Custom range").pageHeader()
    .toolbar {
      ToolbarItemGroup(placement: .keyboard) {
        Spacer()
        Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { focused = nil }
          .labelStyle(.iconOnly).accessibilityIdentifier("year-editor-keyboard")
      }
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", systemImage: AppSymbol.close) { dismiss() }
          .labelStyle(.iconOnly).accessibilityIdentifier("year-editor-cancel")
      }
      ToolbarItem(placement: .confirmationAction) {
        Button("Done", systemImage: "checkmark") {
          guard isCurrent(), let value = draft.accepted else { return }
          accept(value)
          dismiss()
        }.labelStyle(.iconOnly).disabled(draft.accepted == nil).accessibilityIdentifier("year-editor-done")
      }
    }
    .onAppear { focused = .from }
    .onChange(of: isCurrent()) { _, current in if !current { dismiss() } }
  }
}
