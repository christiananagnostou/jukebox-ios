import SwiftUI

struct ListeningSyncControl: View {
  let store: PlayerStore
  let desktop: LinkedDesktop
  @State private var showing = false

  private var status: String {
    if desktop.pairing == nil { return "Pair a Mac" }
    let last = desktop.lastListenedSync.map { "Synced " + $0.formatted(.relative(presentation: .numeric)) }
    if desktop.feed == .offline { return last.map { "Mac offline · " + $0 } ?? "Mac offline" }
    switch desktop.listening {
    case .waiting: return "Syncing"
    case .unavailable: return "Sync paused"
    case .cached: return last ?? "Sync paused"
    case .available:
      guard let date = desktop.lastListenedSync else { return "Syncing" }
      return date.timeIntervalSinceNow > -60 ? "Synced now" : "Synced " + date.formatted(.relative(presentation: .numeric))
    }
  }

  var body: some View {
    Button {
      showing = true
    } label: {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: "speaker.wave.2")
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text("Playback devices").font(AppType.section)
          Text(status).font(AppType.notice).foregroundStyle(AppColor.supporting)
        }.frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
      }.frame(minHeight: AppSize.sheetTarget).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Playback devices")
    .accessibilityValue(status)
    .accessibilityIdentifier("listening-sync")
    .sheet(isPresented: $showing) {
      DesktopConnectionView(desktop: desktop, store: store, context: .listening)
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
  let highlight: ListeningHighlight?
  @Binding var focus: Int?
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
      HStack(spacing: AppSpacing.detail) {
        Text("View breakdown")
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).accessibilityHidden(true)
      }.font(AppType.notice).foregroundStyle(AppColor.supporting)
        .frame(minHeight: AppSize.target).contentShape(.rect)
    }.buttonStyle(.plain).accessibilityIdentifier("listening-recap")
      .sheet(isPresented: $showing) {
        MusicInformationSheet(title: title, closeID: "listening-recap-close") {
          VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Text(window.title + " · " + (overview.visible.count == 1 ? overview.visible[0].device.name : "All devices"))
              .font(AppType.control).foregroundStyle(AppColor.supporting)
            Text(listeningDuration(overview.total)).font(.largeTitle.bold()).monospacedDigit()
            Text("You listened on \(overview.activeDays) \(overview.activeDays == 1 ? "day" : "days").")
            Text("Average \(listeningDuration(overview.average)) per \(window.period == .year ? "month" : "day")")
              .font(AppType.notice).foregroundStyle(AppColor.supporting)
          }
          breakdown
          if let highlight {
            VStack(alignment: .leading, spacing: AppSpacing.detail) {
              Text("Most played · " + highlight.scope).font(AppType.notice).foregroundStyle(AppColor.supporting)
              Text(highlight.song).font(AppType.identity)
              Text(highlight.artist + " · " + highlight.count).font(AppType.primary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(AppSpacing.block)
              .themePanel(radius: AppRadius.panel)
          }
          VStack(spacing: AppSpacing.group) {
            LabeledContent("Longest streak", value: streak)
            if !window.canGoForward, overview.endingStreak > 1, overview.endingStreak != overview.longestStreak {
              LabeledContent("Current streak this \(window.period.title.lowercased())",
                value: "\(overview.endingStreak) days")
            }
            if overview.previous > 0 {
              let delta = (Double(overview.total) / Double(overview.previous) - 1)
                .formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()))
              LabeledContent("Previous \(window.period.title.lowercased())\(window.canGoForward ? "" : " to date")",
                value: listeningDuration(overview.previous) + " · " + delta)
            }
          }
          Divider()
          ListeningTopDays(overview: overview)
          if let record = overview.record {
            VStack(alignment: .leading, spacing: AppSpacing.compact) {
              Text("Personal best · last 365 days").font(AppType.section)
              LabeledContent(record.date.formatted(date: .abbreviated, time: .omitted),
                value: listeningDuration(record.time))
            }
          }
          Text("A play counts after 30 seconds or half of a shorter song. Listening time includes shorter plays.")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        .foregroundStyle(AppColor.foreground, AppColor.supporting)
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.fraction(0.84), .large])
      }
  }

  private var breakdown: some View {
    VStack(spacing: 0) {
      ForEach(window.elapsed, id: \.self) { index in
        let label = window.period == .year ? window.detail(index)
          : window.buckets[index].formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        Button {
          focus = index
          showing = false
        } label: {
          HStack(spacing: AppSpacing.compact) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
            if index == overview.peak {
              Text("Peak").font(AppType.secondary).foregroundStyle(AppColor.supporting)
            }
            Text(listeningDuration(overview.bins[index])).monospacedDigit()
          }.font(AppType.primary).frame(minHeight: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(index == overview.peak ? "listening-peak" : "listening-bin-\(index)")
        .accessibilityAddTraits(focus == index ? .isSelected : [])
        .accessibilityHint("Inspect on chart")
      }
    }
  }
}

struct ListeningTopDays: View {
  let overview: ListeningOverview

  var body: some View {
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
