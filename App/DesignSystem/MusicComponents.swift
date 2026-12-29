import SwiftUI

struct MusicEmptyState: View {
  let title: String
  let systemImage: String
  let message: String
  var body: some View {
    ContentUnavailableView {
      Label {
        Text(title).font(AppType.section)
      } icon: {
        Image(systemName: systemImage)
      }
    } description: {
      Text(message).font(AppType.notice)
    }
  }
}

struct MusicTransportSymbol: View {
  let name: String
  var size = AppSymbol.transportSize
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
    HStack(spacing: AppSpacing.compact) {
      Image(systemName: symbol).symbolSwap(symbol).frame(width: AppSymbol.skipSize)
      ZStack {
        Text("Pause").hidden().accessibilityHidden(true)
        Text(playing ? "Pause" : "Play").textSwap(playing)
      }
    }.font(AppType.control).padding(.horizontal, AppSpacing.block).frame(minHeight: AppSize.target)
  }
}

struct FavoriteButton: View {
  let selected: Bool
  var compact = false
  var fillsWidth = false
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
      .frame(minWidth: AppSize.target, maxWidth: fillsWidth ? .infinity : nil, minHeight: AppSize.target)
      .contentShape(.rect)
    }
    .selectionHaptic(trigger: activation)
    .accessibilityLabel(title)
  }
}

extension View {
  @MainActor func musicMenu<Actions: View>(@ViewBuilder _ actions: () -> Actions) -> some View {
    buttonStyle(MusicMenuStyle(actions: actions()))
  }

  func musicMenuStyle() -> some View {
    menuOrder(.priority).menuIndicator(.hidden).buttonStyle(MusicButtonStyle())
  }
}

private struct MusicMenuStyle<Actions: View>: PrimitiveButtonStyle {
  let actions: Actions

  func makeBody(configuration: Configuration) -> some View {
    Menu {
      actions
    } label: {
      configuration.label
    } primaryAction: {
      configuration.trigger()
    }
    .accessibilityActions { actions }
    .musicMenuStyle()
  }
}

struct MusicButtonStyle: ButtonStyle {
  var radius: CGFloat = AppRadius.artwork
  @Environment(\.isEnabled) private var enabled
  @State private var hovering = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(enabled ? 1 : 0.5)
      .contentShape(.rect)
      .overlay {
        RoundedRectangle(cornerRadius: radius)
          .fill(AppColor.foreground.opacity(enabled && hovering ? 0.045 : 0))
          .allowsHitTesting(false)
      }
      .onHover { hovering = $0 }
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

#if DEBUG
  #Preview("Music Library — album and track labels in light Mochi") {
    let theme: ThemeChoice = {
      var choice = ThemeChoice(preset: .mochi)
      choice.gradient = false
      return choice
    }()
    VStack(alignment: .leading, spacing: AppSpacing.block) {
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        CoverArt(data: nil, demo: false, fallbackTitle: "Soft geometry")
        AlbumCardLabels(title: "Soft geometry", artist: "Aki Sato")
      }
      .frame(width: AppSize.musicShelfItem)
      HStack {
        MusicIdentityLabel(title: "First light", subtitle: "North Window")
        MusicDurationLabel(seconds: 238)
      }
    }
    .padding(AppSpacing.roomy)
    .themeCanvas()
    .environment(\.appTheme, theme)
    .preferredColorScheme(.light)
  }
#endif

struct AlbumCardLabels: View {
  static let minimumHeight = AppSize.control
  let title: String
  let artist: String
  var context: MusicTextContext = .browsing
  @ScaledMetric(relativeTo: .subheadline) private var reservedHeight = AlbumCardLabels.minimumHeight
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      MusicOverflowText(text: title, context: context).font(AppType.control)
        .foregroundStyle(AppColor.foreground)
      MusicOverflowText(text: artist, context: context).font(AppType.secondary)
        .foregroundStyle(AppColor.supporting)
    }.frame(maxWidth: .infinity, minHeight: reservedHeight, alignment: .topLeading)
  }
}

