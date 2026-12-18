import AVFoundation
import SwiftUI
import VisionKit

struct DesktopMonitor: View {
  let desktop: LinkedDesktop
  let store: PlayerStore

  var body: some View {
    Color.clear.allowsHitTesting(false)
      .task(id: desktop.phase) {
        if desktop.phase == .initial {
          await desktop.restore(catalog: store.transferCatalog)
          return
        }
        while desktop.phase == .paired && !Task.isCancelled {
          await desktop.refresh(player: store)
          let delay: Duration
          switch desktop.feed {
          case .offline: delay = .seconds(12)
          default: delay = .seconds(2)
          }
          do { try await Task.sleep(for: delay) } catch { return }
        }
      }
  }
}

struct DesktopConnectionView: View {
  let desktop: LinkedDesktop
  let store: PlayerStore
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var invitation: DesktopInvitation?
  @State private var scanner = false
  @State private var inputError: String?
  @State private var confirmDisconnect = false
  @State private var height: CGFloat = 260

  init(desktop: LinkedDesktop, store: PlayerStore, invitation: DesktopInvitation? = nil) {
    self.desktop = desktop
    self.store = store
    _invitation = State(initialValue: invitation)
  }

  private var paired: Bool { desktop.phase == .paired || desktop.phase == .removing }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        header
        if let issue = inputError ?? desktop.message, invitation == nil { notice(issue) }
        switch desktop.phase {
        case .initial:
          MusicSkeleton(radius: 16).frame(height: 112)
        case .locked:
          retry { await desktop.restore(catalog: store.transferCatalog) }
        case .unpaired, .pairing:
          if let invitation { review(invitation) } else { start }
        case .paired, .removing:
          outputs
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 24)
      .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { height = $0 }
    }
    .scrollBounceBehavior(.basedOnSize)
    .tint(MusicUI.tint)
    .presentationBackground(MusicUI.canvas)
    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
    .presentationDragIndicator(.visible)
    .onDisappear { desktop.clearMove() }
    .sheet(isPresented: $scanner) {
      NavigationStack {
        PairingScanner { result in
          scanner = false
          if let result { reviewLink(result) }
          else { inputError = "Camera unavailable. Paste a pairing link instead." }
        }
        .navigationTitle("Scan QR code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { scanner = false } }
        }
      }
    }
    .alert("Unpair this Mac?", isPresented: $confirmDisconnect) {
      Button("Unpair", role: .destructive) { Task { await desktop.disconnect() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("The two devices will stop sharing playback controls. You can pair them again anytime.")
    }
  }

  private var header: some View {
    HStack(spacing: 8) {
      Text(paired ? "Playback devices" : "Pair a Mac")
        .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      if paired {
        Menu {
          Button("Unpair Mac", systemImage: "link.badge.minus", role: .destructive) {
            confirmDisconnect = true
          }
        } label: {
          Image(systemName: "ellipsis").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: MusicUI.target, height: MusicUI.target)
            .contentShape(.circle)
        }
        .accessibilityLabel("Device options")
        .disabled(desktop.move.busy || desktop.commandBusy || desktop.phase == .removing)
      }
      MusicSheetClose(title: "Done", symbol: "xmark", identifier: "close-devices")
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .glassEffect(.regular.interactive(), in: .circle)
    }
    .font(.body.weight(.semibold))
  }

  private var start: some View {
    VStack(spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text("On your Mac, choose **Playback devices → Pair iPhone**.")
        if inputError == nil && desktop.message == nil {
          Text("Use the same Jellyfin account on both devices.")
        }
      }
      .font(MusicType.primary).foregroundStyle(MusicUI.supporting)
      .frame(maxWidth: .infinity, alignment: .leading)
      primary("Scan QR code", symbol: "qrcode.viewfinder", action: scan)
        .accessibilityIdentifier("desktop-scan")
      let pasteLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8))
        : AnyLayout(HStackLayout(spacing: 10))
      pasteLayout {
        Text("Copied a pairing link?").font(MusicType.primary).foregroundStyle(.secondary)
        PasteButton(payloadType: String.self) { items in reviewLink(items.first ?? "") }
          .labelStyle(.titleOnly).tint(MusicUI.tint).controlSize(.large)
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
    return VStack(spacing: 14) {
      VStack(spacing: 6) {
        Image(systemName: "laptopcomputer").font(.largeTitle).accessibilityHidden(true)
        Text(verbatim: address).font(.headline)
          .fontWidth(typeSize.isAccessibilitySize ? .condensed : .standard)
          .environment(\.layoutDirection, .leftToRight)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("desktop-host")
        Text("Check this address on your Mac. Both devices will see your queue and control Jellyfin playback.")
          .font(MusicType.primary).foregroundStyle(MusicUI.supporting)
      }
      .multilineTextAlignment(.center)
      primary(pairing ? "Pairing…" : "Pair", symbol: "link") {
        Task {
          await desktop.pair(link, catalog: store.transferCatalog)
          invitation = nil
        }
      }
      .accessibilityIdentifier("desktop-pair")
      Button("Start over") { invitation = nil }
        .font(MusicType.control).frame(minHeight: MusicUI.target)
    }
    .disabled(pairing)
  }

  private func primary(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      ViewThatFits(in: .horizontal) {
        Label(title, systemImage: symbol).fixedSize()
        Text(title).multilineTextAlignment(.center)
      }
      .font(.headline).padding(.vertical, 3).frame(maxWidth: .infinity)
    }
    .buttonStyle(.glassProminent).controlSize(.large).foregroundStyle(MusicUI.onTint)
  }

  private func retry(_ attempt: @escaping @MainActor () async -> Void) -> some View {
    Button("Try again", systemImage: "arrow.clockwise") { Task { await attempt() } }
      .font(MusicType.control).frame(minHeight: MusicUI.target)
  }

  private func notice(_ text: String) -> some View {
    Label {
      Text(verbatim: text).font(MusicType.primary).fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14).background(MusicUI.panel, in: .rect(cornerRadius: 16))
    .accessibilityElement(children: .combine).accessibilityIdentifier("desktop-notice")
  }

  @ViewBuilder private var outputs: some View {
    VStack(spacing: 4) {
      output(.phone, name: "This iPhone", symbol: "iphone")
      output(.desktop, name: desktop.deviceName ?? "Mac", symbol: "laptopcomputer")
    }
    if case .offline = desktop.feed {
      if desktop.message == nil { notice("Mac unavailable. Check your private network and open Jukebox on your Mac.") }
      retry { await desktop.refresh(player: store) }
    }
    switch desktop.move {
    case .limited(let review):
      notice("Only the current song and the next \(review.next.count) songs can move. The rest stay on the original device.")
      primary("Move \(review.next.count + 1) songs", symbol: "arrow.right") {
        Task { await desktop.transfer(review.direction, player: store, accepting: review) }
      }
      Button("Cancel", role: .cancel) { desktop.clearMove() }
        .frame(maxWidth: .infinity, minHeight: MusicUI.target)
    case .failed(let reason):
      notice(reason)
    default: EmptyView()
    }
  }

  private func output(_ device: PlaybackOutput, name: String, symbol: String) -> some View {
    let selected = desktop.remote.output == device
    let unavailable = device == .desktop && desktop.access == nil
    let moving = !selected && (desktop.move.busy || desktop.commandBusy)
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
        if desktop.remote.output == device, desktop.phase == .paired { dismiss() }
      }
    } label: {
      HStack(spacing: 14) {
        Image(systemName: symbol).font(.title2).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .frame(width: 32)
        Text(verbatim: name).font(.body.weight(selected ? .semibold : .regular))
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
        if let indicator {
          MusicTransportSymbol(name: indicator.symbol, size: 19)
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 12)
      .frame(minHeight: 60)
      .foregroundStyle(selected ? Color.primary : MusicUI.supporting)
      .background(selected ? MusicUI.quiet : .clear, in: .rect(cornerRadius: 18))
      .contentShape(.rect)
    }
    .buttonStyle(MusicButtonStyle(radius: 18))
    .disabled(unavailable || desktop.move.busy || desktop.commandBusy || desktop.phase == .removing)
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
