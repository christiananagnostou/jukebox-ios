import SwiftUI

#if DEBUG
  #Preview("Books — Home, full cover, first page and title fallback") {
    let catalog = FixtureCatalog(
      source: Bundle.main.resourceURL!.appendingPathComponent("Fixtures/tone.wav"), singleLibrary: true)
    let artwork = MediaArtwork(service: catalog)
    HStack(spacing: AppSpacing.group) {
      ForEach([
        LibraryMedia(id: "signal", title: "Signal 29", kind: .book, imageTag: "square", format: "cbz"),
        LibraryMedia(id: "coast", title: "On distant shores", kind: .book, format: "pdf"),
        LibraryMedia(id: "empty", title: "The mountain", kind: .book, format: "epub"),
      ]) { item in
        MediaCover(item: item, artwork: artwork, aspect: MediaSection.books.aspect)
      }
    }
    .environment(\.bindHomeBooks, true)
    .pagePadding()
  }
#endif

extension EnvironmentValues {
  @Entry var bindHomeBooks = false
}

struct BookJacket: View {
  let title: String
  let image: UIImage?
  @Environment(\.layoutDirection) private var direction
  @State private var edge: ArtworkTone?

  private var spine: Color {
    guard let edge else { return AppColor.supporting }
    return Color(red: edge.red * 0.74, green: edge.green * 0.74, blue: edge.blue * 0.74)
  }

  var body: some View {
    let corners = UnevenRoundedRectangle(
      topLeadingRadius: 2, bottomLeadingRadius: 2,
      bottomTrailingRadius: AppRadius.artwork, topTrailingRadius: AppRadius.artwork)
    Rectangle().fill(image == nil ? AppColor.quiet : spine)
      .aspectRatio(MediaSection.books.aspect, contentMode: .fit)
      .overlay {
        if let image {
          Image(uiImage: image).resizable().scaledToFit().transition(.opacity)
        } else {
          Text(title).font(AppType.control).lineLimit(4).minimumScaleFactor(0.8)
            .multilineTextAlignment(.leading).padding(AppSpacing.inset)
        }
      }
      .clipShape(corners)
      .background { corners.fill(spine).offset(x: direction == .rightToLeft ? 3 : -3) }
      .task(id: image) {
        edge = nil
        guard let bitmap = image?.cgImage, let strip = bitmap.cropping(to: CGRect(
          x: 0, y: 0, width: max(1, (bitmap.width + 25) / 50), height: bitmap.height))
        else { return }
        let sample = await ArtworkTone.extract(from: strip)
        if !Task.isCancelled { edge = sample }
      }
  }
}
