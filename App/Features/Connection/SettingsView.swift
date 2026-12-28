import SwiftUI

struct AccountSettings: View {
  let store: PlayerStore
  @Bindable var browser: MusicBrowser
  let account: Connection
  let openListening: () -> Void

  private enum Destination: Hashable {
    case details(Connection), quickConnect, music, books, devices, theme, playerAppearance, home(UUID)
  }

  @Environment(\.themeSelection) private var theme
  @State private var path: [Destination] = []
  @State private var confirmingSignOut = false
  @AppStorage(PlayerAppearance.storageKey) private var appearance: PlayerAppearance = .sleeve
  @Environment(\.dynamicTypeSize) private var type

  private let insets = EdgeInsets(top: AppSpacing.detail, leading: AppSpacing.block,
    bottom: AppSpacing.detail, trailing: AppSpacing.block)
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
        }
        .themeRow()
        Section {
          Button(role: .destructive) {
            if store.downloads?.collections.isEmpty == false || store.bookDownloads?.saved.isEmpty == false {
              confirmingSignOut = true
            }
            else { signOut() }
          } label: {
            Label("Sign out", systemImage: "arrow.right.circle").foregroundStyle(AppColor.danger.mix(with: AppColor.foreground, by: 0.44))
              .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
          }
          .listRowInsets(insets)
          .confirmationDialog(
            "Sign out and remove downloads?", isPresented: $confirmingSignOut, titleVisibility: .visible
          ) {
            Button("Sign out and remove downloads", role: .destructive) { signOut() }
          } message: {
            Text("This account’s downloaded music and books will be removed from this device. Your Jellyfin library stays intact.")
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
      label(account.username, symbol: "person.crop.circle", detail: "Switch account", indicator: "chevron.up.chevron.down")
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
      label(title, symbol: symbol, detail: detail, indicator: AppSymbol.forward)
    }
    .listRowInsets(insets)
    .accessibilityLabel(Text(title))
    .accessibilityValue(Text(detail ?? ""))
  }

  private func label(_ title: String, symbol: String, detail: String?, indicator: String) -> some View {
    HStack(spacing: AppSpacing.compact) {
      let layout = type.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
        : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
      layout {
        Label(title, systemImage: symbol).foregroundStyle(AppColor.foreground)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let detail { Text(verbatim: detail).font(AppType.notice).foregroundStyle(AppColor.supporting) }
      }
      Image(systemName: indicator).font(AppSymbol.disclosure)
        .foregroundStyle(AppColor.supporting).accessibilityHidden(true)
    }
    .frame(minHeight: AppSize.target)
    .multilineTextAlignment(.leading)
    .contentShape(.rect)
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
