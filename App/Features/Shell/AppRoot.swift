import SwiftUI

struct AppRoot: View {
  let store: PlayerStore
  let fixture: FixtureCatalog
  var body: some View {
    Group {
      switch store.session {
      case .opening:
        ThemeBackdrop().ignoresSafeArea()
      case .reconnecting(_, let home):
        OpeningLibrary(mode: home.preferences.mediaMode,
          layout: home.preferences.home ?? HomeLayout(), recentCount: home.recentCount())
          .homeOrder(home.preferences.mediaMode, preferences: home.preferences)
      case .ending:
        if store.busy {
          Text("Signing out…").font(AppType.notice).foregroundStyle(AppColor.supporting)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themeCanvas()
        } else {
          ContentUnavailableView {
            Label("Finish signing out", systemImage: "person.crop.circle")
          } description: {
            Text("Retry to finish removing this sign-in from your device.")
          } actions: {
            Button("Retry sign-out") { Task { await store.finishSignOut() } }
          }.themeCanvas()
        }
      case .recovery(let recovery):
        AccountRecoveryScreen(store: store, reason: recovery)
      case .signedOut(let suggested):
        LoginScreen(store: store, fixture: fixture, suggested: suggested)
      case .signedIn(_, let browser):
        BrowserShell(store: store, browser: browser).id(ObjectIdentifier(browser))
          .environment(\.selectionHapticsEnabled, store.selectionHapticsEnabled)
      }
    }
    .overlay(alignment: .bottom) {
      if store.browser == nil, store.pendingSignOut == nil {
        ToastOverlay(store: store, pending: .constant(nil)).padding(.bottom, AppBar.spacing)
      }
    }
    .tint(AppColor.tint)
    .buttonStyle(MusicButtonStyle())
  }
}

private struct AccountRecoveryScreen: View {
  let store: PlayerStore
  let reason: AccountRecovery

  var body: some View {
    NavigationStack {
      switch reason {
      case .savedAccounts:
        SignInPage("Couldn’t open saved accounts") {
          Text("Try again to open the accounts saved on this device.").foregroundStyle(AppColor.supporting)
          action("Try again")
        }
      case .reconnect(let account, let problem):
        SignInPage("Couldn’t reconnect") {
          accountLabel(account)
          Text(verbatim: problem.reason).foregroundStyle(AppColor.supporting)
          action("Try again")
          otherAccount
        }
      case .expired(let account):
        SignInPage("Sign in again") {
          accountLabel(account)
          Text("Jukebox needs a new sign-in for this account.").foregroundStyle(AppColor.supporting)
          action("Continue to sign-in")
          otherAccount
        }
      case .requiresHTTPS(let account):
        SignInPage("Update your server address") {
          accountLabel(account)
          Text("Enter this server’s HTTPS address to reconnect.").foregroundStyle(AppColor.supporting)
          action("Edit address")
          otherAccount
        }
      }
    }
  }

  private func accountLabel(_ account: Connection) -> some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text(verbatim: account.username).font(AppType.section)
      Text(verbatim: account.server.url.absoluteString).font(AppType.primary).foregroundStyle(AppColor.supporting)
    }.accessibilityElement(children: .combine).privacySensitive()
  }

  private func action(_ title: LocalizedStringKey) -> some View {
    Button(title) { Task { await store.retryAccountStartup() } }
      .buttonStyle(.borderedProminent).foregroundStyle(AppColor.onTint)
      .controlSize(.large).disabled(store.busy)
  }

  private var otherAccount: some View {
    Button("Use another account") { store.addConnection() }.frame(minHeight: AppSize.target)
  }
}
