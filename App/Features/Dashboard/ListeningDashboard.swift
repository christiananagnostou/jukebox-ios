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

extension LinkedDesktop {
  var listeningPeers: [ListeningDevice] {
    guard pairing != nil, case .available(let devices) = listening else { return [] }
    return devices
  }
}

struct ListeningDashboard: View {
  let store: PlayerStore
  let highlight: ListeningHighlight?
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
            Text(window.period == .week && !window.canGoForward ? "This week" : window.title).font(AppType.identity)
            Image(systemName: "chevron.down").font(AppType.secondary.weight(.semibold))
              .foregroundStyle(.secondary)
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
      case .loading: Skeleton(radius: AppRadius.feature).frame(height: AppSize.musicShelfItem * 2)
      case .failed:
        RetryNotice(message: "Listening time couldn’t load.") { retry += 1 }
      case .loaded(let phone):
        let desktop = store.desktop
        let peers = desktop?.listeningPeers ?? []
        let devices = ListeningSeries.devices(phone: phone, peers: peers, window: window)
        let overview = ListeningOverview(devices, selecting: selected, window: window)
        ListeningChart(store: store, window: window, devices: devices, overview: overview, selected: $selected)
          .onChange(of: devices.map(\.id), initial: true) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
          }
        if overview.total > 0 {
          ListeningRecap(window: window, overview: overview,
            peerOnly: selected != nil && selected != phone.id
              && desktop?.rankingSync.state.results?.devices.contains(where: { $0.deviceId == selected }) != true,
            highlight: highlight)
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

  private func load() async {
    do {
      let phone = try await store.listeningTime()
      try Task.checkCancellation()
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
