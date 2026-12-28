import SwiftUI

struct PlayerJacket: View {
  enum Style { case sleeve, immersive, thumbnail }

  let store: PlayerStore
  let track: MusicItem
  let origin: PlaybackOrigin?
  let slot: CGRect
  let style: Style
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    let immersive = style == .immersive
    let framed = min(slot.width - 2 * AppSpacing.section, slot.height - AppSpacing.block)
    let side = max(1, style == .sleeve ? framed : slot.width)
    let height = min(side, max(1, slot.height))
    CatalogCover(
      store: store, item: track, origin: origin,
      cornerRadius: immersive ? 0 : style == .thumbnail ? AppRadius.artwork : AppRadius.album)
      #if DEBUG
        .measuredPlayerArtwork()
      #endif
      .frame(width: side, height: side)
      .frame(height: height, alignment: .top)
      .clipped()
      .mask {
        LinearGradient(
          stops: [.init(color: .black, location: 0.55), .init(color: immersive ? .clear : .black, location: 1)],
          startPoint: .top, endPoint: .bottom)
      }
      .appShadow(.subtle, enabled: style == .sleeve)
      .contentShape(.rect)
      #if DEBUG
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Album artwork")
        .accessibilityIdentifier("player-jacket")
        .accessibilityHidden(!store.isFixture || !ProcessInfo.processInfo.arguments.contains("--hold-transport"))
      #else
        .accessibilityHidden(true)
      #endif
      .position(x: slot.midX, y: immersive ? slot.minY + height / 2 : slot.midY)
      .animation(reduced ? nil : AppMotion.feedback, value: style)
  }
}

struct LiveLyric: View {
  let store: PlayerStore
  let lyrics: MusicLyrics
  let open: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    if let line = lyrics.activeLine(at: store.playbackPosition), !line.text.isEmpty {
      Button(action: open) {
        HStack(spacing: AppSpacing.compact) {
          Image(systemName: "quote.bubble").imageScale(.small)
          Text(line.text).font(AppType.identity).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
          Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure)
        }
        .foregroundStyle(AppColor.foreground)
        .frame(minHeight: AppSize.target).contentShape(.rect)
        .animation(reduced ? nil : AppMotion.feedback, value: line.id)
      }
      .buttonStyle(.plain).accessibilityLabel("Show lyrics, " + line.text)
      .accessibilityIdentifier("player-live-lyric")
    }
  }
}

enum PlayerPanel: String, CaseIterable, Identifiable {
  case lyrics, cover, queue
  var id: Self { self }
  var title: String {
    switch self {
    case .lyrics: "Lyrics"
    case .cover: "Now playing"
    case .queue: "Queue"
    }
  }
  var symbol: String {
    switch self {
    case .lyrics: "quote.bubble"
    case .cover: "opticaldisc"
    case .queue: "music.note.list"
    }
  }
}

struct PlayerPanelPicker: View {
  @Binding var selection: PlayerPanel
  let appearance: PlayerAppearance
  let hasLyrics: Bool
  var showsFavorite = false
  var favorite: MusicFavoriteAction?
  @State private var activation = false

  var body: some View {
    let panels = hasLyrics ? PlayerPanel.allCases : [.cover, .queue]
    HStack(spacing: 0) {
      ForEach(panels) { panel in
        let active = selection == panel
        Button {
          guard !active else { return }
          activation.toggle()
          selection = panel
        } label: {
          Image(systemName: panel.symbol)
            .symbolVariant(active ? .fill : .none)
            .fontWeight(active ? .bold : .regular)
            .foregroundStyle(active ? AppColor.tint : AppColor.supporting)
            .frame(minWidth: AppSize.target, maxWidth: .infinity, minHeight: AppSize.target)
            .contentShape(.rect)
        }
        .accessibilityLabel(panel.title)
        .accessibilityValue(panel == .cover ? appearance.title : "")
        .accessibilityIdentifier("player-" + panel.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
      }
      if showsFavorite {
        if let favorite {
          favorite
        } else {
          Color.clear.frame(height: AppSize.target).frame(minWidth: AppSize.target, maxWidth: .infinity)
        }
      }
    }
    .font(AppSymbol.toolbar)
    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    .buttonStyle(.plain)
    .selectionHaptic(trigger: activation)
    .accessibilityElement(children: .contain).accessibilityIdentifier("player-utilities")
  }
}
