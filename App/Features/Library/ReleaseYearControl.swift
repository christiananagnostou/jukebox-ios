import SwiftUI

struct ReleaseYearControl: View {
  let years: [Int]
  let selection: CatalogYearRange
  let feedbackEnabled: () -> Bool
  let isCurrent: () -> Bool
  let commit: (CatalogYearRange) -> Void
  @State private var editing: YearEndpoint?
  @State private var feedback = 0
  @State private var gate = CatalogSelectionFeedback()

  private var decades: [Int] { Set(years.map { $0 / 10 * 10 }).sorted(by: >) }

  private var caption: String {
    guard let low = selection.lower, let high = selection.upper else { return "All years" }
    if low == high { return String(low) }
    if low % 10 == 0 && high == low + 9 { return "\(low)s" }
    return "\(low)–\(high)"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(caption).font(.headline.monospacedDigit()).accessibilityIdentifier(
          "browse-years-caption")
        Spacer()
        Button("Custom range") { editing = .from }
          .frame(minHeight: 44).accessibilityIdentifier("browse-years-from")
      }
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 6)], spacing: 6) {
        option("All", selected: selection.isAll, id: "all") { accept(.all) }
        ForEach(decades, id: \.self) { start in
          option("\(start)s", selected: selectedDecade == start, id: "decade-\(start)") {
            if let range = CatalogYearRange(lower: max(1, start), upper: min(9999, start + 9)) {
              accept(range)
            }
          }
        }
      }
      if let start = selectedDecade {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], spacing: 6) {
          ForEach(years.filter { $0 / 10 * 10 == start }, id: \.self) { year in
            option(
              String(year), selected: selection.lower == year && selection.upper == year,
              id: String(year)
            ) {
              if let range = CatalogYearRange(lower: year, upper: year) { accept(range) }
            }
          }
        }.padding(.top, 6)
      }
    }
    .sensoryFeedback(.selection, trigger: feedback)
    .sheet(item: $editing) { endpoint in
      if let first = years.first, let last = years.last {
        ReleaseYearEditor(
          endpoint: endpoint, selection: selection, bounds: first...last,
          isCurrent: isCurrent, accept: accept)
      }
    }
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
      Text(title).font(.subheadline.weight(.medium).monospacedDigit())
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(
          selected ? MusicUI.tint.opacity(0.2) : MusicUI.panel, in: .rect(cornerRadius: 12)
        )
        .contentShape(.rect)
    }.buttonStyle(.plain)
      .accessibilityIdentifier("browse-years-" + id)
      .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func accept(_ range: CatalogYearRange) {
    guard isCurrent(), range != selection else { return }
    if gate.admit(enabled: feedbackEnabled, at: ProcessInfo.processInfo.systemUptime) {
      feedback += 1
    }
    commit(range)
  }
}

private enum YearEndpoint: String, Identifiable, Hashable {
  case from, to
  var id: String { rawValue }
}

private struct ReleaseYearEditor: View {
  let isCurrent: () -> Bool
  let accept: (CatalogYearRange) -> Void
  @State private var draft: CatalogYearDraft
  @FocusState private var focused: YearEndpoint?
  let endpoint: YearEndpoint
  @Environment(\.dismiss) private var dismiss
  init(
    endpoint: YearEndpoint, selection: CatalogYearRange, bounds: ClosedRange<Int>,
    isCurrent: @escaping () -> Bool,
    accept: @escaping (CatalogYearRange) -> Void
  ) {
    self.endpoint = endpoint
    self.isCurrent = isCurrent
    self.accept = accept
    _draft = State(initialValue: CatalogYearDraft(selection: selection, bounds: bounds))
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          LabeledContent("From") {
            TextField("Year", text: $draft.from).focused($focused, equals: .from)
              .multilineTextAlignment(.trailing).accessibilityLabel("From release year")
              .accessibilityIdentifier("year-editor-from")
          }
          LabeledContent("To") {
            TextField("Year", text: $draft.to).focused($focused, equals: .to)
              .multilineTextAlignment(.trailing).accessibilityLabel("To release year")
              .accessibilityIdentifier("year-editor-to")
          }
        } footer: {
          if draft.accepted == nil { Text("Enter years 1–9999, earliest first.") }
        }
      }
      .keyboardType(.numberPad).monospacedDigit()
      .navigationTitle("Release years").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItemGroup(placement: .keyboard) {
          Spacer()
          Button("Hide keyboard", systemImage: "keyboard.chevron.compact.down") { focused = nil }
            .accessibilityIdentifier("year-editor-keyboard")
        }
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }.accessibilityIdentifier("year-editor-cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            guard isCurrent(), let value = draft.accepted else { return }
            accept(value)
            dismiss()
          }.disabled(draft.accepted == nil).accessibilityIdentifier("year-editor-done")
        }
      }
    }
    .onAppear { focused = endpoint }
    .onChange(of: isCurrent()) { _, current in if !current { dismiss() } }
    .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }
}
