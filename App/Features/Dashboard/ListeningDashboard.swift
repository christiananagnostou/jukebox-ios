import Charts
import SwiftUI

private extension ListeningPeriod {
  var title: String {
    switch self {
    case .week: "Week"
    case .month: "Month"
    case .year: "Year"
    }
  }
}

private extension ListeningWindow {
  var title: String {
    switch period {
    case .week:
      (interval.start..<interval.end.addingTimeInterval(-1)).formatted(.interval.month(.abbreviated).day())
    case .month: interval.start.formatted(.dateTime.month(.wide).year())
    case .year: interval.start.formatted(.dateTime.year())
    }
  }

  func tick(_ index: Int) -> String {
    let date = buckets[index]
    switch period {
    case .week: return date.formatted(.dateTime.weekday(.abbreviated))
    case .month: return date.formatted(.dateTime.day())
    case .year: return date.formatted(.dateTime.month(.narrow))
    }
  }

  func detail(_ index: Int) -> String {
    let date = buckets[index]
    return period == .year
      ? date.formatted(.dateTime.month(.wide))
      : date.formatted(.dateTime.month(.abbreviated).day())
  }
}

struct ListeningDashboard: View {
  let store: PlayerStore
  @Binding var window: ListeningWindow
  @Binding var selected: String?
  @Environment(\.scenePhase) private var phase
  private enum Local {
    case loading, loaded(ListeningDevice), failed
  }
  @State private var local = Local.loading
  private struct Refresh: Equatable {
    let phase: ScenePhase
    let retry: Int
  }
  @State private var retry = 0

  private var period: Binding<ListeningPeriod> {
    Binding(get: { window.period }, set: { window = ListeningWindow($0) })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.group) {
      Picker("Listening period", selection: period) {
        ForEach(ListeningPeriod.allCases, id: \.self) { value in
          Text(value.title).tag(value)
        }
      }.pickerStyle(.segmented)
      HStack(spacing: 0) {
        Text(window.title).font(AppType.section)
        Spacer()
        move(-1, enabled: window.canGoBack)
        move(1, enabled: window.canGoForward)
      }
      switch local {
      case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem * 2)
      case .failed:
        RetryNotice(message: "Listening time couldn’t load.") { retry += 1 }
      case .loaded(let phone):
        let desktop = store.desktop
        let peers = peers(desktop)
        let devices = ListeningSeries.devices(phone: phone, peers: peers, window: window)
        ListeningChart(window: window, devices: devices, selected: $selected)
          .onChange(of: devices.map(\.id), initial: true) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
          }
        if desktop?.pairing != nil && peers.isEmpty {
          Text(desktop?.feed == .offline || desktop?.listening == .unavailable
            ? "Showing this iPhone only. Open Jukebox on your paired computer to sync."
            : "Showing this iPhone while devices sync.")
            .font(AppType.notice).foregroundStyle(.secondary)
        }
        if window.firstAvailable > window.interval.start {
          Text("Showing the last 365 days of available history.")
            .font(AppType.notice).foregroundStyle(.secondary)
        }
      }
    }
    .pagePadding()
    .task(id: Refresh(phase: phase, retry: retry)) {
      guard phase == .active else { return }
      repeat {
        window.refreshDay()
        store.desktop?.syncListening(store)
        await load()
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
      } while !Task.isCancelled
    }
  }

  private func peers(_ desktop: LinkedDesktop?) -> [ListeningDevice] {
    guard let desktop, desktop.pairing != nil, case .available(let devices) = desktop.listening else { return [] }
    return devices
  }

  private func load() async {
    do {
      let phone = try await store.listeningTime()
      if case .loaded(let previous) = local, phone == previous { return }
      local = .loaded(phone)
    } catch {
      if !Task.isCancelled { local = .failed }
    }
  }

  private func move(_ step: Int, enabled: Bool) -> some View {
    Button {
      window = window.moving(step)
    } label: {
      Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward")
        .font(AppType.control)
        .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
    }
    .accessibilityLabel((step < 0 ? "Previous " : "Next ") + window.period.title.lowercased())
    .disabled(!enabled)
  }
}

private struct ListeningChart: View {
  let window: ListeningWindow
  let devices: [ListeningSeries]
  @Binding var selected: String?
  @State private var focus: String?
  @Environment(\.dynamicTypeSize) private var type

  private var visible: [ListeningSeries] {
    if let selected, let device = devices.first(where: { $0.id == selected }) { return [device] }
    return devices
  }

  private var bucket: Int? {
    guard let focus, let index = Int(focus), window.buckets.indices.contains(index) else { return nil }
    return index
  }

  private func time(_ ms: Int) -> String {
    let value = Duration.milliseconds(ms)
    let units: Set<Duration.UnitsFormatStyle.Unit> = ms >= 3_600_000 ? [.hours, .minutes] : [.minutes, .seconds]
    return value.formatted(.units(allowed: units, width: .narrow, maximumUnitCount: 2))
  }

