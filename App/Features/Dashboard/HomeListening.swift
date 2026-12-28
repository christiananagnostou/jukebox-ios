import SwiftUI

struct HomeListening: View {
  let store: PlayerStore
  let ready: Bool
  let open: () -> Void
  @Environment(\.scenePhase) private var phase
  @State private var phone: ListeningDevice?
  @State private var week = ListeningWindow(.week)
  @State private var revision: UInt64?

  var body: some View {
    let devices = phone.map {
      ListeningSeries.devices(phone: $0, peers: store.desktop?.listeningPeers ?? [], window: week)
    } ?? []
    Button(action: open) {
      HomeListeningLabel(devices: devices)
    }
    .buttonStyle(.plain)
    .disabled(!ready)
    .accessibilityIdentifier("home-listening")
    .pagePadding()
    .task(id: ready && phase == .active) {
      guard ready, phase == .active else { return }
      repeat {
        week.refreshDay()
        store.desktop?.syncListening(store, interval: .seconds(60))
        let current = store.listeningTimeRevision
        if revision != current, let snapshot = try? await store.listeningTime(), !Task.isCancelled {
          phone = snapshot
          revision = current
        }
        do { try await Task.sleep(for: .seconds(60)) } catch { return }
      } while !Task.isCancelled
    }
  }
}

struct HomeListeningLabel: View {
  var devices: [ListeningSeries] = []
  @Environment(\.dynamicTypeSize) private var type
  private var detail: String {
    let total = devices.reduce(0) { $0 + $1.total }
    return total > 0 ? "\(listeningDuration(total)) this week" : "Your week so far"
  }

  var body: some View {
    HStack(spacing: AppSpacing.group) {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("Listening").font(AppType.section)
        Text(detail).font(AppType.notice).foregroundStyle(AppColor.supporting)
          .monospacedDigit()
      }.frame(maxWidth: .infinity, alignment: .leading)
      if !type.isAccessibilitySize { bars.accessibilityHidden(true) }
      Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
        .foregroundStyle(AppColor.supporting)
    }
    .padding(.vertical, AppSpacing.group).padding(.horizontal, AppSpacing.block)
    .themePanel(radius: AppRadius.panel)
    .contentShape(.rect)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Listening").accessibilityValue(detail)
  }

  private var bars: some View {
    let desktops = devices.filter { $0.device.kind == .desktop }
    let totals = (0..<7).map { day in devices.reduce(0) { $0 + $1.bins[day] } }
    let scale = AppSize.accessory / CGFloat(max(1, totals.max() ?? 0))
    return HStack(alignment: .bottom, spacing: AppSpacing.inset) {
      ForEach(0..<7, id: \.self) { day in
        let total = totals[day]
        let height = max(4, CGFloat(total) * scale)
        let desktopTime = desktops.reduce(0) { $0 + $1.bins[day] }
        let fraction = CGFloat(desktopTime) / CGFloat(max(1, total))
        ZStack(alignment: .bottom) {
          (total == 0 ? AppColor.inactiveTime : AppColor.phoneTime)
          AppColor.desktopTime.frame(height: height * fraction)
        }.frame(width: AppSize.summaryBar, height: height).clipShape(.capsule)
      }
    }.frame(height: AppSize.accessory, alignment: .bottom)
  }
}
