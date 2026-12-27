import SwiftUI

struct PDFZoomMenu: View {
  @Binding var zoom: PDFZoom
  let factor: Double
  let openColors: () -> Void
  let goToPage: () -> Void
  let previous: Int?
  let goBack: () -> Void

  private var value: String {
    switch zoom {
    case .page: "Fit Page"
    case .width: "Fit Width"
    case .trim: "Trim Margins"
    case .magnification(let scale): scale.formatted(.percent.precision(.fractionLength(0))) + " of page"
    }
  }

  var body: some View {
    Menu {
      Button("PDF Colors", systemImage: "circle.lefthalf.filled", action: openColors)
      Button("Go to Page…", systemImage: "number", action: goToPage)
      if let previous {
        Button("Back to page \(previous + 1)", systemImage: "arrow.uturn.backward", action: goBack)
      }
      Divider()
      Picker("PDF zoom", selection: $zoom) {
        Label("Fit Page", systemImage: "arrow.down.right.and.arrow.up.left").tag(PDFZoom.page)
        Label("Fit Width", systemImage: "arrow.left.and.right").tag(PDFZoom.width)
        Label("Trim Margins", systemImage: "crop").tag(PDFZoom.trim)
        Label("200% of page", systemImage: "plus.magnifyingglass").tag(PDFZoom.magnification(2))
        if case .magnification(let scale) = zoom, scale != 2 {
          Text(value).tag(zoom)
        }
      }
      Divider()
      ControlGroup {
        Button("Zoom Out", systemImage: "minus.magnifyingglass") {
          zoom = factor <= 1.25 ? .page : .magnification(factor / 1.25)
        }.disabled(factor <= 1.01)
        Button("Zoom In", systemImage: "plus.magnifyingglass") {
          zoom = .magnification(min(8, factor * 1.25))
        }.disabled(factor >= 8)
      }
    } label: {
      MusicUtilityLabel(title: "PDF zoom", symbol: zoom == .page ? "magnifyingglass" : "plus.magnifyingglass")
    }
    .accessibilityLabel("PDF zoom")
    .accessibilityValue(value)
    .accessibilityIdentifier("book-pdf-zoom")
  }
}
