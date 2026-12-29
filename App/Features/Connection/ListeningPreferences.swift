import SwiftUI

struct SongHistoryChoice: View {
  @Binding var enabled: Bool

  var body: some View {
    Toggle("Include song history", isOn: $enabled)
      .tint(AppColor.switchOn)
      .font(AppType.control).frame(minHeight: AppSize.target)
      .accessibilityIdentifier("listening-share")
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
        SongHistoryChoice(enabled: Binding(
          get: { sync.enabled },
          set: { enabled in Task { await desktop.shareRankings(enabled, player: store) } }))
          .disabled(sync.saving || desktop.pairing == nil || (sync.state == .unsupported && !sync.enabled))
        Text("Share song plays with your Mac for combined rankings. When off, only daily totals sync.")
          .accessibilityIdentifier("listening-sharing-detail")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(AppSpacing.block)
      .themePanel()
      Group {
        if sync.storageError {
          Text("Unlock this device to save your sharing setting.")
        } else {
          switch sync.state {
          case .unsupported: Text("Update Jukebox on your Mac for shared rankings.")
          case .needsDesktop: Text("Turn on Share rankings on your Mac.")
          case .removing: Text("Your Mac will remove shared history at the next sync.")
          case .unavailable: Text("Song sync paused. Showing local rankings.")
          case .cached:
            if desktop.feed != .offline { Text("Showing saved rankings.") }
          case .waiting, .off, .shared: EmptyView()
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

#if DEBUG
  #Preview("Playback devices — combined rankings after Mac goes offline") {
    @Previewable @State var store = PlayerStore.preview()
    Group {
      if let desktop = store.desktop, desktop.feed == .offline {
        PageDrawer(sizing: .fitted) {
          DesktopConnectionView(desktop: desktop, store: store, context: .settings(nil))
        }
      } else {
        ProgressView()
      }
    }
    .task {
      guard store.desktop == nil, let invitation = DesktopInvitation(DesktopFixture.invitation) else { return }
      let desktop = LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture())
      await store.enterFixture(service: FixtureCatalog.preview(), desktop: desktop)
      await store.browser?.loadLibraries()
      await desktop.restore()
      await desktop.pair(invitation, catalog: store.transferCatalog, shareRankings: true)
      await desktop.syncListening(store)?.value
      await desktop.failed(URLError(.notConnectedToInternet))
    }
  }
#endif
