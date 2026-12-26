import SwiftUI

struct PhotoPage: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let full: UIImage?
  let failed: Bool
  let retry: () -> Void
  let toggle: () -> Void
  let pull: (CGSize, CGFloat?) -> Void
  @State private var preview: UIImage?

  var body: some View {
    ZStack {
      if let photo = full ?? preview ?? artwork.thumbnail(for: item) {
        ZoomableImage(image: photo, toggle: toggle, pull: pull)
          .accessibilityLabel(item.title)
          .accessibilityIdentifier("photo-image-" + item.id)
      } else {
        Color.clear.contentShape(.rect).onTapGesture(perform: toggle)
      }
      if failed {
        Button("Retry full resolution", systemImage: "arrow.clockwise", action: retry)
          .buttonStyle(.glass)
      }
    }
    .onDisappear { preview = nil }
    .task(id: item.id) {
      guard preview == nil else { return }
      let image = try? await artwork.image(for: item)
      if !Task.isCancelled { preview = image }
    }
  }
}