  private func amount(_ row: ListeningSeries) -> Int { bucket.map { row.bins[$0] } ?? row.total }

  private func name(_ row: ListeningSeries) -> String {
    let name = row.device.name
    return devices.contains { $0.id != row.id && $0.device.name == name }
      ? "\(name) · \(row.id.suffix(4))" : name
  }

  private func color(_ row: ListeningSeries) -> Color {
    row.device.kind == .desktop ? AppColor.desktopTime : AppColor.phoneTime
  }

  var body: some View {
    let total = visible.reduce(0) { $0 + amount($1) }
    let previous = visible.reduce(0) { $0 + $1.previous }
    let label = visible.count == 1 ? name(visible[0]) : "All devices"
    let totals = window.buckets.indices.map { i in visible.reduce(0) { $0 + $1.bins[i] } }
    let peak = totals.max() ?? 0
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(bucket.map(window.detail) ?? "Jellyfin listening time").font(AppType.control)
        .foregroundStyle(.secondary)
      Text(time(total)).font(.largeTitle.bold()).monospacedDigit()
        .accessibilityLabel("\(label), \(time(total))")
      if bucket == nil, previous > 0 {
        let delta = (Double(total) / Double(previous) - 1)
          .formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
        Text("\(delta) vs last \(window.period.title.lowercased())\(window.canGoForward ? "" : " to date")")
          .font(AppType.notice).foregroundStyle(.secondary)
      } else if bucket == nil, peak > 0, let index = totals.firstIndex(of: peak) {
        Text("Peak \(window.detail(index)) · \(time(peak))").font(AppType.notice).foregroundStyle(.secondary)
      } else {
        Text(peak > 0 ? label : "No listening time recorded for this \(window.period.title.lowercased()).")
          .font(AppType.notice).foregroundStyle(.secondary)
      }
    }.onChange(of: window) { focus = nil }
    if devices.count > 1 {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: AppSpacing.section) { choices }.fixedSize(horizontal: true, vertical: false)
        VStack(spacing: AppSpacing.detail) { choices }
      }
    }
    if peak > 0 { chart(peak: peak).id(window.interval) }
  }

  @ViewBuilder private var choices: some View {
    choice(nil, title: "All devices", time: devices.reduce(0) { $0 + amount($1) })
    ForEach(devices) { row in choice(row, title: name(row), time: amount(row)) }
  }

  private func choice(_ row: ListeningSeries?, title: String, time ms: Int) -> some View {
    let active = selected == row?.id
    return Button {
      selected = row?.id
    } label: {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        HStack(spacing: AppSpacing.detail) {
          if let row {
            Image(systemName: row.device.kind == .desktop ? "desktopcomputer" : "iphone")
              .foregroundStyle(color(row))
          }
          Text(title).fixedSize(horizontal: false, vertical: true)
        }.font(AppType.control)
        Text(time(ms)).font(AppType.notice).monospacedDigit().foregroundStyle(.secondary)
      }
      .padding(.vertical, AppSpacing.compact)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target, alignment: .leading)
      .overlay(alignment: .bottom) { Capsule().frame(height: 2).opacity(active ? 1 : 0) }
      .contentShape(.rect)
    }.buttonStyle(.plain)
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityLabel(title).accessibilityValue(time(ms))
      .accessibilityAddTraits(active ? .isSelected : [])
  }

  private func showsTick(_ index: Int) -> Bool {
    switch window.period {
    case .month: index.isMultiple(of: type.isAccessibilitySize ? 10 : 5)
    case .week, .year: !type.isAccessibilitySize || index.isMultiple(of: 2)
    }
  }

  private func chart(peak: Int) -> some View {
    Chart {
      ForEach(visible) { row in
        ForEach(row.bins.indices, id: \.self) { index in
          BarMark(x: .value("Date", String(index)), y: .value("Time", row.bins[index]))
            .foregroundStyle(color(row)).opacity(bucket == nil || index == bucket ? 1 : 0.4)
            .accessibilityLabel("\(window.detail(index)), \(name(row))")
            .accessibilityValue(time(row.bins[index]))
        }
      }
    }
    .chartYScale(domain: 0...peak)
    .chartYAxis(.hidden)
    .chartXAxis {
      AxisMarks { value in
        if let key = value.as(String.self), let index = Int(key),
          window.buckets.indices.contains(index), showsTick(index) {
          AxisValueLabel { Text(window.tick(index)).font(AppType.support) }
        }
      }
    }
    .chartXSelection(value: $focus)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .frame(height: type.isAccessibilitySize ? 192 : AppSize.musicShelfItem)
    .accessibilityLabel("Listening time by \(window.period == .year ? "month" : "day")")
  }
}
