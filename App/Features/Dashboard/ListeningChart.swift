import Charts
import SwiftUI

func listeningDuration(_ ms: Int) -> String {
  let value = Duration.milliseconds(ms)
  if ms < 60_000 {
    return value.formatted(.units(allowed: [.seconds], width: .narrow, fractionalPart: .hide(rounded: .up)))
  }
  return value.formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: 2))
}

struct ListeningChart: View {
  let store: PlayerStore
  let window: ListeningWindow
  let devices: [ListeningSeries]
  let overview: ListeningOverview
  @Binding var selected: String?
  @State private var focus: Int?
  @Environment(\.dynamicTypeSize) private var type
  @ScaledMetric(relativeTo: .largeTitle) private var headline = 46.0

  private var bucket: Int? { focus.flatMap { window.elapsed.contains($0) ? $0 : nil } }

  private func name(_ row: ListeningSeries) -> String {
    let name = row.device.name
    return devices.contains { $0.id != row.id && $0.device.name == name }
      ? "\(name) · \(row.id.suffix(4))" : name
  }

  private func color(_ row: ListeningSeries) -> Color {
    row.device.kind == .desktop ? AppColor.desktopTime : AppColor.phoneTime
  }

  var body: some View {
    let visible = overview.visible
    let label = visible.count == 1 ? name(visible[0]) : "All devices"
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      VStack(alignment: .leading, spacing: 0) {
        Text("Jellyfin · " + label).font(AppType.control).foregroundStyle(.secondary)
        let layout = type.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
          : AnyLayout(HStackLayout(alignment: .lastTextBaseline, spacing: AppSpacing.compact))
        layout {
          Text(listeningDuration(overview.total))
            .font(.system(size: headline, weight: .bold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("listening-total")
          if let desktop = store.desktop, desktop.pairing != nil {
            ListeningSyncControl(store: store, desktop: desktop)
          }
        }
        if overview.previous > 0 {
          let delta = (Double(overview.total) / Double(overview.previous) - 1)
            .formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
          Text("\(delta) vs last \(window.period.title.lowercased())\(window.canGoForward ? "" : " to date")")
            .font(AppType.notice).foregroundStyle(.secondary)
        }
      }
      if let peak = overview.peak {
        chart.id(window.interval)
        readout(peak: peak)
      } else {
        Text("No listening time recorded for this \(window.period.title.lowercased()).")
          .font(AppType.primary).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
      }
      if devices.count > 1 {
        let columns = [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 280 : 142), spacing: AppSpacing.group)]
        LazyVGrid(columns: columns, spacing: AppSpacing.group) {
          ForEach(devices) { row in deviceCard(row) }
        }
      }
    }
    .onChange(of: window) { focus = nil }
    .onChange(of: selected) { focus = nil }
    .selectionHaptic(trigger: focus)
    .selectionHaptic(trigger: selected)
  }

  private func readout(peak: Int) -> some View {
    let layout = type.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
      : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
    return layout {
      Group {
        if let bucket {
          Text("\(window.detail(bucket)) · \(listeningDuration(overview.bins[bucket]))")
            .accessibilityIdentifier("listening-bucket")
        } else {
          Text("Avg. \(listeningDuration(overview.average)) / \(window.period == .year ? "month" : "day")")
            .foregroundStyle(.secondary)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      Button {
        focus = bucket == nil ? peak : nil
      } label: {
        HStack(spacing: AppSpacing.detail) {
          if bucket != nil {
            Text("Overview")
            Image(systemName: "xmark.circle.fill")
          } else {
            Text("Peak  \(window.detail(peak)) · \(listeningDuration(overview.bins[peak]))")
            Image(systemName: "chevron.forward").font(AppType.support)
          }
        }.frame(minHeight: AppSize.target).contentShape(.rect)
      }
      .accessibilityIdentifier(bucket == nil ? "listening-peak" : "listening-overview")
      .buttonStyle(.plain)
    }.font(AppType.notice.weight(.medium)).monospacedDigit()
  }

  private func deviceCard(_ row: ListeningSeries) -> some View {
    let active = selected == row.id
    let amount = bucket.map { row.bins[$0] } ?? row.total
    let sum = devices.reduce(0) { sum, next in sum + (bucket.map { next.bins[$0] } ?? next.total) }
    let share = sum > 0 ? (Double(amount) / Double(sum)).formatted(.percent.precision(.fractionLength(0))) : "—"
    return Button {
      selected = active ? nil : row.id
    } label: {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        HStack(spacing: AppSpacing.detail) {
          Image(systemName: row.device.kind == .desktop ? "desktopcomputer" : "iphone")
            .foregroundStyle(color(row))
          Text(name(row)).lineLimit(2)
          Spacer(minLength: 0)
          if active { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
        }.font(AppType.control)
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .firstTextBaseline, spacing: AppSpacing.detail) {
            Text(listeningDuration(amount)).font(AppType.identity).fixedSize()
            Spacer(minLength: 0)
            Text(share).font(AppType.secondary).foregroundStyle(.secondary).fixedSize()
          }
          VStack(alignment: .leading, spacing: 0) {
            Text(listeningDuration(amount)).font(AppType.identity)
            Text(share).font(AppType.secondary).foregroundStyle(.secondary)
          }
        }.monospacedDigit()
      }.padding(AppSpacing.group)
        .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
        .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
        .overlay {
          RoundedRectangle(cornerRadius: AppRadius.panel).strokeBorder(color(row), lineWidth: active ? 1.5 : 0)
        }.contentShape(.rect)
    }.buttonStyle(.plain)
      .accessibilityLabel(name(row))
      .accessibilityValue("\(listeningDuration(amount)), \(share)")
      .accessibilityHint(active ? "Show all devices" : "Show only this device")
      .accessibilityAddTraits(active ? .isSelected : [])
  }

  private func showsTick(_ index: Int) -> Bool {
    switch window.period {
    case .month: index.isMultiple(of: type.isAccessibilitySize ? 10 : 5)
    case .week, .year: !type.isAccessibilitySize || index.isMultiple(of: 2)
    }
  }

  private var chart: some View {
    Chart {
      ForEach(overview.visible) { row in
        ForEach(row.bins.indices, id: \.self) { index in
          BarMark(x: .value("Date", String(index)), y: .value("Time", row.bins[index]))
            .foregroundStyle(color(row)).opacity(bucket == nil || index == bucket ? 1 : 0.32)
            .accessibilityLabel("\(window.detail(index)), \(name(row))")
            .accessibilityValue(listeningDuration(row.bins[index]))
        }
      }
    }
    .chartYScale(domain: 0...overview.scale)
    .chartYAxis {
      AxisMarks(values: [0, overview.scale / 2, overview.scale]) { value in
        AxisGridLine().foregroundStyle(AppColor.border)
        if let ms = value.as(Int.self) {
          AxisValueLabel {
            Text(ms == 0 ? "0" : listeningDuration(ms)).font(AppType.secondary)
          }
        }
      }
    }
    .chartXAxis {
      AxisMarks { value in
        if let key = value.as(String.self), let index = Int(key),
          window.buckets.indices.contains(index), showsTick(index) {
          AxisValueLabel { Text(window.tick(index)).font(AppType.secondary) }
        }
      }
    }
    .chartXSelection(value: Binding<String?>(
      get: { bucket.map(String.init) },
      set: { value in
        if let value, let i = Int(value), window.elapsed.contains(i), i != focus { focus = i }
      }))
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(height: type.isAccessibilitySize ? 198 : 174)
    .accessibilityLabel("Listening time by \(window.period == .year ? "month" : "day")")
    .accessibilityIdentifier("listening-chart")
  }
}
