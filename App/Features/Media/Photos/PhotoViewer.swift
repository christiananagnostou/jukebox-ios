import SwiftUI

extension EnvironmentValues {
  @Entry var photoViewer: PhotoPresentation?
  @Entry var photoFeed: ObjectIdentifier?
  @Entry var photoNavigation: PhotoNavigation?
}

@MainActor @Observable final class PhotoSession {
  let browser: MediaBrowser
  let space: MediaSpace
  let showInformation: Bool
  private let collage: PhotoCollage?
  var current: String

  var photos: PhotoSequence { collage?.visible(in: browser.photos) ?? browser.photos }
  var hasMore: Bool { collage == nil && browser.nextOffset != nil }
  var pendingPage: Int? { hasMore ? browser.pendingPhotoPage(near: current) : nil }

  init(
    item: LibraryMedia, browser: MediaBrowser, space: MediaSpace,
    collage: PhotoCollage? = nil, showInformation: Bool = false
  ) {
    self.collage = collage
    self.showInformation = showInformation
    self.browser = browser
    self.space = space
    current = item.id
  }
}

@MainActor @Observable final class PhotoPresentation {
  var session: PhotoSession?

  func open(
    _ item: LibraryMedia, in browser: MediaBrowser, space: MediaSpace,
    collage: PhotoCollage? = nil, showInformation: Bool = false
  ) {
    let next = PhotoSession(item: item, browser: browser, space: space,
      collage: collage, showInformation: showInformation)
    guard let current = next.photos.image(item.id), current.libraryID == item.libraryID else { return }
    session = next
  }
}

struct PhotoAnchor {
  let bounds: Anchor<CGRect>
  let radius: CGFloat
}

private struct PhotoAnchorKey: PreferenceKey {
  static var defaultValue: PhotoAnchor? { nil }
  static func reduce(value: inout PhotoAnchor?, nextValue: () -> PhotoAnchor?) {
    value = nextValue() ?? value
  }
}

struct PhotoSource: ViewModifier {
  let viewer: PhotoPresentation
  let feed: ObjectIdentifier
  let id: String
  let radius: CGFloat

  func body(content: Content) -> some View {
    let selected = viewer.session.map {
      ObjectIdentifier($0.browser) == feed && $0.current == id
    } ?? false
    content
      .opacity(selected ? 0 : 1)
      .anchorPreference(key: PhotoAnchorKey.self, value: .bounds) {
        selected ? PhotoAnchor(bounds: $0, radius: radius) : nil
      }
  }
}

struct PhotoViewer: ViewModifier {
  let artwork: MediaArtwork?
  let focus: FocusState<Bool>.Binding
  let navigation: PhotoNavigation?
  @State private var viewer = PhotoPresentation()

  func body(content: Content) -> some View {
    content
      .environment(\.photoViewer, viewer)
      .accessibilityElement(children: .contain)
      .accessibilityHidden(viewer.session != nil)
      .overlayPreferenceValue(PhotoAnchorKey.self) { source in
        if let session = viewer.session, let artwork {
          PhotoGallery(session: session, artwork: artwork, source: source, details: session.showInformation) {
            viewer.session = nil
          }
          .onAppear { focus.wrappedValue = false }
          .accessibilityElement(children: .contain)
          .accessibilityAddTraits(.isModal)
        }
      }
      .environment(\.photoNavigation, navigation)
      .onChange(of: navigation?.path.wrappedValue.last?.group?.request.folder) { _, folder in
        if folder != nil {
          focus.wrappedValue = false
          viewer.session = nil
        }
      }
  }
}
