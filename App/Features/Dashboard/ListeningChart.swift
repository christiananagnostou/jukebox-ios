import Charts
import SwiftUI

func listeningDuration(_ ms: Int, width: Duration.UnitsFormatStyle.UnitWidth = .narrow) -> String {
  let value = Duration.milliseconds(ms)
  if ms < 60_000 {
    return value.formatted(.units(allowed: [.seconds], width: width, fractionalPart: .hide(rounded: .up)))
  }
  return value.formatted(.units(allowed: [.hours, .minutes], width: width, maximumUnitCount: 2))
}

struct ListeningChart: View {
  let store: PlayerStore
  let window: ListeningWindow
  let devices: [ListeningSeries]
  let localID: String
  let overview: ListeningOverview
  @Binding var selected: String?
  let highlight: ListeningHighlight?
  let changePeriod: (Int) -> Void
  @State private var focus: Int?
  @State private var showingSources = false
  @Environment(\.dynamicTypeSize) private var type
  @Environment(\.layoutDirection) private var direction
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

  private var bucket: Int? { focus.flatMap { window.elapsed.contains($0) ? $0 : nil } }

  private func emphasized(_ index: Int) -> Bool {
    bucket == nil || index == bucket
  }

  private func name(_ row: ListeningSeries) -> String {
    let name = row.device.name
    return devices.contains { $0.id != row.id && $0.device.name == name }
      ? "\(name) · \(row.id.suffix(4))" : name
  }

  private func color(_ row: ListeningSeries) -> Color {
    row.device.kind == .desktop ? AppColor.desktopTime : AppColor.phoneTime
  }

