import SwiftUI

#if DEBUG
  #Preview("Settings — Music at full height") {
    PairedSettingsPreview(showDevices: false)
  }

  #Preview("Playback devices — Music settings with history on") {
    PairedSettingsPreview(showDevices: true)
  }

  private struct PairedSettingsPreview: View {
    let showDevices: Bool
    @State private var store = PlayerStore.preview()
    @State private var showing = false

    var body: some View {
      Button("Settings") { showing = true }
        .task {
          guard let invitation = DesktopInvitation(DesktopFixture.invitation) else { return }
          let desktop = LinkedDesktop(account: "preview", vault: MemoryVault(), transport: DesktopFixture())
          await store.enterFixture(service: FixtureCatalog.preview(), desktop: desktop)
          await store.browser?.loadLibraries()
          await desktop.restore()
          await desktop.pair(invitation, catalog: store.transferCatalog, shareRankings: true)
          await desktop.syncListening(store)?.value
          showing = true
        }
        .sheet(isPresented: $showing) {
          if let browser = store.browser, let account = store.active {
            AccountSettings(preview: store, browser: browser, account: account, showDevices: showDevices)
          }
        }
    }
  }

  private extension AccountSettings {
    init(preview store: PlayerStore, browser: MusicBrowser, account: Connection, showDevices: Bool) {
      self.init(store: store, browser: browser, account: account, openListening: {})
      _path = State(initialValue: showDevices ? [.music, .devices] : [.music])
    }
  }
#endif

struct AccountSettings: View {
  let store: PlayerStore
  @Bindable var browser: MusicBrowser
  let account: Connection
  let openListening: () -> Void

  private enum Destination: Hashable {
    case details(Connection), quickConnect, music, books, downloads, devices, theme, playerAppearance, home(UUID)
  }

  @Environment(\.themeSelection) private var theme
  @State private var path: [Destination] = []
  @State private var confirmingSignOut = false
  @AppStorage(PlayerAppearance.storageKey) private var appearance: PlayerAppearance = .sleeve
  private let insets = MusicFormLabel.insets
  private var current: Bool { store.active?.id == account.id && store.browser === browser }

  var body: some View {
    NavigationStack(path: $path) {
      Form {
        Section(header: Text("Account").foregroundStyle(AppColor.supporting)) {
          switcher
          row("Connection details", symbol: "network", target: .details(account))
          if store.canApproveQuickConnect {
            row("Quick Connect", symbol: "number.square", target: .quickConnect)
          }
          Toggle(isOn: $browser.selectionHapticsEnabled) {
            Label("Haptic feedback", systemImage: "hand.tap").foregroundStyle(AppColor.foreground)
          }
          .tint(AppColor.switchOn)
          .frame(minHeight: AppSize.target).listRowInsets(insets)
          .accessibilityIdentifier("account-haptics")
          .accessibilityHint("Feel a light tap when you mark a favorite, change a filter or scrub through years.")
        }
        .themeRow()
        Section(header: Text("Appearance").foregroundStyle(AppColor.supporting)) {
          row("Theme", symbol: "paintpalette", detail: theme.wrappedValue.preset.title, target: .theme)
            .accessibilityIdentifier("settings-theme")
        }
        .themeRow()
        Section(header: Text("Media").foregroundStyle(AppColor.supporting)) {
          mediaRow(.music, target: .music)
            .accessibilityIdentifier("settings-music")
          mediaRow(.collection(.books), target: .books)
            .accessibilityIdentifier("settings-books")
          if !store.isOffline, store.downloads != nil {
            row("Music downloads", symbol: AppSymbol.downloads, target: .downloads)
              .accessibilityIdentifier("settings-downloads")
          }
        }
        .themeRow()
        Section {
          Button(role: .destructive) {
            confirmingSignOut = true
          } label: {
            Label("Sign out", systemImage: "arrow.right.circle").foregroundStyle(AppColor.danger.mix(with: AppColor.foreground, by: 0.44))
              .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
          }
          .listRowInsets(insets)
          .alert("Sign out of Jukebox?", isPresented: $confirmingSignOut) {
            Button("Sign out", role: .destructive) { signOut() }
            Button("Cancel", role: .cancel) {}
          } message: {
            Text(account.localRemovalWarning)
          }
        }
        .themeRow()
      }
      .modifier(MusicFormSurface())
      .navigationTitle("Settings").pageHeader()
      .toolbar {
        PageIconItem(placement: .confirmationAction) {
          MusicSheetClose(title: "Close settings", symbol: AppSymbol.close, identifier: "account-settings-done")
        }
      }
      .navigationDestination(for: Destination.self) { page in
        if current { detail(page) }
      }
    }
    .tint(AppColor.tint)
    .presentationDetents([.large])
    .presentationDragIndicator(.visible)
  }

