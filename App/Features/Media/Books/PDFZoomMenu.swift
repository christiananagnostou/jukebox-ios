import SwiftUI

extension PDFZoom {
  var label: String {
    switch self {
    case .page: "Fit Page"
    case .width: "Fit Width"
    case .trim: "Trim Margins"
    case .trimmedMagnification(let scale):
      scale.formatted(.percent.precision(.fractionLength(0))) + " of trimmed width"
    case .magnification(let scale): scale.formatted(.percent.precision(.fractionLength(0))) + " of page"
    }
  }
}

struct PDFLayoutChoices: View {
  @Binding var zoom: PDFZoom

  var body: some View {
    Picker("Page fit", selection: $zoom) {
      ForEach([PDFZoom.page, .width, .trim], id: \.self) { option in
        Text(option.label).tag(option)
      }
      if zoom != .page && zoom != .width && zoom != .trim {
        Text(zoom.label).tag(zoom)
      }
    }.pickerStyle(.inline).labelsHidden()
  }
}
