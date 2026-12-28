import SwiftUI

struct MusicConfirmation: View {
  let store: PlayerStore
  @Environment(\.playlistPicker) private var picker
  @Environment(\.pageFooterTop) private var footerTop
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.scenePhase) private var scene
  @State private var notice: Notice?

  private enum Notice: Equatable {
    case playlist(UUID)
    case queue(PlayerStore.QueueAddition)

    var title: String {
      switch self {
      case .playlist: "Added to playlist"
      case .queue(let addition): addition.next ? "Queued next" : "Added to queue"
      }
    }
  }

  var body: some View {
    ZStack {
      if let notice {
        GeometryReader { area in
          let inset = footerTop.map { max(0, area.frame(in: .global).maxY - $0) } ?? 0
          banner(notice)
            .pagePadding().padding(.bottom, inset + AppSpacing.compact)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 8)))
      }
    }
    .animation(reduced ? nil : AppMotion.reveal, value: notice != nil)
    .onChange(of: store.lastAddition) { _, addition in
      if let addition { notice = .queue(addition) } else if case .queue = notice { notice = nil }
    }
    .onChange(of: picker?.saved) { _, id in
      if let id { notice = .playlist(id) }
    }
    .onChange(of: scene) { if scene != .active { notice = nil } }
    .task(id: notice) {
      guard let notice else { return }
      if voiceOver { AccessibilityNotification.Announcement(notice.title).post() }
      let seconds = voiceOver ? 10 : 4
      do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      if self.notice == notice { self.notice = nil }
    }
  }

  private func banner(_ notice: Notice) -> some View {
    HStack(spacing: AppSpacing.compact) {
      Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
      Text(notice.title).font(AppType.primary)
        .fixedSize(horizontal: false, vertical: true).textSwap(notice.title)
      if case .queue(let addition) = notice, addition.canUndo {
        Button {
          guard self.notice == notice else { return }
          store.undoAddition(addition)
        } label: {
          Text("Undo").font(AppType.control)
            .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityIdentifier("queue-undo")
      }
    }
    .frame(minHeight: AppSize.target).padding(.horizontal, AppSpacing.block).padding(.vertical, AppSpacing.detail)
    .foregroundStyle(AppColor.onTint).background(AppColor.tint, in: .rect(cornerRadius: AppRadius.menu))
    .appShadow(.subtle)
    .accessibilityElement(children: .contain)
    .accessibilityAction(.escape) { self.notice = nil }
  }
}
