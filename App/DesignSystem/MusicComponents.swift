import SwiftUI

struct MusicEmptyState: View {
  let title: String
  let systemImage: String
  let message: String
  var body: some View {
    ContentUnavailableView {
      Label {
        Text(title).font(MusicType.section)
      } icon: {
        Image(systemName: systemImage)
      }
    } description: {
      Text(message).font(MusicType.notice)
    }
  }
}

struct MusicTransportSymbol: View {
  let name: String
  var size: CGFloat = 20
  var body: some View {
    Image(systemName: name).resizable().scaledToFit().frame(width: size, height: size)
      .symbolSwap(name)
      .accessibilityHidden(true)
  }
}

struct PlaybackActionLabel: View {
  let playing: Bool
  var preparing = false

  var body: some View {
    let symbol = preparing ? "ellipsis" : playing ? "pause.fill" : "play.fill"
    HStack(spacing: 8) {
      Image(systemName: symbol).symbolSwap(symbol).frame(width: 18)
      ZStack {
        Text("Pause").hidden().accessibilityHidden(true)
        Text(playing ? "Pause" : "Play").textSwap(playing)
      }
    }.font(MusicType.control).padding(.horizontal, 18).frame(minHeight: MusicUI.target)
  }
}

struct FavoriteButton: View {
  let selected: Bool
  var compact = false
  let action: () -> Void
  @State private var activation = false

  private var title: String {
    selected ? "Remove from favorites" : "Add to favorites"
  }

  var body: some View {
    Button {
      activation.toggle()
      action()
    } label: {
      Label {
        Text(compact ? (selected ? "Favorited" : "Favorite") : title).textSwap(selected)
      } icon: {
        Image(systemName: selected ? "heart.fill" : "heart").symbolSwap(selected)
      }
      .frame(minWidth: MusicUI.target, minHeight: MusicUI.target)
      .contentShape(.rect)
    }
    .sensoryFeedback(.selection, trigger: activation)
    .accessibilityLabel(title)
  }
}

struct MusicButtonStyle: ButtonStyle {
  var radius: CGFloat = MusicUI.artworkRadius
  @Environment(\.isEnabled) private var enabled
  @State private var hovering = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(enabled ? 1 : 0.5)
      .contentShape(.rect)
      .overlay {
        RoundedRectangle(cornerRadius: radius)
          .fill(Color.primary.opacity(enabled && hovering ? 0.045 : 0))
          .allowsHitTesting(false)
      }
      .onHover { hovering = $0 }
  }
}

struct MusicPagePadding: ViewModifier {
  @Environment(\.horizontalSizeClass) private var sizeClass
  var onMarginTap: (() -> Void)?
  func body(content: Content) -> some View {
    let inset: CGFloat = sizeClass == .regular ? 24 : 16
    content.padding(.horizontal, inset).overlay {
      if let onMarginTap {
        let margin = Color.clear.frame(width: inset).contentShape(.rect)
          .onTapGesture(perform: onMarginTap)
        HStack(spacing: 0) {
          margin
          Spacer(minLength: 0)
          margin
        }.accessibilityHidden(true)
      }
    }
  }
}
extension View {
  func browseScrollMargins(_ insets: EdgeInsets) -> some View {
    contentMargins(0, for: .scrollContent)
      .contentMargins(.top, insets.top, for: .scrollIndicators)
      .contentMargins(.bottom, insets.bottom, for: .scrollIndicators)
  }

  func musicPagePadding(onMarginTap: (() -> Void)? = nil) -> some View {
    modifier(MusicPagePadding(onMarginTap: onMarginTap))
  }
}

struct MusicFocusDismissal: ViewModifier {
  let focused: FocusState<Bool>.Binding
  let isCurrent: () -> Bool
  func body(content: Content) -> some View {
    content.contentShape(.rect).gesture(
      TapGesture().onEnded { if isCurrent() { focused.wrappedValue = false } })
  }
}

struct MusicNavigationChrome: ViewModifier {
  var glass = false
  @ViewBuilder func body(content: Content) -> some View {
    if glass {
      content.toolbarBackgroundVisibility(.automatic, for: .navigationBar)
    } else {
      content
        .toolbarBackground(MusicUI.canvas, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        .scrollEdgeEffectHidden(true, for: .top)
    }
  }
}

struct BrowseControlGlass: ViewModifier {
  @Environment(\.accessibilityReduceTransparency) private var solid
  @ViewBuilder func body(content: Content) -> some View {
    if solid {
      content.background(MusicUI.panel, in: .capsule)
    } else {
      content.glassEffect(.regular, in: .capsule)
    }
  }
}

struct BrowseScrollViewport<Content: View>: View {
  let canvas: CGRect
  @ViewBuilder let content: (EdgeInsets, CGFloat) -> Content
  @Environment(\.miniPlayerTop) private var miniPlayerTop