  @ViewBuilder private func detail(_ page: Destination) -> some View {
    switch page {
    case .home(let scope):
      if browser.scope == scope { HomeLayoutEditor(browser: browser, scope: scope) }
    case .details(let saved):
      if saved.id == account.id || store.connections.contains(where: { $0.id == saved.id }) {
        ConnectionDetails(store: store, connection: saved)
      }
    case .quickConnect:
      QuickConnectApproval(store: store, account: account)
    case .theme: ThemeCollection(choice: theme)
    case .music: music
    case .playerAppearance:
      let artwork = store.outputEntry.flatMap { entry in
        store.cover(entry.track, origin: store.playbackOrigin(library: entry.libraryID))
      }
      PlayerAppearanceChoices(selection: $appearance, artwork: artwork)
    case .books: ReaderSettings(access: store.mediaStorage)
    case .downloads:
      if let downloads = store.downloads {
        DownloadsView(store: store, downloads: downloads)
      }
    case .devices:
      if let desktop = store.desktop {
        DesktopConnectionView(desktop: desktop, store: store,
          context: .settings(browser.authorizedLibrary == nil ? nil : openListening))
      }
    }
  }

  private var music: some View {
    Form {
      Section {
        row("Player appearance", symbol: "rectangle.portrait", detail: appearance.title,
          target: .playerAppearance)
          .accessibilityIdentifier("settings-player-appearance")
        if let desktop = store.desktop {
          row("Playback devices", symbol: "laptopcomputer.and.iphone",
            detail: desktop.deviceName, target: .devices)
        }
        if browser.authorizedLibrary != nil {
          row("Customize Home", symbol: "slider.horizontal.3", target: .home(browser.scope))
            .accessibilityIdentifier("settings-customize-home")
        }
      } footer: {
        if store.desktop?.pairing != nil { Text("Manage listening history in Playback devices.") }
      }
      .themeRow()
      if browser.authorizedLibrary != nil {
        AlbumArtworkSettings(store: store, scope: browser.scope).id(browser.scope)
      }
    }
    .modifier(MusicFormSurface())
    .navigationTitle("Music").pageHeader()
  }

  private func signOut() {
    Task { if current { await store.logout() } }
  }

  private var switcher: some View {
    Menu {
      ForEach(store.connections) { saved in
        Button {
          if current { path.append(.details(saved)) }
        } label: {
          Label(saved.username, systemImage: saved.id == account.id ? "checkmark" : "person")
          if let detail = saved.menuDetail(in: store.connections) { Text(verbatim: detail) }
        }.accessibilityIdentifier("saved-connection-" + saved.id)
      }
      Button("Add account", systemImage: "person.badge.plus") {
        if current { store.addConnection() }
      }
    } label: {
      MusicFormLabel(title: account.username, symbol: "person.crop.circle", detail: "Switch account",
        indicator: "chevron.up.chevron.down")
    }
    .menuStyle(.button).listRowInsets(insets)
    .privacySensitive()
    .accessibilityLabel("Switch account").accessibilityValue(account.username)
    .accessibilityIdentifier("switch-account")
  }

  private func mediaRow(_ mode: MediaMode, target: Destination) -> some View {
    row(mode.title, symbol: mode.symbol, target: target)
  }

