import SwiftUI

struct ListeningSyncControl: View {
  let store: PlayerStore
  let desktop: LinkedDesktop
  @State private var showing = false

  private var status: String {
    if desktop.feed == .offline { return "Offline" }
    switch desktop.listening {
    case .waiting: return "Syncing"
    case .unavailable: return "Sync paused"
    case .available:
      guard let date = desktop.lastListenedSync else { return "Syncing" }
      return date.timeIntervalSinceNow > -60 ? "Synced now" : "Synced " + date.formatted(.relative(presentation: .numeric))
    }
  }

  var body: some View {
    Button {
      showing = true
    } label: {
      HStack(spacing: AppSpacing.detail) {
        Image(systemName: desktop.feed == .offline ? "wifi.slash" : "arrow.triangle.2.circlepath")
        Text(status)
      }.font(AppType.secondary).foregroundStyle(AppColor.supporting)
        .frame(minHeight: AppSize.target).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Listening sync")
    .accessibilityValue(status)
    .accessibilityIdentifier("listening-sync")
    .sheet(isPresented: $showing) {
      MusicInformationSheet(title: "Listening sync", closeID: "listening-sync-close") {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          Text(desktop.deviceName ?? "Desktop").font(AppType.identity)
          if let date = desktop.lastListenedSync {
            Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))")
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
          }
          Text("Paired devices share daily Jellyfin time. Local files stay on your computer.")
            .font(AppType.primary)
        }
        Divider()
        let sync = desktop.rankingSync
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          Toggle(isOn: Binding(
            get: { sync.enabled },
            set: { enabled in Task { await desktop.shareRankings(enabled, player: store) } })) {
              Text("Share rankings").font(AppType.section).foregroundStyle(.primary)
            }
            .accessibilityIdentifier("listening-share")
            .disabled(sync.saving || (sync.state == .unsupported && !sync.enabled))
          Text("Enable on both devices to share up to 365 days of Jellyfin song IDs, plays and listening time with participating devices on your account.")
          Text("Turning this off clears shared songs from your computer at the next sync.")
          if sync.storageError {
            Text("Couldn’t save the sharing setting. Unlock your iPhone and try again.").foregroundStyle(.primary)
          } else {
            switch sync.state {
            case .unsupported: Text("Update Jukebox on your computer for shared rankings.")
            case .needsDesktop: Text("On your computer, enable ranking sharing in Playback devices.")
            case .removing: Text("Waiting for your computer to remove shared rankings.")
            case .unavailable: Text("Rankings couldn’t sync. Showing local history.")
            case .waiting, .off, .shared: EmptyView()
            }
          }
        }.font(AppType.primary).foregroundStyle(AppColor.supporting)
        Text("A play counts after 30 seconds or half of a shorter song. Listening time also includes shorter plays.")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
      }.modifier(LibrarySheetPresentation())
    }
  }
}

struct ListeningHighlight {
  let scope: String
  let song: String
  let artist: String
  let count: String
}

struct ListeningRecap: View {
  let window: ListeningWindow
  let overview: ListeningOverview
  let peerOnly: Bool
  let highlight: ListeningHighlight?
  @Environment(\.dynamicTypeSize) private var type
  @State private var showing = false

  private var title: String {
    switch window.period {
    case .month: window.interval.start.formatted(.dateTime.month(.wide)) + " recap"
    case .week: "Week in review"
    case .year: window.title + " recap"
    }
  }

  private var streak: String {
    overview.longestStreak == 1 ? "1 day" : "\(overview.longestStreak) days"
  }

  var body: some View {
    Button {
      showing = true
    } label: {
      HStack(spacing: AppSpacing.compact) {
        Image(systemName: "chart.bar.xaxis").foregroundStyle(AppColor.supporting)
        let layout = type.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
          : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
        layout {
          Text(title).font(AppType.control).frame(maxWidth: .infinity, alignment: .leading)
          Text(overview.activeDays == 1 ? "1 active day" : "\(overview.activeDays) active days")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        Image(systemName: "chevron.forward").font(AppType.secondary).foregroundStyle(AppColor.supporting)
      }.frame(minHeight: AppSize.target).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityIdentifier("listening-recap")
      .sheet(isPresented: $showing) {
        MusicInformationSheet(title: title, closeID: "listening-recap-close") {
          VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Text(window.title + " · " + (overview.visible.count == 1 ? overview.visible[0].device.name : "All devices"))
              .font(AppType.control).foregroundStyle(AppColor.supporting)
            Text(listeningDuration(overview.total)).font(.largeTitle.bold()).monospacedDigit()
            Text("You listened on \(overview.activeDays) \(overview.activeDays == 1 ? "day" : "days").")
          }
          if let highlight {
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              Text("Most played · " + highlight.scope).font(AppType.notice).foregroundStyle(AppColor.supporting)
              Text(highlight.song).font(AppType.identity)
              Text(highlight.artist + " · " + highlight.count).font(AppType.primary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(AppSpacing.block)
              .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
          }
          VStack(spacing: AppSpacing.group) {
            LabeledContent("Longest streak", value: streak)
            if !window.canGoForward, overview.endingStreak > 1, overview.endingStreak != overview.longestStreak {
              LabeledContent("Current streak this \(window.period.title.lowercased())",
                value: "\(overview.endingStreak) days")
            }
            if overview.previous > 0 {
              LabeledContent("Previous \(window.period.title.lowercased())\(window.canGoForward ? "" : " to date")",
                value: listeningDuration(overview.previous))
            }
          }
          Divider()
          topDays
          if let record = overview.record {
            VStack(alignment: .leading, spacing: AppSpacing.compact) {
              Text("Personal best · last 365 days").font(AppType.section)
              LabeledContent(record.date.formatted(date: .abbreviated, time: .omitted),
                value: listeningDuration(record.time))
            }
          }
        }
        .foregroundStyle(Color.primary, AppColor.supporting)
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(0.84), .large])
      }
    if peerOnly { topDays }
  }

  private var topDays: some View {
    VStack(alignment: .leading, spacing: AppSpacing.group) {
      Text("Top days").font(AppType.section)
      ForEach(overview.topDays) { day in
        LabeledContent(day.date.formatted(.dateTime.weekday(.wide).month().day()),
          value: listeningDuration(day.time))
          .font(AppType.primary.monospacedDigit())
      }
    }
  }
}
