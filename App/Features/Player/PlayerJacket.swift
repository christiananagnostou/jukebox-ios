import SwiftUI

struct PlayerJacket: View {
  let store: PlayerStore
  let track: MusicItem
  let origin: PlaybackOrigin?
  let appearance: PlayerAppearance
  let lyrics: MusicLyrics?
  let openAlbum: ((MusicItem) -> Void)?
  let openLyrics: () -> Void
  let advance: (Bool) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    let immersive = appearance == .immersive
    GeometryReader { geometry in
      let size = geometry.size
      let framed = min(size.width - 2 * AppSpacing.section, size.height - AppSpacing.block)
      let side = max(1, immersive ? max(size.width, size.height) : framed)
      CatalogCover(store: store, item: track, origin: origin, cornerRadius: immersive ? 0 : AppRadius.album)
        #if DEBUG
          .measuredPlayerArtwork()
        #endif
        .frame(width: side, height: side)
        .contentShape(.rect)
        .onTapGesture { openAlbum?(track) }
        .shadow(color: .black.opacity(immersive ? 0 : 0.15), radius: 8, y: 3)
        .frame(width: size.width, height: size.height)
        .clipped()
        .mask {
          LinearGradient(
            stops: [.init(color: .black.opacity(immersive ? 0.22 : 1), location: 0.1),
              .init(color: .black, location: 0.27),
              .init(color: .black, location: 0.55),
              .init(color: immersive ? .clear : .black, location: 1)],
            startPoint: .top, endPoint: .bottom)
        }
        .accessibilityHidden(true)
        .contentShape(.rect)
        .simultaneousGesture(
          DragGesture(minimumDistance: 24).onEnded { drag in
            let delta = drag.translation
            guard abs(delta.width) >= 56, abs(delta.width) > 1.6 * abs(delta.height) else { return }
            advance(direction == .leftToRight ? delta.width < 0 : delta.width > 0)
          }
        )
        .overlay(alignment: .bottom) {
          if immersive, let lyrics, lyrics.synchronized {
            LiveLyric(store: store, lyrics: lyrics, open: openLyrics)
              .padding(.horizontal, AppSpacing.section)
              .padding(.bottom, AppSpacing.compact)
          }
        }
        .animation(reduced ? nil : .smooth(duration: 0.34), value: appearance)
    }
  }
}

private struct LiveLyric: View {
  let store: PlayerStore
  let lyrics: MusicLyrics
  let open: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduced

  var body: some View {
    if let line = lyrics.activeLine(at: store.playbackPosition), !line.text.isEmpty {
      Button(action: open) {
        HStack(spacing: AppSpacing.compact) {
          Image(systemName: "quote.bubble").imageScale(.small)
          Text(line.text).font(.title3.weight(.semibold)).lineLimit(2)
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
  @Namespace private var tab
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    HStack(spacing: 0) {
      ForEach(PlayerPanel.allCases) { panel in
        let active = selection == panel
        Button {
          selection = panel
        } label: {
          HStack(spacing: AppSpacing.detail) {
            Image(systemName: panel.symbol)
              .font(panel == .cover ? .title3.weight(.semibold) : .subheadline.weight(.medium))
            if panel != .cover && !type.isAccessibilitySize {
              Text(panel.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
          }
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .foregroundStyle(active ? Color.primary : AppColor.supporting)
          .frame(maxWidth: .infinity, minHeight: AppSize.target)
          .background {
            if active {
              Capsule().fill(.primary.opacity(0.14))
                .matchedGeometryEffect(id: "choice", in: tab)
            }
          }.contentShape(.rect)
        }
        .accessibilityLabel(panel.title)
        .accessibilityValue(panel == .cover ? appearance.title : "")
        .accessibilityIdentifier("player-" + panel.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
        .disabled(panel == .lyrics && !hasLyrics && !active)
      }
    }
    .buttonStyle(.plain)
    .padding(AppSpacing.detail).frame(maxWidth: 332)
    .background(.primary.opacity(0.06), in: .capsule)
    .overlay { Capsule().strokeBorder(.primary.opacity(0.09)) }
    .animation(reduced ? nil : .snappy(duration: 0.24), value: selection)
    .selectionHaptic(trigger: selection)
    .accessibilityElement(children: .contain).accessibilityIdentifier("player-utilities")
  }
}
