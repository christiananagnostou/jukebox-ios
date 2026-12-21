import SwiftUI

#if DEBUG
  #Preview("Quick Connect — approval at large text") {
    QuickConnectApproval(
      store: PlayerStore(storage: LibraryStorage(), vault: MemoryVault(),
        driver: NativePlayer(muted: true, tailsEnabled: false), deviceID: "preview"),
      account: Connection(server: try! ServerAddress("https://music.invalid/library"),
        userID: "invented", username: "Demo listener")
    ).environment(\.dynamicTypeSize, .accessibility2)
  }
#endif

struct QuickConnectSignIn: View {
  let store: PlayerStore
  let server: ServerAddress
  let usePassword: (Bool) -> Void
  @State private var attempt = UUID()
  @State private var phase = Phase.starting

  private enum Phase {
    case starting
    case waiting(QuickConnectCode)
    case failed(String)
  }

  var body: some View {
    SignInPage("Use your other device") {
      switch phase {
      case .starting, .waiting:
        Text(
          "In a browser already signed in to this Jellyfin server, open **Settings → Quick Connect** and enter this code."
        )
        .foregroundStyle(.secondary)
        VStack(spacing: AppSpacing.compact) {
          Text("Sign-in code").font(AppType.primary).foregroundStyle(.secondary)
          if case .waiting(let code) = phase {
            Text(verbatim: "\(code.digits.prefix(3)) \(code.digits.suffix(3))")
              .font(.largeTitle.weight(.semibold).monospacedDigit())
              .accessibilityLabel("Sign-in code")
              .accessibilityValue(code.digits.map(String.init).joined(separator: " "))
              .accessibilityIdentifier("quick-connect-code").privacySensitive()
            Label("Waiting for approval", systemImage: "clock").font(AppType.notice)
              .foregroundStyle(.secondary)
          } else {
            Text("000 000").font(.largeTitle.weight(.semibold).monospacedDigit())
              .hidden().overlay { Skeleton(radius: AppRadius.tile) }.accessibilityHidden(true)
            Text("Getting a sign-in code…").font(AppType.notice).foregroundStyle(.secondary)
          }
        }
        .padding(AppSpacing.block).frame(maxWidth: .infinity)
        .background(AppColor.panel, in: .rect(cornerRadius: 16))
        Text("Keep this screen open. Jukebox signs in automatically after approval.").signInHelp()
        DisclosureGroup("Approving from Jukebox?") {
          Text(
            "On the signed-in device, tap your profile and choose Quick Connect in Settings. Enter this code there."
          )
          .signInHelp()
        }
      case .failed(let message):
        Label(message, systemImage: "exclamationmark.circle")
        SignInActionRow(title: "Get a new code", symbol: "arrow.clockwise") {
          phase = .starting
          attempt = UUID()
        }
      }
      SignInActionRow(title: "Use my password instead") { usePassword(false) }
    }
    .task(id: attempt) {
      let current = attempt
      do {
        try await store.signInWithQuickConnect(server: server) { code in
          if !Task.isCancelled, current == attempt { phase = .waiting(code) }
        }
      } catch {
        guard !Task.isCancelled, current == attempt else { return }
        if error as? QuickConnectError == .disabled {
          usePassword(true)
        } else {
          phase = .failed(QuickConnectError.message(for: error))
        }
      }
    }
  }
}

struct QuickConnectApproval: View {
  let store: PlayerStore
  let account: Connection
  @Environment(\.dismiss) private var dismiss
  @FocusState private var editing: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var input = ""
  @State private var phase = Phase.entry

  private enum Phase: Equatable {
    case entry
    case submitting(QuickConnectCode)
    case approved
    case failed(String)
  }

  private var submitting: Bool {
    if case .submitting = phase { return true }
    return false
  }

  var body: some View {
    NavigationStack {
      SignInPage(phase == .approved ? "Device approved" : "Quick Connect") {
        if phase == .approved {
          Label(
            "Return to the other device to use your Jellyfin account.",
            systemImage: "checkmark.circle.fill"
          )
          .accessibilityIdentifier("quick-connect-approved")
        } else {
          Text("Enter the code shown on the device you want to sign in.").foregroundStyle(
            .secondary)
          Text(
            "Approving signs that device in as **\(account.username)** on \(account.server.url.absoluteString)."
          )
          .font(AppType.notice).accessibilityIdentifier("quick-connect-grant")
          VStack(alignment: .leading, spacing: AppSpacing.compact) {
            Text("Code from the other device").font(.subheadline.weight(.semibold))
            let layout =
              typeSize.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
              : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
            layout {
              TextField("Six-digit code", text: $input, prompt: Text("000 000"))
                .keyboardType(.numberPad).textContentType(.oneTimeCode).focused($editing)
                .font(.title2.monospacedDigit())
                .signInField(focused: editing) { editing = true }.disabled(submitting)
                .accessibilityIdentifier("quick-connect-input").autocorrectionDisabled()
                .privacySensitive()
                .onChange(of: input) { if case .failed = phase { phase = .entry } }
              Button {
                guard !submitting, let code = QuickConnectCode(input) else { return }
                editing = false
                phase = .submitting(code)
              } label: {
                Text(submitting ? "Approving…" : "Approve")
                  .font(AppType.section).padding(.horizontal, 6)
                  .frame(minWidth: AppSize.target, minHeight: SignInControl.height)
                  .contentShape(.rect)
              }
              .buttonStyle(MusicButtonStyle()).foregroundStyle(AppColor.tint)
              .disabled(submitting || QuickConnectCode(input) == nil)
              .accessibilityIdentifier("quick-connect-submit")
            }
          }
          if case .failed(let message) = phase {
            Label(message, systemImage: "exclamationmark.circle")
              .accessibilityIdentifier("quick-connect-approval-error")
          }
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          let approved = phase == .approved
          Button(approved ? "Done" : "Close", systemImage: approved ? "checkmark" : "xmark") {
            dismiss()
          }.labelStyle(.iconOnly).disabled(submitting)
        }
      }
    }
    .presentationDragIndicator(.visible).interactiveDismissDisabled(submitting)
    .task(id: phase) {
      guard case .submitting(let code) = phase else { return }
      do {
        try await store.approveQuickConnect(code, for: account)
        guard !Task.isCancelled else { return }
        input = ""
        phase = .approved
      } catch {
        if !Task.isCancelled { phase = .failed(QuickConnectError.message(for: error)) }
      }
    }
  }
}
