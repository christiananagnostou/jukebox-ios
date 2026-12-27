import SwiftUI

struct PDFZoomMenu: View {
  @Binding var zoom: PDFZoom
  let openColors: () -> Void
  let previous: Int?
  let goBack: () -> Void

  private var value: String {
    switch zoom {
    case .page: "Fit Page"
    case .width: "Fit Width"
    case .trim: "Trim Margins"
    case .trimmedMagnification(let scale):
      scale.formatted(.percent.precision(.fractionLength(0))) + " of trimmed width"
    case .magnification(let scale): scale.formatted(.percent.precision(.fractionLength(0))) + " of page"
    }
  }

  var body: some View {
    Menu {
      Button("PDF Colors", systemImage: "circle.lefthalf.filled", action: openColors)
      if let previous {
        Button("Back to page \(previous + 1)", systemImage: "arrow.uturn.backward", action: goBack)
      }
      Divider()
      Picker("PDF zoom", selection: $zoom) {
        Label("Fit Page", systemImage: "arrow.down.right.and.arrow.up.left").tag(PDFZoom.page)
        Label("Fit Width", systemImage: "arrow.left.and.right").tag(PDFZoom.width)
        Label("Trim Margins", systemImage: "crop").tag(PDFZoom.trim)
        if zoom != .page && zoom != .width && zoom != .trim {
          Text(value).tag(zoom)
        }
      }
    } label: {
      MusicUtilityLabel(title: "PDF zoom", symbol: zoom == .page ? "magnifyingglass" : "plus.magnifyingglass")
    }
    .accessibilityLabel("PDF zoom")
    .accessibilityValue(value)
    .accessibilityIdentifier("book-pdf-zoom")
  }
}