  private var scope: String {
    overview.visible.count == 1 ? name(overview.visible[0]) : "All devices"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      headline
      chart.id(window.interval)
        .overlay {
          if overview.peak == nil {
            Text("No listening time recorded for this \(window.period.title.lowercased()).")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
              .multilineTextAlignment(.center).allowsHitTesting(false)
          }
        }
      if let bucket { readout(bucket) }
      let layout = type.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
        : AnyLayout(HStackLayout(spacing: AppSpacing.group))
      layout {
        legend.frame(maxWidth: .infinity, alignment: .leading)
        if overview.total > 0 {
          ListeningRecap(window: window, overview: overview, highlight: highlight, focus: $focus)
        }
      }
      Divider()
      if bucket != nil, highlight != nil {
        Text("Rankings for " + window.title)
          .font(AppType.notice).foregroundStyle(AppColor.supporting).padding(.top, AppSpacing.group)
      }
    }
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Listening sources", systemImage: "macbook.and.iphone") { showingSources = true }
          .labelStyle(.iconOnly).accessibilityIdentifier("listening-sources")
      }
    }
    .sheet(isPresented: $showingSources) { sources }
    .onChange(of: window) { focus = nil }
    .selectionHaptic(trigger: focus)
    .selectionHaptic(trigger: selected)
  }

  private var headline: some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    let amount = bucket.map { overview.bins[$0] } ?? overview.total
    return layout {
      Text(listeningDuration(amount))
        .font(.largeTitle.weight(.semibold)).changingCount(amount)
        .lineLimit(1).minimumScaleFactor(0.65)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("listening-total")
      Button {
        if bucket != nil { focus = nil } else { showingSources = true }
      } label: {
        HStack(spacing: AppSpacing.detail) {
          Text(bucket == nil ? scope : "Overview").lineLimit(2)
          if bucket != nil { Image(systemName: AppSymbol.close).accessibilityHidden(true) }
        }.font(AppType.notice).foregroundStyle(AppColor.supporting)
          .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .trailing).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(bucket == nil ? "Listening source" : "Overview")
      .accessibilityValue(bucket == nil ? scope : "")
      .accessibilityHint(bucket == nil ? "Choose a listening source" : "Show the whole period")
      .accessibilityIdentifier(bucket == nil ? "listening-scope" : "listening-overview")
    }.padding(.bottom, AppSpacing.compact)
  }

  private func readout(_ index: Int) -> some View {
    HStack(spacing: 0) {
      step(-1, from: index)
      Text(dateLabel(index)).font(AppType.control)
        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        .accessibilityLabel("\(dateLabel(index)), \(listeningDuration(overview.bins[index], width: .wide))")
        .accessibilityIdentifier("listening-bucket")
      step(1, from: index)
    }
  }

  private func dateLabel(_ index: Int) -> String {
    if window.period == .year { return window.detail(index) }
    return window.buckets[index].formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
  }

  private func step(_ offset: Int, from index: Int) -> some View {
    let next = index + offset
    let enabled = window.elapsed.contains(next)
    return ListeningStep(step: offset, unit: window.period == .year ? "month" : "day") {
      guard window.elapsed.contains(next) else { return }
      focus = next
    }
    .disabled(!enabled)
    .accessibilityValue(enabled ? "\(dateLabel(next)), \(listeningDuration(overview.bins[next], width: .wide))" : "")
    .accessibilityIdentifier(offset < 0 ? "listening-previous-bucket" : "listening-next-bucket")
  }

  private func symbol(_ row: ListeningSeries) -> String {
    if row.id == localID { return LocalPlaybackDevice.symbol }
    return row.device.kind == .desktop ? "desktopcomputer" : "iphone"
  }

  @ViewBuilder private var legend: some View {
    if devices.count > 2 || type.isAccessibilitySize {
      Button("Listening sources") { showingSources = true }
        .font(AppType.notice).frame(minHeight: AppSize.target)
    } else {
      HStack(spacing: AppSpacing.group) {
        ForEach(devices.reversed()) { row in
          let active = selected == row.id
          Button {
            if devices.count == 1 { showingSources = true }
            else { selected = active ? nil : row.id }
          } label: {
            HStack(spacing: AppSpacing.detail) {
              if differentiate {
                Image(systemName: symbol(row)).foregroundStyle(color(row))
              } else {
                Circle().fill(color(row)).frame(width: AppSpacing.compact, height: AppSpacing.compact)
              }
              Text(row.id == localID ? LocalPlaybackDevice.model : name(row)).lineLimit(1)
              if active { Image(systemName: "checkmark") }
            }.font(AppType.secondary).foregroundStyle(active ? AppColor.foreground : AppColor.supporting)
              .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(name(row))
          .accessibilityValue(listeningDuration(bucket.map { row.bins[$0] } ?? row.total, width: .wide))
          .accessibilityHint(devices.count == 1 ? "Listening sources" : active ? "Show all devices" : "Show only this device")
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
    }
  }

  private var sources: some View {
    MusicInformationSheet(title: "Listening sources", closeID: "listening-sources-close", sizing: .fitted) {
      let total = devices.reduce(0) { sum, row in sum + (bucket.map { row.bins[$0] } ?? row.total) }
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text(bucket.map(dateLabel) ?? window.title).font(AppType.notice).foregroundStyle(AppColor.supporting)
        if devices.count > 1 {
          source(nil, total: total)
        }
        ForEach(devices.reversed()) { row in source(row, total: total) }
      }
      if let desktop = store.desktop {
        Divider()
        ListeningSyncControl(store: store, desktop: desktop)
      }
    }
  }

  private func source(_ row: ListeningSeries?, total: Int) -> some View {
    let active = devices.count == 1 || selected == row?.id
    let amount = row.map { device in bucket.map { device.bins[$0] } ?? device.total } ?? total
    return Button {
      selected = devices.count == 1 ? nil : row?.id
      showingSources = false
    } label: {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: row.map(symbol) ?? "rectangle.on.rectangle")
          .foregroundStyle(row.map(color) ?? AppColor.foreground)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(row.map(name) ?? "All devices").font(AppType.section)
          let share = total > 0 && row != nil && devices.count > 1
            ? " · " + (Double(amount) / Double(total)).formatted(.percent.precision(.fractionLength(0))) : ""
          Text(listeningDuration(amount) + share).font(AppType.notice).foregroundStyle(AppColor.supporting)
        }.frame(maxWidth: .infinity, alignment: .leading)
        if active { Image(systemName: "checkmark") }
      }.frame(minHeight: AppSize.sheetTarget).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
  }

  private func showsTick(_ index: Int) -> Bool {
    switch window.period {
    case .month: index.isMultiple(of: type.isAccessibilitySize ? 10 : 5)
    case .week, .year: !type.isAccessibilitySize || index.isMultiple(of: 2)
    }
  }

  @ViewBuilder
  private func deviceSymbols(in proxy: ChartProxy) -> some View {
    if overview.visible.count > 1, let frame = proxy.plotFrame,
      proxy.plotSize.width / CGFloat(window.buckets.count) >= 32 {
      GeometryReader { geometry in
        let plot = geometry[frame]
        ForEach(window.elapsed, id: \.self) { index in
          if bucket == index || differentiate, let x = proxy.position(forX: String(index)) {
            let center = plot.minX + x
            let horizontal = direction == .rightToLeft ? geometry.size.width - center : center
            ForEach(overview.visible.indices, id: \.self) { i in
              let row = overview.visible[i]
              let base = overview.visible.prefix(i).reduce(0) { $0 + $1.bins[index] }
              if let bottom = proxy.position(forY: base), let top = proxy.position(forY: base + row.bins[index]),
                abs(bottom - top) >= 22 {
                Image(systemName: symbol(row)).resizable().scaledToFit()
                  .frame(width: AppSize.chartGlyph.width, height: AppSize.chartGlyph.height)
                  .foregroundStyle(emphasized(index) ? AppColor.canvas : AppColor.foreground)
                  .position(x: horizontal, y: plot.minY + (top + bottom) / 2)
              }
            }
          }
        }
      }.allowsHitTesting(false).accessibilityHidden(true)
    }
  }

  private var chart: some View {
    Chart {
      ForEach(overview.visible) { row in
        ForEach(row.bins.indices, id: \.self) { index in
          BarMark(x: .value("Date", String(index)), y: .value("Time", row.bins[index]))
            .cornerRadius(AppRadius.thumbnail)
            .foregroundStyle(color(row)).opacity(emphasized(index) ? 1 : 0.32)
            .accessibilityLabel("\(dateLabel(index)), \(name(row))")
            .accessibilityValue(listeningDuration(row.bins[index], width: .wide))
            .accessibilityHidden(!window.elapsed.contains(index))
        }
      }
    }
    .chartYScale(domain: 0...overview.scale)
    .chartYAxis {
      AxisMarks(values: [0, overview.scale / 2, overview.scale]) { _ in
        AxisGridLine().foregroundStyle(AppColor.border)
      }
    }
    .chartXAxis {
      AxisMarks { value in
        if let key = value.as(String.self), let index = Int(key),
          window.buckets.indices.contains(index), showsTick(index) {
          AxisValueLabel { Text(window.tick(index)).font(AppType.secondary).foregroundStyle(AppColor.supporting) }
        }
      }
    }
    .chartOverlay { proxy in
      deviceSymbols(in: proxy)
      GeometryReader { geometry in
        if let frame = proxy.plotFrame {
          let plot = geometry[frame]
          Rectangle().fill(.clear).contentShape(.rect)
            .onTapGesture { point in
              if let index = bucketIndex(at: point.x, plot: plot, proxy: proxy) {
                focus = bucket == index ? nil : index
              }
            }
            .simultaneousGesture(
              DragGesture(minimumDistance: AppSpacing.block)
                .onChanged { value in
                  guard bucket != nil, abs(value.translation.width) > abs(value.translation.height),
                    let next = bucketIndex(at: value.location.x, plot: plot, proxy: proxy), next != bucket else { return }
                  focus = next
                }
                .onEnded { value in
                  let delta = value.translation
                  guard bucket == nil, abs(delta.width) > max(AppSize.target, abs(delta.height) * 2) else { return }
                  changePeriod((delta.width < 0) == (direction == .leftToRight) ? 1 : -1)
                })
            .accessibilityHidden(true)
        }
      }
    }
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(height: AppSize.chartHeight + (type.isAccessibilitySize ? AppSize.badge : 0))
    .accessibilityLabel("Listening time by \(window.period == .year ? "month" : "day")")
    .accessibilityIdentifier("listening-chart")
    .accessibilityHint("Tap a bar to inspect it. Swipe to change periods, or drag while inspecting to compare dates.")
    .accessibilityScrollAction { edge in
      if edge == .leading { changePeriod(-1) }
      if edge == .trailing { changePeriod(1) }
    }
  }

  private func bucketIndex(at x: CGFloat, plot: CGRect, proxy: ChartProxy) -> Int? {
    let position = direction == .rightToLeft ? plot.maxX - x : x - plot.minX
    guard let key = proxy.value(atX: position, as: String.self), let index = Int(key),
      window.elapsed.contains(index) else { return nil }
    return index
  }
}