  var body: some View {
    GeometryReader { viewport in
      let readable = viewport.frame(in: .global)
      let bottom = min(readable.maxY, miniPlayerTop ?? readable.maxY)
      let insets = EdgeInsets(
        top: max(0, readable.minY - canvas.minY), leading: 0,
        bottom: max(0, canvas.maxY - bottom), trailing: 0)
      content(insets, max(0, bottom - readable.minY))
        .frame(width: viewport.size.width, height: canvas.height)
        .offset(y: -insets.top)
    }
  }
}

struct AlbumCardLabels: View {
  static let minimumHeight: CGFloat = 36
  let title: String
  let artist: String
  var context: MusicTextContext = .browsing
  @ScaledMetric(relativeTo: .subheadline) private var reservedHeight = AlbumCardLabels.minimumHeight
  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      MusicOverflowText(text: title, context: context).font(MusicType.primary.weight(.medium))
        .foregroundStyle(.primary)
      MusicOverflowText(text: artist, context: context).font(MusicType.secondary)
        .foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity, minHeight: reservedHeight, alignment: .topLeading)
  }
}

struct MusicIdentityLabel: View {
  let title: String
  let subtitle: String
  var current = false
  var context: MusicTextContext = .browsing
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      MusicOverflowText(text: title, context: context)
        .font(MusicType.primary.weight(current ? .semibold : .regular))
        .foregroundStyle(.primary)
      MusicOverflowText(text: subtitle, context: context).font(MusicType.support).foregroundStyle(
        .secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct MusicPrimaryActionLabel: View {
  let title: String
  let symbol: String
  var body: some View {
    Label(title, systemImage: symbol).labelStyle(.iconOnly).font(
      .system(size: 20, weight: .semibold)
    )
    .frame(width: 52, height: 52).foregroundStyle(MusicUI.onTint)
    .background(MusicUI.tint, in: .circle).accessibilityLabel(title)
  }
}

struct MusicUtilityLabel: View {
  let title: String
  let symbol: String
  var secondary = false
  var body: some View {
    Label {
      Text(title)
    } icon: {
      MusicTransportSymbol(name: symbol, size: 18)
    }.labelStyle(.iconOnly).font(MusicType.control)
      .foregroundStyle(secondary ? Color.secondary : MusicUI.tint)
      .frame(minWidth: MusicUI.target, minHeight: MusicUI.target).contentShape(.rect)
      .accessibilityElement(children: .ignore).accessibilityLabel(title)
  }
}

struct MusicDismissLabel: View {
  let title: String
  var body: some View {
    Image(systemName: "xmark").font(MusicType.support.weight(.semibold))
      .foregroundStyle(.secondary)
      .frame(minWidth: MusicUI.target, minHeight: MusicUI.target).contentShape(.rect)
      .accessibilityLabel(title)
  }
}

struct MediaSearchField: View {
  let title: String
  @Binding var text: String
  let focused: FocusState<Bool>.Binding
  var isCurrent: () -> Bool = { true }
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField(title, text: $text)
        .font(MusicType.primary).frame(minHeight: MusicUI.target)
        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
        .onSubmit { if isCurrent() { focused.wrappedValue = false } }.focused(focused)
        .textSwap(text.isEmpty)
        .accessibilityIdentifier("global-search-field")
      ZStack {
        if !text.isEmpty {
          Button {
            guard isCurrent() else { return }
            text = ""
            focused.wrappedValue = true
          } label: {
            MusicDismissLabel(title: "Clear search")
          }.buttonStyle(MusicButtonStyle()).transition(.opacity)
        }
      }.frame(width: MusicUI.target, height: MusicUI.target)
        .animation(reduced ? nil : AppMotion.feedback, value: text.isEmpty)
    }.padding(.leading, 12).frame(minHeight: MusicUI.target)
      .modifier(MusicSearchSurface(focused: focused.wrappedValue))
      .contentShape(.capsule)
      .simultaneousGesture(
        TapGesture().onEnded {
          guard isCurrent(), !focused.wrappedValue else { return }
          focused.wrappedValue = true
        })
  }
}

struct MusicSearchSurface: ViewModifier {
  let focused: Bool
  func body(content: Content) -> some View {
    content.accessibilityElement(children: .contain).accessibilityIdentifier("music-search-surface")
      .modifier(BrowseControlGlass())
      .overlay {
        if focused {
          Capsule().strokeBorder(MusicUI.tint, lineWidth: 2).allowsHitTesting(false)
        }
      }
  }
}

