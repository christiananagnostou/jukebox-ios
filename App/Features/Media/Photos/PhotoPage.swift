import SwiftUI

struct PhotoPage: View {
  let item: LibraryMedia
  let artwork: MediaArtwork
  let full: UIImage?
  let failed: Bool
  let retry: () -> Void
  let toggle: () -> Void
  let pull: (CGSize, CGFloat?) -> Void
  @State private var preview: (slot: MediaArtwork.Slot, image: UIImage)?

  var body: some View {
    let slot = artwork.slot(for: item)
    let cached = preview?.slot == slot ? preview?.image : artwork.thumbnail(for: item)
    ZStack {
      if let photo = full ?? cached {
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
    .task(id: slot) {
      guard preview?.slot != slot else { return }
      preview = nil
      if let image = try? await artwork.image(for: item), !Task.isCancelled { preview = (slot, image) }
    }
  }
}