#if DEBUG
  #Preview("Listening — Gruvbox Tuesday across two devices") {
    ListeningDayPreview()
      .environment(\.appTheme, ThemeChoice(preset: .gruvbox))
      .preferredColorScheme(.dark)
  }
  #Preview("Listening — compare Tuesday across devices") {
    ListeningDayPreview()
  }
  #Preview("Listening — Tuesday at large type and RTL") {
    ListeningDayPreview().environment(\.dynamicTypeSize, .accessibility1)
      .environment(\.layoutDirection, .rightToLeft)
  }

  struct ListeningDayPreview: View {
    @State private var selected: String?
    @State private var store = PlayerStore(
      storage: LibraryStorage(), vault: MemoryVault(),
      driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview")
    private let window = ListeningWindow(.week, offset: -1, now: ListeningDay.parse("2026-12-16")!)

    private func device(_ name: String, kind: ListeningDevice.Kind, minutes: [Int]) -> ListeningSeries {
      let days = zip(window.buckets, minutes).map { date, value in
        ListeningDay(date: ListeningDay.key(date), listenedMs: value * 60_000)
      }
      return window.series(ListeningDevice(deviceId: name, name: name, kind: kind, days: days))
    }

    var body: some View {
      let rows = [
        device("Studio", kind: .desktop, minutes: [30, 42, 16, 0, 23, 26, 38]),
        device(LocalPlaybackDevice.name, kind: .phone, minutes: [15, 26, 17, 0, 12, 9, 10]),
      ]
      ScrollView {
        ListeningChart(store: store, window: window, devices: rows, localID: LocalPlaybackDevice.name,
          overview: ListeningOverview(rows, selecting: selected, window: window), selected: $selected,
          highlight: nil, changePeriod: { _ in })
          .previewingTuesday().pagePadding()
      }.themeCanvas()
    }
  }

  extension ListeningChart {
    fileprivate func previewingTuesday() -> Self {
      var preview = self
      preview._focus = State(initialValue: 1)
      return preview
    }
  }
#endif