  private func row(_ title: String, symbol: String, detail: String? = nil, target: Destination) -> some View {
    Button {
      if current { path.append(target) }
    } label: {
      MusicFormLabel(title: title, symbol: symbol, detail: detail, indicator: AppSymbol.forward)
    }
    .listRowInsets(insets)
    .accessibilityLabel(Text(title))
    .accessibilityValue(Text(detail ?? ""))
  }
}

struct SettingsDetailSheet<Content: View>: View {
  @ViewBuilder let content: Content
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      content.toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly)
        }
      }
    }
    .tint(AppColor.tint)
    .presentationDragIndicator(.visible)
  }
}

private struct AlbumArtworkSettings: View {
  let store: PlayerStore
  let scope: UUID
  @State private var checking = false
  @State private var showProgress = false
  @State private var result: PlayerStore.CoverRefresh?

  var body: some View {
    AlbumCoverAction(
      offline: store.isOffline, checking: checking, showProgress: showProgress, result: result
    ) {
      result = nil
      checking = true
    }
    .task(id: checking) {
      guard checking else { return }
      let delay = Task { @MainActor in
        do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
        if !Task.isCancelled { showProgress = true }
      }
      defer {
        delay.cancel()
        showProgress = false
        checking = false
      }
      do {
        let completed = try await store.refreshAlbumCovers(scope: scope) { progress in
          result = progress
        }
        result = Task.isCancelled ? nil : completed
      } catch is CancellationError {
        result = nil
      } catch {
        result = .init(incomplete: true)
      }
    }
  }
}

private struct AlbumCoverAction: View {
  let offline: Bool
  let checking: Bool
  let showProgress: Bool
  let result: PlayerStore.CoverRefresh?
  let refresh: () -> Void

  private var detail: String? {
    if offline { return "Offline" }
    guard let result else { return nil }
    if checking {
      guard showProgress else { return nil }
      if let total = result.total { return "\(result.checked.formatted()) of \(total.formatted())" }
      return "\(result.checked.formatted()) checked"
    }
    if result.incomplete || result.failed > 0 {
      return result.updated > 0 ? "\(result.updated.formatted()) updated · Retry" : "Try again"
    }
    return result.updated == 0 ? "Up to date" : "\(result.updated.formatted()) updated"
  }

  var body: some View {
    let title = "Refresh album covers"
    Section {
      Button(action: refresh) {
        HStack(spacing: AppSpacing.compact) {
          MusicFormLabel(title: title, symbol: "arrow.clockwise", detail: detail)
          if showProgress { ProgressView().controlSize(.small).accessibilityHidden(true) }
        }
      }
      .listRowInsets(MusicFormLabel.insets)
      .accessibilityLabel(Text(title))
      .accessibilityValue(Text(detail ?? (checking ? "Checking" : "")))
      .accessibilityHint("Checks this music library for missing or changed covers.")
      .accessibilityIdentifier("settings-refresh-covers")
      .disabled(checking || offline)
    }
    .themeRow()
  }
}

#if DEBUG
  #Preview("Music settings — check covers before browsing any albums") {
    @Previewable @State var store = PlayerStore.preview()
    NavigationStack {
      Form {
        if let browser = store.browser, browser.authorizedLibrary != nil {
          AlbumArtworkSettings(store: store, scope: browser.scope)
        }
      }
      .modifier(MusicFormSurface())
      .navigationTitle("Music").pageHeader()
    }
    .task {
      await store.enterFixture(service: FixtureCatalog.preview(singleLibrary: true))
      await store.browser?.loadLibraries()
    }
  }

  #Preview("Music settings — checking artwork in a large library") {
    Form {
      AlbumCoverAction(offline: false, checking: true, showProgress: true,
        result: .init(checked: 320, total: 2140)) {}
    }
    .modifier(MusicFormSurface())
    .frame(maxWidth: 320)
  }

  #Preview("Music settings — artwork updated, large RTL") {
    Form {
      AlbumCoverAction(offline: false, checking: false, showProgress: false, result: .init(updated: 3)) {}
    }
    .modifier(MusicFormSurface())
    .environment(\.dynamicTypeSize, .accessibility1)
    .environment(\.layoutDirection, .rightToLeft)
    .preferredColorScheme(.dark)
  }
#endif