struct MusicChoiceLabel: View {
  let title: String
  let selected: Bool
  var compact = false
  var body: some View {
    Text(title).font(MusicType.control).fontWeight(selected ? .semibold : .regular)
      .foregroundStyle(selected ? .primary : .secondary)
      .fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, compact ? 8 : 12).padding(.vertical, 6)
      .background(selected ? MusicUI.quiet : .clear, in: .capsule)
      .frame(minWidth: compact ? MusicUI.target : nil, minHeight: MusicUI.target).contentShape(.rect)
  }
}

struct MusicCategoryTabs: View {
  let selection: MusicCategory
  let categories: [MusicCategory]
  let select: (MusicCategory) -> Void
  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal) {
        HStack(spacing: 4) {
          ForEach(categories) { category in
            Button {
              select(category)
            } label: {
              MusicChoiceLabel(title: category.rawValue, selected: category == selection)
            }.buttonStyle(MusicButtonStyle(radius: 8))
              .accessibilityAddTraits(category == selection ? [.isSelected] : [])
              .accessibilityIdentifier("music-category-" + category.rawValue).id(category)
          }
        }
      }.scrollIndicators(.hidden).fixedSize(horizontal: false, vertical: true)
        .onChange(of: selection, initial: true) { _, value in
          proxy.scrollTo(value, anchor: .center)
        }
    }.accessibilityElement(children: .contain).accessibilityLabel("Browse music")
      .accessibilityIdentifier("music-category-tabs")
  }
}

struct MediaPicker: View {
  var mode: MediaMode = .music
  let identity: AnyHashable
  let isCurrent: () -> Bool
  let select: (MediaMode) -> Void
  var playerIsHidden: () -> Bool = { false }
  var restorePlayer: () -> Void = {}

  var body: some View {
    Menu {
      Picker("Media type", selection: Binding(
        get: { mode },
        set: { if isCurrent() { select($0) } }
      )) {
        ForEach([MediaMode.music] + MediaSection.allCases.map(MediaMode.collection), id: \.self) { option in
          Label(option.title, systemImage: symbol(option))
            .tag(option)
        }
      }.pickerStyle(.inline)
      if playerIsHidden() {
        Button("Show player", systemImage: "play.circle") {
          if isCurrent(), playerIsHidden() { restorePlayer() }
        }
      }
    } label: {
      HStack(spacing: 6) {
        Text(mode.title).font(MusicType.identity)
        Image(systemName: "chevron.down").font(MusicType.support)
      }.fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(.primary).frame(minHeight: MusicUI.target).contentShape(.rect)
    }
    .menuStyle(.button).buttonStyle(MusicButtonStyle())
    .id(identity)
    .accessibilityIdentifier("media-picker")
    .accessibilityLabel("Media type").accessibilityValue(mode.title)
  }

  private func symbol(_ mode: MediaMode) -> String {
    switch mode {
    case .music: "music.note"
    case .collection(let section): section.symbol
    }
  }
}

private struct MusicLibraryPicker: View {
  let browser: MusicBrowser
  let identity: AnyHashable
  let isCurrent: () -> Bool
  var body: some View {
    let owner = browser.scope
    let selected = browser.libraries.first { $0.id == browser.libraryID }
    Menu {
      Picker("Music libraries", selection: Binding(
        get: { browser.libraryID ?? "" },
        set: { if isCurrent() { browser.selectLibrary($0, from: owner) } }
      )) {
        ForEach(browser.libraries) { library in
          Label(library.title, systemImage: "folder")
            .tag(library.id)
        }
      }.pickerStyle(.inline)
    } label: {
      MusicUtilityLabel(title: "Music library", symbol: "folder")
    }
    .menuStyle(.button).buttonStyle(MusicButtonStyle())
    .id(identity)
    .accessibilityIdentifier("music-library-picker")
    .accessibilityLabel("Music library").accessibilityValue(selected?.title ?? "Library")
  }
}

private struct MusicHeaderIdentity: Hashable {
  let account: String?
  let root: UUID?
  let source: UUID?
  let context: AnyHashable
}

