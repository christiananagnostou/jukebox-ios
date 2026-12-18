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
  @State private var link = ""
  @State private var scanner = false
  @State private var scanError: String?
  @State private var confirmDisconnect = false
  @FocusState private var editingLink: Bool

  var body: some View {
    NavigationStack {
      List {
        if let message = desktop.message {
          Text(verbatim: message).font(.callout).foregroundStyle(.secondary)
        }
        switch desktop.phase {
        case .initial:
          MusicSkeleton(radius: 12).frame(height: 88)
        case .locked:
          Button("Try again") { Task { await desktop.restore(catalog: store.transferCatalog) } }
        case .unpaired, .pairing:
          invitation
        case .paired, .removing:
          connection
        }
      }
      .scrollContentBackground(.hidden)
      .background(MusicUI.canvas)
      .navigationTitle(desktop.phase == .paired ? "Playback devices" : "Pair a Mac")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        if desktop.phase == .paired {
          ToolbarItem(placement: .topBarLeading) {
            Menu("Device options", systemImage: "ellipsis") {
              Button("Unpair Mac", systemImage: "link.badge.minus", role: .destructive) {
                confirmDisconnect = true
              }
            }.disabled(desktop.move.busy || desktop.commandBusy)
          }
        }
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
    .tint(MusicUI.tint)
    .presentationDetents(desktop.phase == .paired ? [.medium, .large] : [.large])
    .presentationDragIndicator(.visible)
    .onDisappear { desktop.clearMove() }
    .sheet(isPresented: $scanner) {
      NavigationStack {
        PairingScanner { result in
          scanner = false
          if let result { link = result }
          else { scanError = "Camera unavailable. Paste the pairing link instead." }
        }
        .navigationTitle("Scan Desktop code")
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

  @ViewBuilder private var invitation: some View {
    Section {
      VStack(spacing: MusicUI.group) {
        Image(systemName: "desktopcomputer.and.macbook")
          .font(.largeTitle).accessibilityHidden(true)
        Text("One player, two devices").font(MusicType.identity)
        Text("Sign in to the same Jellyfin account on both devices. On your Mac, open **Playback devices** and choose **Pair iPhone**.")
          .font(.subheadline).foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.center).frame(maxWidth: .infinity)
      .padding(.vertical, 12)
      .listRowBackground(Color.clear)
    }
    Section {
      if DataScannerViewController.isSupported {
        Button("Scan QR code", systemImage: "qrcode.viewfinder") {
          Task {
            scanError = nil
            if await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable {
              scanner = true
            } else {
              scanError = "Allow camera access in Settings or paste the pairing link."
            }
          }
        }
      }
      SecureField("Paste pairing link", text: $link)
        .textContentType(.oneTimeCode)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .focused($editingLink).submitLabel(.done)
        .accessibilityIdentifier("desktop-invitation")
        .onChange(of: link) {
          scanError = nil
          if DesktopInvitation(link) != nil { editingLink = false }
        }
    } footer: {
      if let scanError { Text(verbatim: scanError) }
      else if !link.isEmpty && DesktopInvitation(link) == nil {
        Text("Use the complete pairing link from Jukebox Desktop.")
      } else if link.isEmpty {
        Text("Scan or paste within two minutes. Keep both devices on the same private network.")
      }
    }
    .disabled(desktop.phase == .pairing)
    if let invitation = DesktopInvitation(link) {
      Section {
        Label {
          Text(verbatim: invitation.origin.absoluteString).textSelection(.enabled)
        } icon: { Image(systemName: "lock") }
        Button(desktop.phase == .pairing ? "Pairing…" : "Pair") {
          Task {
            await desktop.pair(invitation, catalog: store.transferCatalog)
            link = ""
          }
        }
        .disabled(desktop.phase == .pairing)
      } footer: {
        Text("Check the address on your Mac. Pairing lets both devices see your Jellyfin queue, control playback and move music between them. Your password stays private.")
      }
    }
  }

  @ViewBuilder private var connection: some View {
    Section {
      output(.phone, name: "This iPhone", symbol: "iphone")
      output(.desktop, name: desktop.deviceName ?? "Mac", symbol: "laptopcomputer")
    } footer: {
      if case .offline = desktop.feed, desktop.message == nil {
        Text("Mac unavailable. Open Jukebox on your Mac and check your private network.")
      }
    }
    if case .offline = desktop.feed {
      Button("Try again") { Task { await desktop.refresh(player: store) } }
    }
    switch desktop.move {
    case .limited(let review):
      Section {
        Button("Move \(review.next.count + 1) songs") {
          Task { await desktop.transfer(review.direction, player: store, accepting: review) }
        }
        Button("Cancel", role: .cancel) { desktop.clearMove() }
      } header: {
        Text("Only part of this queue can move")
      } footer: {
        Text("The current song and the next \(review.next.count) songs will move. The rest stay on the original device.")
      }
    case .failed(let reason):
      Text(verbatim: reason).font(.callout).foregroundStyle(.secondary)
    default: EmptyView()
    }
  }

  private func output(_ device: PlaybackOutput, name: String, symbol: String) -> some View {
    let selected = desktop.remote.output == device
    let unavailable = device == .desktop && desktop.access == nil
    let moving = !selected && (desktop.move.busy || desktop.commandBusy)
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
        Image(systemName: symbol).font(.title2).frame(width: 32)
        VStack(alignment: .leading, spacing: 3) {
          Text(verbatim: name).font(.body.weight(.medium))
          if moving {
            Text("Switching…").font(.subheadline).foregroundStyle(.secondary)
          } else if selected && store.outputRequested {
            Text("Playing here").font(.subheadline).foregroundStyle(.secondary)
          } else if unavailable {
            Text(desktop.feed == .waiting ? "Connecting…" : "Unavailable")
              .font(.subheadline).foregroundStyle(.secondary)
          }
        }
        Spacer()
        if selected { Image(systemName: "checkmark").fontWeight(.semibold) }
      }
      .frame(minHeight: 52)
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(unavailable || desktop.move.busy || desktop.commandBusy)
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
