import SwiftUI

extension ListeningPeriod {
  var title: String {
    switch self {
    case .week: "Week"
    case .month: "Month"
    case .year: "Year"
    }
  }
}

extension ListeningWindow {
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
    case .week: return date.formatted(.dateTime.weekday(.narrow))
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

extension LinkedDesktop {
  var listeningPeers: [ListeningDevice] {
    pairing == nil ? [] : listening.peers ?? []
  }
}

struct ListeningDashboard: View {
  let store: PlayerStore
  let highlight: ListeningHighlight?
  let rankingsAvailable: Bool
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
    let scope: UUID?
    let lease: UUID?
  }
  @State private var retry = 0

  private var period: Binding<ListeningPeriod> {
    Binding(get: { window.period }, set: { window = ListeningWindow($0) })
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 0) {
        Menu {
          Picker("Listening period", selection: period) {
            ForEach(ListeningPeriod.allCases, id: \.self) { value in
              Text(value.title).tag(value)
            }
          }
          if window.canGoForward {
            Button("This " + window.period.title.lowercased(), systemImage: "calendar") {
              window = ListeningWindow(window.period)
            }
          }
        } label: {
          HStack(spacing: AppSpacing.compact) {
            Text(window.period == .week && !window.canGoForward ? "This week" : window.title).font(AppType.section)
            Image(systemName: "chevron.down").font(AppType.secondary.weight(.semibold))
              .foregroundStyle(AppColor.supporting)
          }.frame(minHeight: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Listening period").accessibilityValue(window.title)
        .accessibilityIdentifier("listening-period")
        Spacer()
        move(-1, enabled: window.canGoBack)
        move(1, enabled: window.canGoForward)
      }
      switch local {
      case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem + AppSize.target * 2)
      case .failed:
        RetryNotice(message: "Listening time couldn’t load.") { retry += 1 }
      case .loaded(let phone):
        let desktop = store.desktop
        let peers = desktop?.listeningPeers ?? []
        let devices = ListeningSeries.devices(phone: phone, peers: peers, window: window)
        let overview = ListeningOverview(devices, selecting: selected, window: window)
        ListeningChart(store: store, window: window, devices: devices, localID: phone.id, overview: overview,
          selected: $selected, highlight: highlight, changePeriod: changePeriod)
          .onChange(of: devices.map(\.id), initial: true) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
          }
        if overview.total > 0, !rankingsAvailable {
          ListeningTopDays(overview: overview).padding(.top, AppSpacing.group)
        }
        if window.firstAvailable > window.interval.start {
          Text("Showing the last 365 days of available history.")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
      }
    }
    .pagePadding()
    .selectionHaptic(trigger: window.interval)
    .task(id: Refresh(phase: phase, retry: retry, scope: store.browser?.scope, lease: store.mediaStorage?.lease)) {
      guard phase == .active else { return }
      var revision: UInt64?
      var day: String?
      repeat {
        window.refreshDay()
        store.desktop?.syncListening(store)
        let current = store.listeningTimeRevision
        let today = window.availableDays.upperBound
        if revision != current || day != today {
          let loaded = await load()
          revision = loaded && store.listeningTimeIsCurrent(current) ? current : nil
          day = today
        }
        do { try await Task.sleep(for: .seconds(15)) } catch { return }
      } while !Task.isCancelled
    }
  }

  private func load() async -> Bool {
    do {
      let saved = try await store.listeningTime()
      try Task.checkCancellation()
      let phone = ListeningDevice(deviceId: saved.id, name: LocalPlaybackDevice.name, kind: saved.kind, days: saved.days)
      if case .loaded(let previous) = local, phone == previous { return true }
      local = .loaded(phone)
      return true
    } catch {
      guard !Task.isCancelled else { return false }
      if case .loaded = local, store.mediaStorage != nil, !(error is CancellationError) { return false }
      local = .failed
      return false
    }
  }

  private func changePeriod(_ step: Int) {
    guard step < 0 ? window.canGoBack : window.canGoForward else { return }
    window = window.moving(step)
  }

  private func move(_ step: Int, enabled: Bool) -> some View {
    ListeningStep(step: step, unit: window.period.title.lowercased()) { changePeriod(step) }
      .disabled(!enabled)
  }
}

struct ListeningStep: View {
  let step: Int
  let unit: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: step < 0 ? "chevron.backward" : "chevron.forward")
        .font(AppType.control)
        .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
    }
    .accessibilityLabel((step < 0 ? "Previous " : "Next ") + unit)
  }
}

#if DEBUG
  #Preview("Listening — week at a glance, paired devices and artists") {
    DiscoveryPreview(showTime: true).preferredColorScheme(.dark)
  }
#endif
