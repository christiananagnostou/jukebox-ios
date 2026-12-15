import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

extension SongExport: Transferable {
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(exportedContentType: .audio) { song in
      SentTransferredFile(song.url)
    }
    .suggestedFileName { $0.url.lastPathComponent }
  }
}

struct SaveSongSheet: ViewModifier {
  let store: PlayerStore
  let entry: QueueEntry
  @Binding var preparing: Bool
  @State private var file: SongExport?
  @State private var failure: String?

  func body(content: Content) -> some View {
    ZStack {
      if preparing {
        Button { preparing = false } label: {
          MusicUtilityLabel(title: "Cancel download", symbol: "stop.circle")
        }.accessibilityValue("Preparing original audio")
      } else {
        content
      }
    }
    .task(id: preparing) {
      guard preparing else { return }
      do {
        file = try await store.downloadOriginal(for: entry)
      } catch is CancellationError {
      } catch ClientError.forbidden {
        failure = "This server doesn’t allow you to download this song."
      } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
        failure = "This song is larger than the 512 MB download limit."
      } catch let error as ClientError {
        failure = error.localizedDescription
      } catch {
        failure = "Check your connection and try again."
      }
      if !Task.isCancelled { preparing = false }
    }
    .fileExporter(
      isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }),
      item: file, defaultFilename: file?.url.lastPathComponent
    ) { result in
      if case .failure = result { failure = "Choose another location in Files and try again." }
    }
    .alert(
      "Couldn’t save audio",
      isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(failure ?? "")
    }
  }
}
