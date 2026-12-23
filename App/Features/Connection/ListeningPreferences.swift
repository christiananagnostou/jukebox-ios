import SwiftUI

struct SongHistoryChoice: View {
  @Binding var enabled: Bool

  var body: some View {
    Toggle("Include song history", isOn: $enabled)
      .tint(AppColor.switchOn)
      .font(AppType.control).frame(minHeight: AppSize.target)
      .accessibilityIdentifier("listening-share")
    Text("Share up to a year of Jellyfin song IDs, dates, plays and listening time for rankings. Local files stay on your computer.")
      .font(AppType.notice).foregroundStyle(AppColor.supporting)
      .fixedSize(horizontal: false, vertical: true)
  }
}

struct ListeningPreferences: View {
  let store: PlayerStore
  let desktop: LinkedDesktop

  var body: some View {
    let sync = desktop.rankingSync
    VStack(alignment: .leading, spacing: AppSpacing.compact) {
      Text("Listening history").font(AppType.section).accessibilityAddTraits(.isHeader)
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        LabeledContent("Daily totals", value: "Automatic").font(AppType.control)
        Divider()
        SongHistoryChoice(enabled: Binding(
          get: { sync.enabled },
          set: { enabled in Task { await desktop.shareRankings(enabled, player: store) } }))
          .disabled(sync.saving || desktop.pairing == nil || (sync.state == .unsupported && !sync.enabled))
      }
      .padding(AppSpacing.block)
      .background(AppColor.panel, in: .rect(cornerRadius: AppRadius.panel))
      Group {
        if sync.storageError {
          Text("Couldn’t save the sharing setting. Unlock your iPhone and try again.")
        } else {
          switch sync.state {
          case .unsupported: Text("Update Jukebox on your computer for shared rankings.")
          case .needsDesktop: Text("This pairing also needs Share rankings enabled in Playback devices on your computer.")
          case .removing: Text("Waiting for your computer to remove shared song history.")
          case .unavailable: Text("Song history couldn’t sync. Showing local rankings.")
          case .waiting, .off, .shared:
            if sync.enabled { Text("Turning this off removes shared song history at the next sync.") }
          }
        }
        if let date = desktop.lastListenedSync {
          Text("Last synced \(date.formatted(date: .abbreviated, time: .shortened))")
        }
      }
      .font(AppType.notice).foregroundStyle(AppColor.supporting)
    }
    .task { _ = desktop.syncListening(store) }
  }
}
