import SwiftUI

#if DEBUG
  #Preview("Release year — cold open, active selection") {
    ReleaseYearLoading(selection: CatalogYearRange(lower: 1990, upper: 1999)!)
      .pagePadding().themeCanvas()
  }

  #Preview("Release year — custom range and number pad") {
    NavigationStack {
      ReleaseYearEditor(selection: .all, bounds: 1700...2026, isCurrent: { true }, accept: { _ in })
    }
  }
#endif

private struct YearGrid<Content: View>: View {
  @ScaledMetric(relativeTo: .subheadline) private var column = 76.0
  @ViewBuilder let content: () -> Content

  var body: some View {
    let item = GridItem(.adaptive(minimum: min(145, column)), spacing: AppSpacing.compact)
    LazyVGrid(columns: [item], spacing: AppSpacing.compact, content: content)
  }
}

struct ReleaseYearLoading: View {
  let selection: CatalogYearRange

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.group) {
      HStack {
        Text(selection.label).font(AppType.section.monospacedDigit())
          .accessibilityIdentifier("browse-years-caption")
        Spacer()
        Skeleton().frame(width: AppSize.target * 2, height: AppSpacing.group)
      }.frame(minHeight: AppSize.sheetTarget)
      YearGrid {
        ForEach(0..<8) { _ in
          Skeleton(radius: AppRadius.panel).frame(height: AppSize.sheetTarget)
        }
      }.loadingPlaceholder("Loading release years")
        .accessibilityIdentifier("loading-release-years")
    }
  }
}

struct ReleaseYearControl: View {
  let years: CatalogYearFacet
  let selection: CatalogYearRange
  @Environment(\.selectionHapticsEnabled) private var haptics
  let isCurrent: () -> Bool
  let commit: (CatalogYearRange) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var feedback = 0
  @State private var gate = CatalogSelectionFeedback()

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
      YearGrid {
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
        YearGrid {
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
    .keyboardType(.numberPad).monospacedDigit()
    .navigationBarBackButtonHidden()
    .navigationTitle("Custom range").pageHeader()
    .pageBar(.bottom) {
      if focused != nil {
        Button { focused = nil } label: {
          PageActionLabel(title: "Hide keyboard", symbol: "keyboard.chevron.compact.down")
        }.pageIcon().accessibilityIdentifier("year-editor-keyboard")
          .frame(maxWidth: .infinity, alignment: .trailing)
          .pagePadding().padding(.vertical, AppSpacing.compact)
      }
    }
    .toolbar {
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
