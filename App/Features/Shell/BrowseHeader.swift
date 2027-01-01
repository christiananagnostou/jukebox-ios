import SwiftUI

extension EnvironmentValues {
  @Entry var browseHeader: BrowseHeader? = nil
}

struct BrowseHeader {
  let settings: PageSettings
  let trailing: Action?
  var customize: Action?
  var showsTabHints = true
  var chooseCollection: (() -> Void)?

  @MainActor @ToolbarContentBuilder func navigation(title: String?) -> some ToolbarContent {
    BrowseIdentity(title: title) { settings.button }
    if let trailing {
      PageIconItem(placement: .topBarTrailing) { trailing }
    }
    if let customize {
      PageIconItem(placement: .topBarTrailing) { customize }
    }
  }

  enum Action: View {
    case customize(() -> Void)
    case downloads(() -> Void)
    case books(PlayerStore, BookDownloads, MediaSpace?, MediaArtwork?)
    case photos(MediaSpace?)

    var body: some View {
      switch self {
      case .customize(let show):
        Button(action: show) { PageActionLabel.customize }.accessibilityIdentifier("home-customize")
      case .downloads(let open):
        Button(action: open) { PageActionLabel.downloads }.accessibilityIdentifier("music-downloads")
      case .books(let store, let downloads, let space, let artwork):
        NavigationLink {
          BookDownloadsView(store: store, downloads: downloads, space: space, artwork: artwork)
        } label: {
          PageActionLabel.downloads
        }.accessibilityIdentifier("book-downloads")
      case .photos(let space):
        if let space {
          PhotoImportButton(space: space)
        } else {
          PageActionLabel.addPhotos.accessibilityHidden(true)
        }
      }
    }
  }
}

extension View {
  func browseBar<Bar: View>(@ViewBuilder bar: () -> Bar) -> some View {
    toolbarVisibility(.hidden, for: .navigationBar).pageBar(.top, content: bar)
  }
}

struct BrowseToolbar<Center: View>: View {
  @Environment(\.browseHeader) private var header
  @ViewBuilder let center: Center

  var body: some View {
    GlassEffectContainer(spacing: AppSpacing.group) {
      HStack(spacing: AppSpacing.group) {
        if let header { header.settings.button.pageIcon() }
        center.frame(maxWidth: .infinity)
        if let trailing = header?.trailing { trailing.pageIcon() }
      }
    }
    .padding(.horizontal, AppSpacing.roomy)
    .padding(.vertical, AppSpacing.inset)
    .frame(minHeight: AppSize.target)
  }
}

@MainActor extension MediaSearchField {
  var browseToolbar: some View {
    BrowseToolbar { self.frame(maxWidth: 360) }
      .background { Color.clear.modifier(MusicFocusDismissal(focused: focused, isCurrent: isCurrent)) }
  }
}

private struct SettingsIdentity: Hashable {
  let account: String?
  let root: UUID?
  let source: UUID?
}

struct PageSettings: ToolbarContent {
  let store: PlayerStore
  let browser: MusicBrowser?
  let isCurrent: () -> Bool
  @Binding var shellSheet: ShellSheet?
  var placement: ToolbarItemPlacement = .topBarLeading
  private var identity: SettingsIdentity {
    SettingsIdentity(account: store.active?.id, root: store.browser?.scope, source: browser?.scope)
  }
  var body: some ToolbarContent {
    PageIconItem(placement: placement) { button }
  }

  @ViewBuilder var button: some View {
    if store.isSample {
      LeaveSampleButton(store: store)
    } else {
      settingsButton
    }
  }

  private var settingsButton: some View {
    let owner = identity
    return Button {
      if isCurrent(), identity == owner, let account = store.active { shellSheet = .settings(account) }
    } label: {
      PageActionLabel.settings
    }
    .accessibilityLabel("Settings").accessibilityIdentifier("Accounts")
  }
}

private struct LeaveSampleButton: View {
  let store: PlayerStore
  @Environment(\.leaveSample) private var leave

  var body: some View {
    Button {
      guard let leave else { return }
      store.addConnection()
      leave()
    } label: {
      PageActionLabel(title: "Leave sample library", symbol: "xmark")
    }.accessibilityIdentifier("sample-exit")
  }
}
