import SwiftUI

struct PDFZoomMenu: View {
  @Binding var zoom: PDFZoom

  private var value: String {
    switch zoom {
    case .page: "Fit Page"
    case .width: "Fit Width"
    case .magnification(let scale): scale.formatted(.percent.precision(.fractionLength(0))) + " of page"
    }
  }

  var body: some View {
    Menu {
      Picker("PDF zoom", selection: $zoom) {
        Label("Fit Page", systemImage: "arrow.down.right.and.arrow.up.left").tag(PDFZoom.page)
        Label("Fit Width", systemImage: "arrow.left.and.right").tag(PDFZoom.width)
        Label("200% of page", systemImage: "plus.magnifyingglass").tag(PDFZoom.magnification(2))
        if case .magnification(let scale) = zoom, scale != 2 {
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
