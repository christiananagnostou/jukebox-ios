import SwiftUI

enum PlayerAppearance: String, CaseIterable, Identifiable {
  case sleeve, immersive

  static let storageKey = "playerAppearance"
  var id: Self { self }
  var title: String {
    switch self {
    case .sleeve: "Sleeve"
    case .immersive: "Immersive"
    }
  }

  fileprivate var description: String {
    switch self {
    case .sleeve: "The full album cover in a frame."
    case .immersive: "Edge-to-edge art and synced lyrics when available."
    }
  }
}

struct PlayerAppearancePicker: View {
  @Binding var selection: PlayerAppearance

  var body: some View {
    Menu("Player appearance", systemImage: "rectangle.portrait") {
      Picker("Player appearance", selection: $selection) {
        ForEach(PlayerAppearance.allCases) { style in
          Text(style.title).tag(style)
            .accessibilityIdentifier("player-appearance-" + style.rawValue)
        }
      }.pickerStyle(.inline)
    }
    .accessibilityIdentifier("player-appearance-menu")
  }
}

struct PlayerAppearanceChoices: View {
  @Binding var selection: PlayerAppearance
  let artwork: Data?
  @Environment(\.dynamicTypeSize) private var type

  var body: some View {
    NavigationStack {
      ScrollView {
        let layout = type.isAccessibilitySize
          ? AnyLayout(VStackLayout(spacing: AppSpacing.block))
          : AnyLayout(HStackLayout(alignment: .top, spacing: AppSpacing.block))
        layout {
          ForEach(PlayerAppearance.allCases) { style in
            choice(style)
          }
        }
        .selectionHaptic(trigger: selection)
        .frame(maxWidth: 400).padding(AppSpacing.block).frame(maxWidth: .infinity)
      }
      .scrollBounceBehavior(.basedOnSize)
      .background(AppColor.canvas)
      .navigationTitle("Player appearance").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          MusicSheetClose(title: "Close player appearance", symbol: "xmark",
            identifier: "close-player-appearance")
        }
      }
    }
    .tint(AppColor.tint)
    .presentationDetents(type.isAccessibilitySize ? [.large] : [.medium, .large])
    .presentationDragIndicator(.visible)
  }

  private func choice(_ style: PlayerAppearance) -> some View {
    let selected = style == selection
    return Button { selection = style } label: {
      VStack(spacing: AppSpacing.compact) {
        miniature(style)
          .overlay {
            RoundedRectangle(cornerRadius: AppRadius.feature)
              .strokeBorder(selected ? AppColor.tint : AppColor.border, lineWidth: selected ? 2 : 1)
          }
          .frame(maxWidth: AppSize.musicShelfItem)
        HStack(spacing: AppSpacing.detail) {
          Image(systemName: selected ? "checkmark.circle.fill" : "circle").symbolSwap(selected)
          Text(style.title)
        }.font(AppType.section)
        Text(style.description).font(AppType.notice).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity).contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(style.title)
    .accessibilityHint(style.description)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("player-appearance-" + style.rawValue)
  }

  private func miniature(_ style: PlayerAppearance) -> some View {
    VStack(spacing: AppSpacing.compact) {
      Color.clear.aspectRatio(1, contentMode: .fit).overlay {
        if style == .sleeve {
          CoverArt(data: artwork, demo: true).padding(AppSpacing.group)
        } else {
          CoverArt(data: artwork, demo: true, cornerRadius: 0)
            .overlay {
              LinearGradient(colors: [.clear, AppColor.panel], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
              Image(systemName: "quote.bubble").padding(.leading, AppSpacing.group)
            }
        }
      }
      Capsule().fill(.tertiary).frame(height: 2).padding(.horizontal, AppSpacing.group)
      HStack(spacing: AppSpacing.block) {
        Image(systemName: "backward.end.fill")
        Image(systemName: "play.circle.fill").imageScale(.large)
        Image(systemName: "forward.end.fill")
      }.padding(.bottom, AppSpacing.group)
    }
    .font(.caption).dynamicTypeSize(.large)
    .background(AppColor.panel)
    .clipShape(.rect(cornerRadius: AppRadius.feature))
    .accessibilityHidden(true)
  }
}

#if DEBUG
  #Preview("Player appearance — Sleeve") {
    @Previewable @State var selection = PlayerAppearance.sleeve
    PlayerAppearanceChoices(selection: $selection, artwork: nil).preferredColorScheme(.dark)
  }
  #Preview("Player appearance — Immersive, large text and RTL") {
    @Previewable @State var selection = PlayerAppearance.immersive
    PlayerAppearanceChoices(selection: $selection, artwork: nil)
      .environment(\.dynamicTypeSize, .accessibility2)
      .environment(\.layoutDirection, .rightToLeft)
  }
#endif
