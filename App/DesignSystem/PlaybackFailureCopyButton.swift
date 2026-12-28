import SwiftUI

struct PlaybackFailureCopyButton: View {
  let store: PlayerStore
  let failureID: UUID
  let accessibilityID: String
  @State private var copied = false

  var body: some View {
    Button {
      let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
      let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
      guard store.playbackBannerFailure?.id == failureID,
        let report = store.playbackFailureReport(
          id: failureID, appVersion: "\(version)(\(build))")
      else { return }
      UIPasteboard.general.string = report
      copied = true
      AccessibilityNotification.Announcement("Playback details copied").post()
    } label: {
      Image(systemName: copied ? "checkmark" : "doc.on.doc")
        .symbolSwap(copied).font(AppSymbol.navigation)
        .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
    }
    .accessibilityLabel("Copy playback failure")
    .accessibilityValue(copied ? "Copied" : "")
    .help("Copy playback details")
    .accessibilityIdentifier(accessibilityID)
  }
}
