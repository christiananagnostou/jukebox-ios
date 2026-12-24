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
      .shadow(color: .black.opacity(style == .sleeve ? 0.15 : 0), radius: 8, y: 3)
      .contentShape(.rect)
      .accessibilityHidden(true)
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
          Image(systemName: "chevron.forward").font(AppType.secondary.weight(.semibold))
        }
        .foregroundStyle(.primary)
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
    case .cover: "waveform"
    case .queue: "list.bullet"
    }
  }
}

struct PlayerPanelPicker: View {
  @Binding var selection: PlayerPanel
  let appearance: PlayerAppearance
  let hasLyrics: Bool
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
            .font(AppType.section)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(active ? Color.primary : .secondary)
            .frame(width: 72, height: AppSize.target)
            .overlay(alignment: .bottom) {
              SelectionMark(active: active).frame(width: AppSpacing.block)
            }
        }
        .accessibilityLabel(panel.title)
        .accessibilityValue(panel == .cover ? appearance.title : "")
        .accessibilityIdentifier("player-" + panel.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
    .buttonStyle(SelectionButtonStyle())
    .selectionHaptic(trigger: activation)
    .accessibilityElement(children: .contain).accessibilityIdentifier("player-utilities")
  }
}
