import Foundation

#if os(iOS)
  import AVFAudio

  private final class SpeechCompletion: NSObject, AVSpeechSynthesizerDelegate {
    let finished = AsyncStream<Void>.makeStream()

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
      finished.continuation.finish()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
      finished.continuation.finish()
    }
  }
#endif

enum AlbumIntroduction {
  @MainActor static func speak(_ text: String) async {
    #if os(iOS)
      guard !Task.isCancelled else { return }
      let speaker = AVSpeechSynthesizer()
      let completion = SpeechCompletion()
      speaker.delegate = completion
      speaker.usesApplicationAudioSession = true
      let timeout = Task {
        try await Task.sleep(for: .seconds(10))
        completion.finished.continuation.finish()
      }
      defer {
        timeout.cancel()
        speaker.stopSpeaking(at: .immediate)
      }
      speaker.speak(AVSpeechUtterance(string: text))
      for await _ in completion.finished.stream {}
    #endif
  }
}
