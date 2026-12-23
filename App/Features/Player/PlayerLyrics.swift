import SwiftUI

private extension View {
  func lyricsColumn() -> some View {
    padding(.horizontal, AppSpacing.section).frame(maxWidth: 690, alignment: .leading).frame(maxWidth: .infinity)
  }
}

struct PlayerLyricsPanel: View {
  let store: PlayerStore
  let presentation: PlayerPresentation?

  var body: some View {
    if let presentation, presentation.isCurrent(store) {
      let content = presentation.content
      Group {
        if let lyrics = content.lyrics {
          PlayerLyricLines(store: store, lyrics: lyrics, entry: presentation.entry)
        } else if let error = content.lyricsError {
          RetryNotice(message: error) { Task { await content.loadLyrics() } }.lyricsColumn()
        } else if content.lyricsAvailable || content.lyricsLoading || content.loading {
          loading
        } else {
          ContentUnavailableView("No lyrics for this song", systemImage: "quote.bubble")
        }
      }.id(presentation.revision)
    } else {
      loading
    }
  }

  private var loading: some View {
    LoadingText(label: "Loading lyrics", lines: 4)
      .lyricsColumn().padding(.vertical, AppSpacing.block)
      .frame(maxHeight: .infinity, alignment: .top).clipped()
  }
}

struct PlayerLyricLines: View {
  let store: PlayerStore
  let lyrics: MusicLyrics
  let entry: QueueEntry
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @State private var following = true
  @State private var active: Int?

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: AppSpacing.block) {
          ForEach(lyrics.lines) { line in
            if lyrics.synchronized, let seconds = line.seconds {
              Button {
                guard store.outputEntry?.id == entry.id, !store.macSelected, !store.outputBusy else { return }
                following = true
                store.seek(seconds, occurrence: entry.id)
                if line.id == active { center(active, in: proxy) }
              } label: {
                Text(line.text)
                  .font(.title.weight(.bold))
                  .fixedSize(horizontal: false, vertical: true)
                  .foregroundStyle(active == line.id ? .primary : .secondary)
                  .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
                  .contentShape(.rect)
              }
              .buttonStyle(.plain)
              .disabled(store.outputBusy)
              .accessibilityLabel("Seek to " + line.text)
              .accessibilityValue(musicClockText(seconds))
              .accessibilityAddTraits(active == line.id ? [.isSelected] : [])
            } else {
              Text(line.text).font(.title3).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }.lyricsColumn().padding(.vertical, AppSpacing.section)
          .accessibilityIdentifier("player-lyric-lines")
      }
      .scrollEdgeEffectStyle(.soft, for: .vertical)
      .onScrollPhaseChange { _, phase in
        if phase == .interacting { following = false }
      }
      .background {
        LyricPosition(store: store, lyrics: lyrics) { previous, next in
          active = next
          guard following && !voiceOver else { return }
          center(next, in: proxy, animate: previous != next)
        }
      }
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if !following && lyrics.synchronized {
          Button("Follow", systemImage: "waveform") {
            following = true
            center(active, in: proxy)
          }
          .font(.subheadline.weight(.semibold))
          .padding(.horizontal, AppSpacing.block).frame(minHeight: AppSize.target)
          .background(.regularMaterial, in: .capsule)
          .accessibilityLabel("Follow current line").accessibilityIdentifier("lyrics-follow")
        }
      }
    }
  }

  private func center(_ id: Int?, in proxy: ScrollViewProxy, animate: Bool = true) {
    guard let id else { return }
    withAnimation(reduceMotion || !animate ? nil : .easeInOut(duration: 0.3)) {
      proxy.scrollTo(id, anchor: UnitPoint(x: 0.5, y: 0.34))
    }
  }
}

private struct LyricPosition: View {
  let store: PlayerStore
  let lyrics: MusicLyrics
  let highlight: (Int?, Int?) -> Void

  var body: some View {
    Color.clear.onChange(of: lyrics.activeLine(at: store.playbackPosition)?.id, initial: true, highlight)
  }
}
