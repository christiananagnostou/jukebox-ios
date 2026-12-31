import SwiftUI
import UniformTypeIdentifiers

#if DEBUG
  #Preview("Sign in — Jellyfin libraries") {
    LoginScreen(store: .preview(), fixture: .preview()).tint(AppColor.tint)
  }
#endif

private enum SignInDestination: Hashable {
  case methods(ServerAddress)
  case password(ServerAddress, codesDisabled: Bool)
  case code(ServerAddress)
}

struct LoginScreen: View {
  let store: PlayerStore
  let fixture: FixtureCatalog
  @State private var sampling = false
  @State private var address = ""
  @State private var username = ""
  @State private var checking: ServerAddress?
  @State private var problem: String?
  @State private var path: [SignInDestination] = []
  @State private var selectedConnection: Connection?
  @FocusState private var editingAddress: Bool

  init(store: PlayerStore, fixture: FixtureCatalog, suggested: Connection? = nil) {
    self.store = store
    self.fixture = fixture
    _address = State(initialValue: suggested?.server.url.absoluteString ?? "")
    _username = State(initialValue: suggested?.username ?? "")
  }

  private var server: ServerAddress? { try? ServerAddress(address) }
  private var offersSample: Bool {
    guard case .signedOut(nil) = store.session else { return false }
    return store.connections.isEmpty && store.pendingSignOut == nil
  }
  private var mayContinue: Bool {
    server?.url.scheme == "https" && checking == nil && !store.busy && store.pendingSignOut == nil
  }

  var body: some View {
    NavigationStack(path: $path) {
      WelcomePage(firstVisit: offersSample) {
        VStack(alignment: .leading, spacing: AppSpacing.compact) {
          Text("Server address").font(AppType.control)
          HStack(spacing: AppSpacing.detail) {
            TextField("Server address", text: $address, prompt: Text("https://jellyfin.example.org"))
              .textContentType(.URL).keyboardType(.URL).autocorrectionDisabled()
              .textInputAutocapitalization(.never).focused($editingAddress)
              .submitLabel(.continue).onSubmit(beginCheck)
              .signInInput { editingAddress = true }
              .accessibilityIdentifier("sign-in-server")
            SignInForward(
              title: checking == nil ? "Continue" : "Checking server…", busy: checking != nil,
              action: beginCheck
            )
            .disabled(!mayContinue).accessibilityIdentifier("sign-in-continue")
          }
          .padding(.trailing, AppSpacing.inset).padding(.vertical, 3)
          .signInFieldSurface(focused: editingAddress)
          if let problem {
            Text(problem).foregroundStyle(AppColor.supporting).accessibilityIdentifier(
              "sign-in-server-error")
          } else if server?.url.scheme == "http" {
            Text("Enter your server’s HTTPS address.").font(AppType.notice).foregroundStyle(AppColor.supporting)
              .accessibilityIdentifier("sign-in-insecure-address")
          } else if !address.isEmpty && server == nil && !editingAddress {
            Text("Use the full HTTPS address, including any path before /web.").font(AppType.notice)
              .foregroundStyle(AppColor.supporting)
          }
        }
        DisclosureGroup("Where do I find this?") {
          Text(
            "In Jukebox on a signed-in device, tap your profile and choose Connection details in Settings. In a browser, use the HTTPS address before /web, including any path such as /jellyfin. If someone invited you, ask them for the address."
          )
          .signInHelp()
        }
        .font(.subheadline.weight(.medium)).frame(minHeight: AppSize.target)
        if !store.connections.isEmpty { savedAccounts }
        if offersSample {
          VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.bottom, AppSpacing.block)
            Button {
              editingAddress = false
              sampling = true
            } label: {
              HStack(spacing: AppSpacing.inset) {
                Text("Explore a sample library")
                Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
              }.font(AppType.section).frame(minHeight: AppSize.target)
            }.accessibilityIdentifier("sign-in-sample")
            Text("Try the controls without an account. Sample music is muted.").signInHelp()
          }
          .padding(.top, AppSpacing.roomy)
          .disabled(store.busy || checking != nil || store.pendingSignOut != nil)
        }
      }
      .fullScreenCover(isPresented: $sampling) {
        SampleLibrary(source: fixture.source)
      }
      .onChange(of: address) {
        checking = nil
        problem = nil
      }
      .task(id: checking) {
        guard let checking else { return }
        do {
          let codes = try await store.signInCodeAvailability(on: checking)
          try Task.checkCancellation()
          guard self.checking == checking, self.server == checking, path.isEmpty else { return }
          self.checking = nil
          path.append(
            codes == false ? .password(checking, codesDisabled: true) : .methods(checking))
        } catch {
          guard !Task.isCancelled, self.checking == checking else { return }
          self.checking = nil
          problem = QuickConnectError.message(for: error)
        }
      }
      .navigationDestination(for: SignInDestination.self) { destination in
        switch destination {
        case .methods(let server):
          SignInMethods(server: server, showCode: { path.append(.code(server)) }) {
            path.append(.password(server, codesDisabled: false))
          }.disabled(store.busy || store.pendingSignOut != nil)
        case .password(let server, let disabled):
          PasswordSignIn(store: store, server: server, codesDisabled: disabled, username: $username)
        case .code(let server):
          QuickConnectSignIn(store: store, server: server) { disabled in
            guard path.last == .code(server) else { return }
            path[path.count - 1] = .password(server, codesDisabled: disabled)
          }
        }
      }
    }
    .sheet(item: $selectedConnection) { saved in
      SettingsDetailSheet { ConnectionDetails(store: store, connection: saved) }
    }
  }

  private func beginCheck() {
    if server?.url.scheme != "https" {
      editingAddress = false
      problem = "Enter the HTTPS address of your Jellyfin server."
      return
    }
    guard mayContinue, let server else { return }
    editingAddress = false
    problem = nil
    checking = server
  }

  private var savedAccounts: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      Text("Saved accounts").font(AppType.section)
      ForEach(store.connections) { connection in
        HStack {
          Button {
            if connection.server.url.scheme == "http" {
              address = connection.server.url.absoluteString
              username = connection.username
              editingAddress = true
            } else {
              Task { await store.activate(connection) }
            }
          } label: {
            Label {
              VStack(alignment: .leading, spacing: AppSpacing.hair) {
                Text(verbatim: connection.username)
                Text(verbatim: connection.server.url.absoluteString).font(AppType.notice)
                  .foregroundStyle(AppColor.supporting)
              }
            } icon: {
              Image(systemName: "person.crop.circle")
            }
            .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
            .contentShape(.rect)
          }
          .accessibilityLabel(Text(verbatim: connection.username))
          .accessibilityValue(Text(verbatim: connection.server.url.absoluteString))
          Button {
            selectedConnection = connection
          } label: {
            Image(systemName: AppSymbol.information).frame(
              minWidth: AppSize.target, minHeight: AppSize.target)
          }
          .accessibilityLabel("Connection details for \(connection.username)")
          .accessibilityValue(Text(verbatim: connection.server.url.absoluteString))
        }
      }
    }.disabled(store.busy || checking != nil)
  }
}

