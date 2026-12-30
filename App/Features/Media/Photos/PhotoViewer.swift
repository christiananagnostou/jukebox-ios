import SwiftUI

extension EnvironmentValues {
  @Entry var photoViewer: PhotoPresentation?
  @Entry var photoFeed: ObjectIdentifier?
  @Entry var photoSearchPath: Binding<[BrowseStep]>?
}

@MainActor @Observable final class PhotoSession {
  let browser: MediaBrowser
  let space: MediaSpace
  let showInformation: Bool
  var current: String

  init(item: LibraryMedia, browser: MediaBrowser, space: MediaSpace, showInformation: Bool = false) {
    self.showInformation = showInformation
    self.browser = browser
    self.space = space
    current = item.id
  }
}

@MainActor @Observable final class PhotoPresentation {
  var session: PhotoSession?

  func open(_ item: LibraryMedia, in browser: MediaBrowser, space: MediaSpace, showInformation: Bool = false) {
    guard browser.photos.image(item.id) != nil else { return }
    session = PhotoSession(item: item, browser: browser, space: space, showInformation: showInformation)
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
  let searchPath: Binding<[BrowseStep]>?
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
      .environment(\.photoSearchPath, searchPath)
      .onChange(of: searchPath?.wrappedValue.isEmpty) {
        if searchPath?.wrappedValue.isEmpty == false {
          focus.wrappedValue = false
          viewer.session = nil
        }
      }
  }
}
