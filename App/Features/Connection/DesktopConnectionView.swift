import AVFoundation
import SwiftUI
import VisionKit

struct DesktopMonitor: View {
  let desktop: LinkedDesktop

  var body: some View {
    Color.clear.allowsHitTesting(false)
      .task(id: desktop.phase) {
        if desktop.phase == .initial {
          await desktop.restore()
          return
        }
        while desktop.phase == .paired && !Task.isCancelled {
          await desktop.refresh()
          let delay: Duration
          switch desktop.feed {
          case .playback(.active): delay = .seconds(5)
          case .offline: delay = .seconds(30)
          default: delay = .seconds(12)
          }
          do { try await Task.sleep(for: delay) } catch { return }
        }
      }
  }
}

struct DesktopConnectionView: View {
  let desktop: LinkedDesktop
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
          Button("Try again") { Task { await desktop.restore() } }
        case .unpaired, .pairing:
          invitation
        case .paired, .removing:
          connection
        }
      }
      .scrollContentBackground(.hidden)
      .background(MusicUI.canvas)
      .navigationTitle("Jukebox Desktop")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
    .tint(MusicUI.tint)
    .task { await desktop.restore() }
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
    .alert("Disconnect Desktop?", isPresented: $confirmDisconnect) {
      Button("Disconnect", role: .destructive) { Task { await desktop.disconnect() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This device will stop showing Desktop playback. Your music will keep playing.")
    }
  }

  @ViewBuilder private var invitation: some View {
    Section {
      VStack(spacing: MusicUI.group) {
        Image(systemName: "desktopcomputer.and.macbook")
          .font(.largeTitle).accessibilityHidden(true)
        Text("See what’s playing").font(MusicType.identity)
        Text("On your computer, open **Remote listening** in Jukebox Desktop. Start listening if needed, then choose **Pair iPhone**.")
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
        Text("Use the code or Copy link within two minutes. Both devices need access to the same private network.")
      }
    }
    .disabled(desktop.phase == .pairing)
    if let invitation = DesktopInvitation(link) {
      Section {
        Label {
          Text(verbatim: invitation.origin.absoluteString).textSelection(.enabled)
        } icon: { Image(systemName: "lock") }
        Button(desktop.phase == .pairing ? "Connecting…" : "Connect to Desktop") {
          Task {
            await desktop.pair(invitation)
            link = ""
          }
        }
        .disabled(desktop.phase == .pairing)
      } footer: {
        Text("Check that this is the address shown on your computer. Your Jellyfin password stays private.")
      }
    }
  }

  @ViewBuilder private var connection: some View {
    switch desktop.feed {
    case .waiting:
      MusicSkeleton(radius: 12).frame(height: 88)
    case .offline:
      Section {
        Label("Desktop is unreachable", systemImage: "wifi.exclamationmark")
        Button("Try again") { Task { await desktop.refresh() } }
      } footer: {
        Text("Check that Desktop is open and private sharing is on.")
      }
    case .playback(.stopped):
      Label("Nothing playing on Desktop", systemImage: "music.note")
    case .playback(.active(let session)):
      DesktopQueue(session: session)
    }
    Section {
      Label {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: desktop.deviceName ?? "Desktop")
          Text(verbatim: desktop.origin?.absoluteString ?? "")
            .foregroundStyle(.secondary).font(.caption)
        }
      } icon: { Image(systemName: "desktopcomputer") }
      Button("Disconnect", role: .destructive) { confirmDisconnect = true }
        .disabled(desktop.phase == .removing)
    } footer: {
      Text("Read-only. Listening here won’t change playback on Desktop.")
    }
  }
}

struct DesktopQueue: View {
  let session: DesktopPlayback.Session

  var body: some View {
    Section(session.status == .paused ? "Paused on Desktop" : "Playing on Desktop") {
      DesktopTrack(entry: session.current)
        .accessibilityIdentifier("desktop-current")
      if let duration = session.current.durationMs, duration > 0 {
        VStack(spacing: 6) {
          ProgressView(value: Double(min(session.positionMs, duration)), total: Double(duration))
          HStack {
            Text(musicTimeText(Double(session.positionMs) / 1000) ?? "")
            Spacer()
            Text(musicTimeText(Double(duration) / 1000) ?? "")
          }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }
    }
    if !session.upNext.isEmpty {
      Section {
        ForEach(session.upNext.enumerated(), id: \.element.id) { index, entry in
          DesktopTrack(entry: entry).accessibilityIdentifier("desktop-next-\(index)")
        }
      } header: {
        Text("Up next")
      } footer: {
        if session.hasMore { Text("More songs in the Desktop queue") }
      }
    }
  }
}

private struct DesktopTrack: View {
  let entry: DesktopPlayback.Entry
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(verbatim: entry.title).font(.body.weight(.medium)).lineLimit(2)
      if let artist = entry.artist, !artist.isEmpty {
        Text(verbatim: artist).font(.subheadline).foregroundStyle(.secondary)
      }
      if entry.source == .local || entry.source == .unavailable {
        Label("Desktop only", systemImage: "desktopcomputer").font(.caption).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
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
