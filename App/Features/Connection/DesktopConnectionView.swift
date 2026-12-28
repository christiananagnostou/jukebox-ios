import AVFoundation
import SwiftUI
import VisionKit

struct DesktopMonitor: View {
  let desktop: LinkedDesktop
  let store: PlayerStore

  var body: some View {
    Color.clear.allowsHitTesting(false)
      .task(id: desktop.pairing != nil) { await desktop.monitor(store) }
  }
}

struct DesktopConnectionView: View {
  enum Context {
    case player, listening, settings((() -> Void)?)
  }

  let context: Context
  let desktop: LinkedDesktop
  let store: PlayerStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var invitation: DesktopInvitation?
  @State private var scanner = false
  @State private var includeHistory = true
  @State private var inputError: String?
  @State private var confirmDisconnect = false
  @State private var height: CGFloat = 260

  init(desktop: LinkedDesktop, store: PlayerStore, context: Context = .player, invitation: DesktopInvitation? = nil) {
    self.context = context
    self.desktop = desktop
    self.store = store
    _invitation = State(initialValue: invitation)
  }

  var body: some View {
    Group {
      if case .settings = context {
        content
          .navigationTitle("Playback devices").pageHeader()
          .toolbar {
            if desktop.phase.showsDevices {
              ToolbarItem(placement: .topBarTrailing) { deviceOptions }
            }
          }
          .navigationDestination(isPresented: $scanner) { scannerView }
      } else {
        content
          .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
          .presentationDragIndicator(.visible)
          .sheet(isPresented: $scanner) {
            NavigationStack {
              scannerView.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                  Button("Cancel", systemImage: AppSymbol.close) { scanner = false }.labelStyle(.iconOnly)
                }
              }
            }
          }
      }
    }
    .tint(AppColor.tint)
    .onDisappear { desktop.clearActivity() }
    .alert("Unpair this Mac?", isPresented: $confirmDisconnect) {
      Button("Unpair", role: .destructive) { Task { await desktop.disconnect() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Playback sharing will stop and this device will remove the Mac’s saved listening history.")
    }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.block) {
        if case .settings = context {
          if !desktop.phase.showsDevices { heading }
        } else {
          header
        }
        if let issue = inputError ?? desktop.message, invitation == nil { notice(issue) }
        switch desktop.phase {
        case .initial:
          Skeleton(radius: AppRadius.feature).frame(height: AppSize.devicePlaceholder)
        case .locked:
          retry { await desktop.restore(catalog: store.transferCatalog) }
        case .retired, .unpaired, .pairing:
          if let invitation { review(invitation) } else { start }
        case .paired, .removing:
          outputs
          switch context {
          case .player: EmptyView()
          case .listening, .settings:
            ListeningPreferences(store: store, desktop: desktop)
            if case .settings(let open?) = context {
              Button(action: open) {
                HStack {
                  Label("View listening", systemImage: "chart.bar.fill").font(AppType.control)
                  Spacer()
                  Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
                }
                .padding(.horizontal, AppSpacing.block).frame(minHeight: AppSize.sheetTarget)
                .themePanel().contentShape(.rect)
              }.buttonStyle(.plain).accessibilityIdentifier("view-listening")
            }
          }
        }
        if case .player = context, !store.macSelected, invitation == nil {
          PlayerRoute(fullWidth: true)
        }
      }
      .pagePadding().padding(.vertical, AppSpacing.block)
      .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
        if case .settings = context { return }
        height = $0
      }
    }
    .id(desktop.phase.showsDevices)
    .scrollBounceBehavior(.basedOnSize)
    .themeCanvas()
  }

  private var scannerView: some View {
    PairingScanner { result in
      scanner = false
      if let result { reviewLink(result) }
      else { inputError = "Camera unavailable. Paste a pairing link instead." }
    }
    .navigationTitle("Scan QR code").pageHeader()
  }

  private var heading: some View {
    Text(desktop.phase.showsDevices ? "Playback devices" : "Pair a Mac")
      .font(AppType.identity).accessibilityAddTraits(.isHeader)
  }

  private var deviceOptions: some View {
    Menu {
      Button("Unpair Mac", systemImage: "link.badge.minus", role: .destructive) {
        confirmDisconnect = true
      }
    } label: {
      Image(systemName: AppSymbol.more).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: AppSize.target, height: AppSize.target)
        .contentShape(.circle)
    }
    .accessibilityLabel("Device options")
    .disabled(!desktop.canSelect)
  }

  private var header: some View {
    HStack(spacing: AppSpacing.compact) {
      heading
      Spacer(minLength: 0)
      if desktop.phase.showsDevices { deviceOptions }
      MusicSheetClose(title: "Done", symbol: AppSymbol.close, identifier: "close-devices")
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .controlGlass(in: .circle, interactive: true)
    }
    .font(AppType.section)
  }

  private var start: some View {
    VStack(spacing: AppSpacing.group) {
      VStack(alignment: .leading, spacing: AppSpacing.detail) {
        Text("On your Mac, choose **Playback devices → Pair iPhone**.")
        if inputError == nil && desktop.message == nil {
          Text("Use the same Jellyfin account on both devices.")
        }
      }
      .font(AppType.primary).foregroundStyle(AppColor.supporting)
      .frame(maxWidth: .infinity, alignment: .leading)
      primary("Scan QR code", symbol: "qrcode.viewfinder", action: scan)
        .accessibilityIdentifier("desktop-scan")
      let pasteLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: AppSpacing.compact))
        : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
      pasteLayout {
        Text("Copied a pairing link?").font(AppType.primary).foregroundStyle(AppColor.supporting)
        PasteButton(payloadType: String.self) { items in reviewLink(items.first ?? "") }
          .labelStyle(.titleOnly).tint(AppColor.tint).controlSize(.large)
          .accessibilityLabel("Paste pairing link")
          .accessibilityIdentifier("desktop-paste")
      }
    }
    .disabled(desktop.phase == .pairing)
  }

  private func scan() {
    inputError = nil
    #if DEBUG
      if store.isFixture {
        reviewLink(DesktopFixture.invitation)
        return
      }
    #endif
    Task {
      guard DataScannerViewController.isSupported,
        await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable else {
        inputError = "Camera unavailable. Allow camera access in Settings or paste a pairing link."
        return
      }
      scanner = true
    }
  }

  private func reviewLink(_ text: String) {
    invitation = DesktopInvitation(text)
    inputError = invitation == nil ? "Use a new pairing link from Jukebox on your Mac." : nil
  }

  private func review(_ link: DesktopInvitation) -> some View {
    let pairing = desktop.phase == .pairing
    let host = link.origin.host(percentEncoded: true) ?? link.origin.absoluteString
    let address = host + (link.origin.port.map { ":\($0)" } ?? "")
    return VStack(spacing: AppSpacing.group) {
      VStack(spacing: AppSpacing.compact) {
        Image(systemName: "laptopcomputer").font(.largeTitle).accessibilityHidden(true)
        Text(verbatim: address).font(AppType.section)
          .fontWidth(typeSize.isAccessibilitySize ? .condensed : .standard)
          .environment(\.layoutDirection, .leftToRight)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("desktop-host")
        Text("Check this address on your Mac. Both devices will see your queue and control Jellyfin playback.")
          .font(AppType.primary).foregroundStyle(AppColor.supporting)
      }
      .multilineTextAlignment(.center)
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        Text("Pairing syncs daily listening totals. Include songs for combined rankings.").font(AppType.primary)
        SongHistoryChoice(enabled: $includeHistory)
        Text("When on, devices share up to a year of Jellyfin song IDs, dates, plays and listening time. Local files stay on your Mac.")
          .font(AppType.notice).foregroundStyle(AppColor.supporting)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(AppSpacing.group)
      .themePanel()
      primary(pairing ? "Pairing…" : "Pair", symbol: "link") {
        Task { [includeHistory] in
          await desktop.pair(link, catalog: store.transferCatalog, shareRankings: includeHistory)
          invitation = nil
        }
      }
      .accessibilityIdentifier("desktop-pair")
      Button("Start over") { invitation = nil }
        .font(AppType.control).frame(minHeight: AppSize.target)
    }
    .disabled(pairing)
  }

  private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      ViewThatFits(in: .horizontal) {
        Label(title, systemImage: symbol).fixedSize()
        Text(title).multilineTextAlignment(.center)
      }
      .font(AppType.section).padding(.vertical, AppSpacing.detail).frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(AppColor.onTint)
  }

  private func retry(_ attempt: @escaping @MainActor () async -> Void) -> some View {
    Button("Try again", systemImage: "arrow.clockwise") { Task { await attempt() } }
      .font(AppType.control).frame(minHeight: AppSize.target)
  }

  private func notice(_ text: String) -> some View {
    Label {
      Text(verbatim: text).font(AppType.primary).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: "exclamationmark.circle.fill").foregroundStyle(AppColor.warning)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(AppSpacing.group).themePanel(radius: AppRadius.feature)
    .accessibilityElement(children: .combine).accessibilityIdentifier("desktop-notice")
  }

  @ViewBuilder private var outputs: some View {
    VStack(spacing: AppSpacing.detail) {
      output(.phone, name: LocalPlaybackDevice.name, symbol: LocalPlaybackDevice.symbol)
      output(.desktop, name: desktop.deviceName ?? "Mac", symbol: "laptopcomputer")
    }
    if case .offline = desktop.feed {
      if desktop.message == nil { notice("Mac offline. Open Jukebox on your Mac to reconnect.") }
      retry { await desktop.refresh(player: store) }
    }
    switch desktop.activity {
    case .limited(let review):
      notice("Only the current song and the next \(review.next.count) songs can move. The rest stay on the original device.")
      primary("Move \(review.next.count + 1) songs", symbol: "arrow.right") {
        Task { await desktop.transfer(review.direction, player: store, accepting: review) }
      }
      Button("Cancel", role: .cancel) { desktop.clearActivity() }
        .frame(maxWidth: .infinity, minHeight: AppSize.target)
    case .failed(let reason):
      notice(reason)
    default: EmptyView()
    }
  }

  private func output(_ device: PlaybackOutput, name: String, symbol: String) -> some View {
    let selected = desktop.remote.output == device
    let unavailable = device == .desktop && desktop.access == nil
    let moving = !selected && desktop.busy && desktop.activity != .command
    let indicator: (symbol: String, value: String)?
    if moving {
      indicator = ("ellipsis", "Switching")
    } else if unavailable {
      indicator = desktop.feed == .waiting ? ("ellipsis", "Connecting") : ("minus.circle", "Unavailable")
    } else if selected {
      indicator = store.outputRequested ? ("waveform", "Playing") : ("checkmark", "")
    } else {
      indicator = nil
    }
    return Button {
      if selected { dismiss(); return }
      let access = desktop.access
      let occurrence = store.outputEntry?.id
      Task {
        guard desktop.access == access, store.outputEntry?.id == occurrence else { return }
        await desktop.select(device, player: store)
        if desktop.remote.output == device, desktop.pairing != nil { dismiss() }
      }
    } label: {
      HStack(spacing: AppSpacing.group) {
        Image(systemName: symbol).font(.title2).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .frame(width: AppSize.accessory)
        Text(verbatim: name).font(selected ? AppType.section : AppType.body)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        if let indicator {
          MusicTransportSymbol(name: indicator.symbol, size: AppSymbol.navigationSize)
        }
      }
      .padding(AppSpacing.group)
      .frame(minHeight: AppSize.mediaRow)
      .foregroundStyle(selected ? AppColor.foreground : AppColor.supporting)
      .background(selected ? AppColor.quiet : .clear, in: .rect(cornerRadius: AppRadius.feature))
      .contentShape(.rect)
    }
    .buttonStyle(MusicButtonStyle(radius: 18))
    .disabled(unavailable || !desktop.canSelect)
    .accessibilityLabel(name)
    .accessibilityValue(indicator?.value ?? "")
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("output-" + device.rawValue)
  }
}

private struct PairingScanner: UIViewControllerRepresentable {
  let result: (String?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(result) }

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let controller = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
      recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
      isHighlightingEnabled: true)
    controller.delegate = context.coordinator
    Task { @MainActor in
      do { try controller.startScanning() } catch { context.coordinator.finish(nil) }
    }
    return controller
  }

  func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

  static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
    controller.stopScanning()
    controller.delegate = nil
  }

  @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    private var result: ((String?) -> Void)?
    init(_ result: @escaping (String?) -> Void) { self.result = result }

    func finish(_ value: String?) {
      result?(value)
      result = nil
    }

    func dataScanner(
      _ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      for case .barcode(let barcode) in addedItems {
        if let value = barcode.payloadStringValue, DesktopInvitation(value) != nil {
          dataScanner.stopScanning()
          finish(value)
          return
        }
      }
    }

    func dataScanner(
      _ dataScanner: DataScannerViewController,
      becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
    ) { finish(nil) }
  }
}