struct MusicIdentityLabel: View {
  let title: String
  let subtitle: String
  var current = false
  var context: MusicTextContext = .browsing
  var body: some View {
    VStack(alignment: .leading, spacing: AppSpacing.detail) {
      MusicOverflowText(text: title, context: context)
        .font(AppType.primary.weight(current ? .semibold : .regular))
        .foregroundStyle(AppColor.foreground)
      MusicOverflowText(text: subtitle, context: context).font(AppType.secondary)
        .foregroundStyle(AppColor.supporting)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct MusicPrimaryActionLabel: View {
  let title: String
  let symbol: String
  var body: some View {
    Label(title, systemImage: symbol).labelStyle(.iconOnly).font(AppSymbol.primaryAction)
      .frame(width: AppSize.largeControl, height: AppSize.largeControl).foregroundStyle(AppColor.onTint)
      .background(AppColor.tint, in: .circle).accessibilityLabel(title)
  }
}

extension View {
  func pageIcon() -> some View {
    buttonStyle(.plain).fixedSize().controlGlass(in: .circle, interactive: true)
  }
}

struct PageIconItem<Content: View>: ToolbarContent {
  let placement: ToolbarItemPlacement
  @ViewBuilder let content: Content

  var body: some ToolbarContent {
    ToolbarItem(placement: placement) {
      content.pageIcon()
    }.sharedBackgroundVisibility(.hidden)
  }
}

struct PageActionLabel: View {
  static let settings = Self(title: "Settings", symbol: AppSymbol.settings)
  static let customize = Self(title: "Customize Home", symbol: "slider.horizontal.3")
  static let downloads = Self(title: "Downloads", symbol: AppSymbol.downloads)
  static let addPhotos = Self(title: "Add photos", symbol: AppSymbol.add)

  static func filter(_ title: String, active: Bool) -> Self {
    Self(title: title, symbol: active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
  }

  let title: String
  let symbol: String
  var body: some View {
    Label {
      Text(title)
    } icon: {
      Image(systemName: symbol).font(AppSymbol.toolbar)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }.labelStyle(.iconOnly).font(AppType.control)
      .foregroundStyle(AppColor.foreground)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
      .accessibilityElement(children: .ignore).accessibilityLabel(title)
  }
}

struct MusicDismissLabel: View {
  let title: String
  var body: some View {
    Image(systemName: AppSymbol.close).font(AppType.support.weight(.semibold))
      .foregroundStyle(.secondary)
      .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
      .accessibilityLabel(title)
  }
}

struct MediaSearchField: View {
  let title: String
  var identifier = "global-search-field"
  @Binding var text: String
  let focused: FocusState<Bool>.Binding
  var isCurrent: () -> Bool = { true }
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      Image(systemName: AppSymbol.search).foregroundStyle(AppColor.supporting)
      TextField(title, text: $text)
        .font(AppType.body).frame(minHeight: AppSize.target)
        .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
        .onSubmit { if isCurrent() { focused.wrappedValue = false } }.focused(focused)
        .textSwap(text.isEmpty)
        .accessibilityIdentifier(identifier)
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
      }.frame(width: AppSize.target, height: AppSize.target)
        .animation(reduced ? nil : AppMotion.feedback, value: text.isEmpty)
    }.padding(.leading, AppSpacing.group).frame(minHeight: AppSize.target)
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
      .controlGlass(in: .capsule)
      .overlay {
        if focused {
          Capsule().strokeBorder(AppColor.tint, lineWidth: 2).allowsHitTesting(false)
        }
      }
  }
}

struct MusicChoiceLabel: View {
  let title: String
  let selected: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