struct MusicHeaderActions: ToolbarContent {
  let store: PlayerStore
  let browser: MusicBrowser?
  let context: AnyHashable
  let isCurrent: () -> Bool
  @Binding var shellSheet: ShellSheet?
  @State private var confirmingSignOut = false
  var backgroundVisibility: Visibility = .hidden
  private var identity: MusicHeaderIdentity {
    MusicHeaderIdentity(
      account: store.active?.id, root: store.browser?.scope, source: browser?.scope,
      context: context
    )
  }
  var body: some ToolbarContent {
    let owner = identity
    let current = { isCurrent() && identity == owner }
    if let browser, browser.metadataIsCurrent, !browser.libraries.isEmpty {
      ToolbarItem(placement: .topBarTrailing) {
        MusicLibraryPicker(browser: browser, identity: owner, isCurrent: current)
      }.sharedBackgroundVisibility(backgroundVisibility)
    }
    ToolbarItem(placement: .topBarTrailing) {
      Menu {
        Button("Connection details", systemImage: "network") {
          if current(), let account = store.active { shellSheet = .details(account) }
        }
        if store.desktop != nil {
          Button("Playback devices", systemImage: "laptopcomputer.and.iphone") {
            if current(), let account = store.active { shellSheet = .desktop(account) }
          }
        }
        if store.canApproveQuickConnect {
          Button("Quick Connect", systemImage: "number.square") {
            if current(), let account = store.active { shellSheet = .quickConnect(account) }
          }
        }
        Section {
          ForEach(store.connections) { account in
            Button {
              if current() { shellSheet = .details(account) }
            } label: {
              Label(
                account.username, systemImage: account.id == owner.account ? "checkmark" : "person")
              if let detail = account.menuDetail(in: store.connections) {
                Text(verbatim: detail)
              }
            }
            .accessibilityIdentifier("saved-connection-" + account.id)
          }
          Button("Add account", systemImage: "person.badge.plus") {
            if current() { store.addConnection() }
          }
        }
        Button(role: .destructive) {
          guard current() else { return }
          if store.downloads?.collections.isEmpty == false {
            confirmingSignOut = true
          } else {
            Task { if current() { await store.logout() } }
          }
        } label: {
          Label {
            Text("Sign out")
          } icon: {
            if let symbol = UIImage(systemName: "arrow.right.circle") {
              Image(uiImage: symbol.withTintColor(.systemRed, renderingMode: .alwaysOriginal))
                .renderingMode(.original)
            }
          }
        }
      } label: {
        MusicUtilityLabel(title: "Accounts", symbol: "person.crop.circle")
      }
      .menuStyle(.button).buttonStyle(MusicButtonStyle())
      .accessibilityLabel("Accounts").accessibilityIdentifier("Accounts")
      .confirmationDialog(
        "Sign out and remove downloads?", isPresented: $confirmingSignOut, titleVisibility: .visible
      ) {
        Button("Sign out and remove downloads", role: .destructive) {
          Task { if current() { await store.logout() } }
        }
      } message: {
        Text("This account’s downloaded music will be removed from this device. Your Jellyfin library stays intact.")
      }
    }.sharedBackgroundVisibility(backgroundVisibility)
  }
}

struct MusicSheetClose: View {
  let title: String
  let symbol: String
  let identifier: String
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Button {
      dismiss()
    } label: {
      Image(systemName: symbol).frame(width: MusicUI.target, height: MusicUI.target)
        .contentShape(.circle)
    }.buttonStyle(MusicButtonStyle(radius: MusicUI.target / 2))
      .accessibilityLabel(title).accessibilityIdentifier(identifier)
  }
}

struct MusicDurationLabel: View {
  let seconds: Double
  var body: some View {
    let text = seconds > 0 ? musicTimeText(seconds) : nil
    Text(text ?? "—")
      .font(MusicType.support.monospacedDigit()).foregroundStyle(.secondary)
      .accessibilityLabel(text.map { "Duration: " + $0 } ?? "Duration unavailable")
  }
}

func listeningTime(_ value: Double) -> String? {
  guard value.isFinite, value >= 0, let seconds = Int(exactly: value.rounded(.down)) else {
    return nil
  }
  if seconds < 3600 { return musicTimeText(value) }
  return "\(seconds / 3600):" + String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
}

func musicClockText(_ seconds: Double) -> String {
  musicTimeText(seconds) ?? "0:00"
}

struct MusicFormSurface: ViewModifier {
  func body(content: Content) -> some View {
    content.font(MusicType.primary).tint(MusicUI.tint).buttonStyle(MusicButtonStyle())
      .environment(\.defaultMinListRowHeight, MusicUI.target)
      .listSectionSpacing(MusicUI.section).scrollContentBackground(.hidden).background(
        MusicUI.canvas
      )
      .toolbarBackground(MusicUI.canvas, for: .navigationBar).toolbarBackground(
        .visible, for: .navigationBar)
  }
}

struct RetryNotice: View {
  let message: String
  let retry: () -> Void
  var body: some View {
    HStack {
      Text(message).font(MusicType.notice)
      Spacer()
      Button(action: retry) {
        Text("Retry").frame(minHeight: 44).contentShape(.rect)
      }
    }.accessibilityElement(children: .contain)
  }
}