extension Connection {
  var localRemovalWarning: LocalizedStringKey {
    "\(username) · \(server.url.absoluteString)\n\nThis removes the saved sign-in, downloads, bookmarks, reading lists, queue, listening history and account preferences from this device. Your Jellyfin library stays intact."
  }
}

struct ConnectionDetails: View {
  let store: PlayerStore
  let connection: Connection
  @Environment(\.dismiss) private var dismiss
  @State private var serverInfo: JellyfinServerInfo?
  @State private var confirmingRemoval = false
  @State private var actionError: String?
  @State private var reportNotice: String?
  private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
  private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
  private var isCurrent: Bool { store.active?.id == connection.id }
  private var removeTitle: LocalizedStringKey {
    UIDevice.current.userInterfaceIdiom == .pad
      ? "Remove from this iPad" : "Remove from this iPhone"
  }
  private var selectedMusicLibrary: MusicLibrary? {
    guard isCurrent, let browser = store.browser, browser.metadataIsCurrent else { return nil }
    return browser.libraries.first { $0.id == browser.libraryID }
  }
  #if DEBUG
    @State private var captureState = TransportCapture.State.idle
    @State private var captureNotice = ""
    @Environment(\.scenePhase) private var capturePhase
  #endif
  var body: some View {
    Form {
      Section {
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(verbatim: connection.username).font(AppType.identity)
            .accessibilityIdentifier("connection-username")
          Text(isCurrent ? "Current account" : "Saved on this device")
            .font(AppType.notice).foregroundStyle(AppColor.supporting)
        }
        if let info = serverInfo ?? connection.serverInfo {
          LabeledContent(info.name ?? "Jellyfin") {
            Text(verbatim: info.version).monospacedDigit()
          }
        }
        HStack(spacing: AppSpacing.compact) {
          VStack(alignment: .leading, spacing: AppSpacing.detail) {
            Text("Server address").font(AppType.primary)
            Text(verbatim: connection.server.url.absoluteString)
              .font(AppType.primary).foregroundStyle(AppColor.supporting)
              .environment(\.layoutDirection, .leftToRight)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("connection-server-address")
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            UIPasteboard.general.string = connection.server.url.absoluteString
          } label: {
            PageActionLabel(title: "Copy server address", symbol: "doc.on.doc")
          }.buttonStyle(.borderless)
        }
        if let library = selectedMusicLibrary {
          LabeledContent("Music library") { Text(verbatim: library.title) }
        }
      } footer: {
        if !connection.server.supportsCredentials {
          Text("This saved address uses HTTP. Use your server’s HTTPS address to sign in.")
        } else if serverInfo == nil, connection.serverInfo != nil {
          Text("Server information from the last sign-in.")
        }
      }.themeRow()
      if !isCurrent {
        Section {
          if connection.server.supportsCredentials {
            Button("Switch to this account", systemImage: "arrow.triangle.2.circlepath") {
              Task {
                actionError = nil
                await store.activate(connection)
                if isCurrent || !store.connections.contains(where: { $0.id == connection.id }) {
                  dismiss()
                } else if let error = store.error {
                  actionError = error
                  store.dismissError()
                }
              }
            }
          }
          Button(role: .destructive) {
            confirmingRemoval = true
          } label: {
            Label(removeTitle, systemImage: "trash")
          }
          .accessibilityIdentifier("remove-saved-connection")
          if let actionError {
            Text(actionError).font(AppType.notice).foregroundStyle(AppColor.supporting)
              .accessibilityIdentifier("connection-action-error")
          }
        }.disabled(store.busy || store.pendingSignOut != nil).themeRow()
      }
      Section("About") {
        LabeledContent("Jukebox") {
          Text(verbatim: "\(version) (\(build))").monospacedDigit()
            .accessibilityIdentifier("app-build-marker")
        }
        DisclosureGroup("Jellyfin user ID") {
          Text(verbatim: connection.userID).font(AppType.notice.monospaced()).textSelection(.enabled)
        }
      }.themeRow()
      if isCurrent {
        Section {
          Button("Copy playback report", systemImage: "doc.on.doc") {
            guard let report = store.playbackReport(for: connection.id, build: Int(build) ?? 0)
            else {
              reportNotice = "Play a song on this device first."
              return
            }
            UIPasteboard.general.setItems(
              [[UTType.utf8PlainText.identifier: report]],
              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
            reportNotice = "Copied for 10 minutes on this device."
          }.accessibilityIdentifier("copy-playback-report")
        } footer: {
          Text(reportNotice ?? "Includes recent timing and the latest error, if any. Excludes song names and account details.")
        }.themeRow()
      }
      #if DEBUG
        if isCurrent {
          Section {
            Text("State: " + captureState.rawValue).accessibilityIdentifier("transport-state")
            Button("Start capture") {
              TransportCapture.shared.start(policyBits: TransportCapture.bundledPolicyBits())
              captureState = .recording
              captureNotice = ""
            }.accessibilityIdentifier("transport-start")
            Button("Copy request capture") {
              let capture = TransportCapture.shared
              if let snapshot = capture.export() {
                capture.withCurrentExport(snapshot) {
                  UIPasteboard.general.string = snapshot.text
                  captureNotice = "Copied numeric diagnostics."
                }
              }
              captureState = capture.currentState()
            }.disabled(captureState == .idle || captureState == .expired)
              .accessibilityIdentifier("transport-copy")
            Button("Stop and Clear", role: .destructive) {
              TransportCapture.shared.clear()
              captureState = .idle
              captureNotice = "Capture cleared."
            }.accessibilityIdentifier("transport-clear")
            if !captureNotice.isEmpty { Text(captureNotice) }
          } header: {
            Text("Debug track preparation capture")
          } footer: {
            Text(
              "Start, reproduce a track start or switch, then return here and Copy before Stop and Clear. Captures current/successor preparation only, not general browsing or sign-in. Memory only: up to 32 completed requests and 90 seconds. No addresses, accounts, music identities, credentials or response contents. Starting makes no request. Account or Music-library changes clear the capture; expiry discards it."
            )
          }
          .themeRow()
          .onAppear { captureState = TransportCapture.shared.currentState() }
          .onChange(of: capturePhase) { _, phase in
            if phase == .active { captureState = TransportCapture.shared.currentState() }
          }
        }
      #endif
    }.modifier(MusicFormSurface())
      .navigationTitle("Connection details")
      .pageHeader()
      .task(id: connection.id) {
        guard isCurrent, !store.isFixture else { return }
        serverInfo = try? await store.serverInfo(for: connection)
      }
      .alert("Remove this saved connection?", isPresented: $confirmingRemoval) {
        Button("Remove", role: .destructive) {
          Task {
            do {
              try await store.removeSavedConnection(connection)
              dismiss()
            } catch {
              actionError =
                "Some saved data couldn’t be removed. Try removing this connection again."
            }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(connection.localRemovalWarning)
      }
  }
}