  var body: some View {
    let strong = selected && (contrast == .increased || differentiate)
    Text(title).font(AppType.control)
      .foregroundStyle(strong ? AppColor.canvas : AppColor.foreground)
      .fixedSize(horizontal: true, vertical: false)
      .padding(.horizontal, AppSpacing.group).padding(.vertical, AppSpacing.inset)
      .frame(minWidth: AppSize.target, maxWidth: .infinity, minHeight: AppSize.target)
      .background {
        if selected {
          Capsule().fill(strong ? AppColor.foreground : AppColor.selected)
            .padding(.vertical, AppSpacing.detail)
        }
      }
      .animation(reduced ? nil : AppMotion.selection, value: selected)
  }
}

private struct MusicHeaderIdentity: Hashable {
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
  private var identity: MusicHeaderIdentity {
    MusicHeaderIdentity(account: store.active?.id, root: store.browser?.scope, source: browser?.scope)
  }
  var body: some ToolbarContent {
    PageIconItem(placement: placement) { button }
  }

  var button: some View {
    let owner = identity
    return Button {
      if isCurrent(), identity == owner, let account = store.active { shellSheet = .settings(account) }
    } label: {
      PageActionLabel.settings
    }
    .accessibilityLabel("Settings").accessibilityIdentifier("Accounts")
  }
}

struct SongOrderButtonStyle: ButtonStyle {
  @Environment(\.editMode) private var mode
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let editing = mode?.wrappedValue.isEditing == true
    PageActionLabel(title: editing ? "Done" : "Edit", symbol: editing ? "checkmark" : "pencil")
      .opacity(enabled && !configuration.isPressed ? 1 : 0.5)
  }
}

struct MusicSheetClose: View {
  let title: String
  let symbol: String
  let identifier: String
  var sheetDismiss: DismissAction? = nil
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Button {
      (sheetDismiss ?? dismiss)()
    } label: {
      PageActionLabel(title: title, symbol: symbol)
        .frame(minWidth: AppSize.sheetTarget, minHeight: AppSize.sheetTarget).contentShape(.rect)
    }.buttonStyle(.plain)
      .accessibilityIdentifier(identifier)
  }
}

struct MusicDurationLabel: View {
  let seconds: Double
  var body: some View {
    let text = seconds > 0 ? musicTimeText(seconds) : nil
    Text(text ?? "—")
      .font(AppType.secondary.monospacedDigit()).foregroundStyle(AppColor.supporting)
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

extension View {
  func themeListCanvas() -> some View {
    scrollContentBackground(.hidden).themeCanvas()
  }
}

struct MusicFormSurface: ViewModifier {
  func body(content: Content) -> some View {
    content.font(AppType.primary).tint(AppColor.tint).buttonStyle(MusicButtonStyle())
      .environment(\.defaultMinListRowHeight, AppSize.target)
      .listSectionSpacing(AppSpacing.section)
      .themeListCanvas()
      .pageScrollEdges()
  }
}

struct MusicFormLabel: View {
  static let insets = EdgeInsets(top: AppSpacing.detail, leading: AppSpacing.block,
    bottom: AppSpacing.detail, trailing: AppSpacing.block)

  let title: String
  let symbol: String
  let detail: String?
  var indicator: String?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    HStack(spacing: AppSpacing.compact) {
      let layout = type.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: AppSpacing.detail))
        : AnyLayout(HStackLayout(spacing: AppSpacing.compact))
      layout {
        Label(title, systemImage: symbol).foregroundStyle(AppColor.foreground)
          .frame(maxWidth: .infinity, alignment: .leading)
        if let detail { Text(verbatim: detail).font(AppType.notice).foregroundStyle(AppColor.supporting) }
      }
      if let indicator {
        Image(systemName: indicator).font(AppSymbol.disclosure)
          .foregroundStyle(AppColor.supporting).accessibilityHidden(true)
      }
    }
    .frame(minHeight: AppSize.target)
    .multilineTextAlignment(.leading)
    .contentShape(.rect)
  }
}

struct RetryNotice: View {
  let message: String
  let retry: () -> Void
  var body: some View {
    HStack {
      Text(message).font(AppType.notice)
      Spacer()
      Button(action: retry) {
        Text("Retry").frame(minHeight: AppSize.target).contentShape(.rect)
      }
    }.accessibilityElement(children: .contain)
  }
}
