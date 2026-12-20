import SwiftUI

struct MusicConfirmation: View {
  let store: PlayerStore
  @Environment(\.playlistPicker) private var picker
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
        HStack(spacing: AppSpacing.compact) {
          Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
          Text(notice.title).font(AppType.control)
            .fixedSize(horizontal: false, vertical: true).textSwap(notice.title)
          if case .queue(let addition) = notice, addition.canUndo {
            Button {
              guard self.notice == notice else { return }
              store.undoAddition(addition)
            } label: {
              Text("Undo").font(.subheadline.bold())
                .frame(minWidth: AppSize.target, minHeight: AppSize.target).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityIdentifier("queue-undo")
          }
        }
        .frame(minHeight: AppSize.target).padding(.horizontal, 18).padding(.vertical, 3)
        .foregroundStyle(AppColor.canvas).background(AppColor.tint, in: .rect(cornerRadius: 25))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { self.notice = nil }
        .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 8)))
      }
    }
    .pagePadding().padding(.bottom, AppSpacing.compact)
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
}
