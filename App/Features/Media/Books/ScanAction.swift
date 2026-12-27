import SwiftUI

struct ScanBatch: View {
  let pdf: PDFPageIndex
  let candidates: [Int]
  let refresh: () -> Void
  @State private var batch: [Int] = []
  @State private var completed = 0
  @State private var failed = false

  var body: some View {
    VStack(spacing: AppSpacing.detail) {
      if batch.isEmpty {
        Button(candidates.count == 1 ? "Scan 1 page on this device" : "Scan \(candidates.count) pages on this device",
          systemImage: "text.viewfinder") {
          completed = 0
          failed = false
          batch = candidates
        }
        .accessibilityIdentifier("book-scan-search")
        .accessibilityHint("Look for words on pages with no readable text.")
      } else {
        Button("Stop scan · \(completed) of \(batch.count)", systemImage: "stop.circle") {
          batch = []
          refresh()
        }
      }
      if failed { Text("Some pages couldn’t be scanned.").font(AppType.support) }
    }
    .buttonStyle(.bordered)
    .padding(.vertical, AppSpacing.compact)
    .task(id: batch) {
      guard !batch.isEmpty else { return }
      for page in batch {
        do { _ = try await pdf.recognize(page) }
        catch is CancellationError {
          if !Task.isCancelled { batch = [] }
          return
        }
        catch { failed = true }
        guard !Task.isCancelled else { return }
        completed += 1
      }
      batch = []
      refresh()
    }
  }
}

struct ScanAction: View {
  let leaf: ReaderLeaf
  let pdf: PDFPageIndex
  @State private var scanning = false
  @State private var message: String?

  var body: some View {
    Button {
      if leaf.isRecognized {
        leaf.showOriginal()
        Task { await pdf.setReaderPreference(false, for: leaf.id) }
      } else { scanning.toggle() }
    } label: {
      if scanning {
        ProgressView().frame(width: AppSize.target, height: AppSize.target)
          .accessibilityLabel("Cancel recognition")
      } else {
        MusicUtilityLabel(title: leaf.isRecognized ? "Show printed page" : "Recognize text",
          symbol: leaf.isRecognized ? "doc.richtext" : "text.viewfinder")
      }
    }
    .accessibilityIdentifier("book-recognize")
    .accessibilityHint(leaf.isRecognized ? "Check the original for recognition errors." :
      "Make a selectable copy on this device. Recognized words and numbers can be inaccurate.")
    .task(id: scanning) {
      guard scanning else { return }
      defer { if !Task.isCancelled { scanning = false } }
      do {
        let result = try await pdf.recognize(leaf.id)
        try Task.checkCancellation()
        if result.paragraphs.isEmpty { message = "No text found on this page." }
        else {
          leaf.showText(result)
          await pdf.setReaderPreference(true, for: leaf.id)
        }
      } catch is CancellationError {
      } catch {
        if !Task.isCancelled { message = "Couldn’t recognize this page. The original is still available." }
      }
    }
    .alert("Text recognition", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
      Button("OK") { message = nil }
    } message: { Text(message ?? "") }
  }
}
