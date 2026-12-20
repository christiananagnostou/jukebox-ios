import SwiftUI

private extension View {
  func lyricsColumn() -> some View {
    pagePadding().frame(maxWidth: 690, alignment: .leading).frame(maxWidth: .infinity)
  }
}

struct PlayerLyricsSheet: View {
  let store: PlayerStore
  let presentation: PlayerPresentation?

  var body: some View {
    NavigationStack {
      Group {
        if let presentation, presentation.isCurrent(store) {
          let content = presentation.content
          Group {
            if let lyrics = content.lyrics {
              PlayerLyricLines(store: store, lyrics: lyrics, entry: presentation.entry)
            } else if let error = content.lyricsError {
              RetryNotice(message: error) { Task { await content.loadLyrics() } }
                .lyricsColumn()
            } else if content.lyricsLoading || content.lyricsAvailable || content.loading {
              loading
            } else {
              ContentUnavailableView("No lyrics for this song", systemImage: "quote.bubble")
            }
          }
          .id(presentation.revision)
          .task(id: content.lyricsAvailable) {
            if content.lyricsAvailable { await content.loadLyrics() }
          }
        } else if store.current == nil {
          ContentUnavailableView("Nothing queued", systemImage: "music.note")
        } else {
          loading
        }
      }
      .navigationTitle("Lyrics").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          MusicSheetClose(title: "Close lyrics", symbol: "xmark", identifier: "close-player-lyrics")
        }.sharedBackgroundVisibility(.hidden)
        if let entry = store.current {
          ToolbarItem(placement: .principal) {
            VStack(spacing: 1) {
              Text(entry.track.title).font(AppType.section)
              Text(entry.track.artist).font(AppType.secondary).foregroundStyle(.secondary)
            }.lineLimit(1).accessibilityElement(children: .combine)
          }
        }
      }
      .background {
        AppColor.canvas.ignoresSafeArea()
        if let presentation, presentation.isCurrent(store) {
          MusicArtworkBackdrop(
            store: store, item: presentation.entry.track, origin: presentation.origin
          )
          .ignoresSafeArea()
        }
      }
    }
    .presentationDragIndicator(.visible)
  }

  private var loading: some View {
    LoadingText(label: "Loading lyrics", lines: 8)
      .lyricsColumn().padding(.vertical, AppSpacing.block)
      .frame(maxHeight: .infinity, alignment: .top)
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
                guard store.current?.id == entry.id else { return }
                following = true
                store.seek(seconds, occurrence: entry.id)
                if line.id == active { center(active, in: proxy) }
              } label: {
                Text(line.text)
                  .font(.title2.weight(.bold))
                  .fixedSize(horizontal: false, vertical: true)
                  .foregroundStyle(active == line.id ? .primary : .secondary)
                  .frame(maxWidth: .infinity, minHeight: AppSize.target, alignment: .leading)
                  .contentShape(.rect)
              }
              .buttonStyle(.plain)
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
      .safeAreaInset(edge: .bottom) {
        LyricTransport(
          store: store, occurrence: entry.id, lyrics: lyrics,
          browsing: !following && lyrics.synchronized,
          resume: {
            following = true
            center(active, in: proxy)
          },
          highlight: { previous, next in
            active = next
            guard following && !voiceOver else { return }
            center(next, in: proxy, animate: previous != next)
          })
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

private struct LyricTransport: View {
  let store: PlayerStore
  let occurrence: UUID
  let lyrics: MusicLyrics
  let browsing: Bool
  let resume: () -> Void
  let highlight: (Int?, Int?) -> Void

  var body: some View {
    let seconds = store.playbackPosition
    HStack(spacing: AppSpacing.compact) {
      Button {
        guard store.current?.id == occurrence else { return }
        store.toggle()
      } label: {
        Image(systemName: store.playbackRequested ? "pause.fill" : "play.fill")
          .symbolSwap(store.playbackRequested)
          .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
      }.buttonStyle(.plain)
        .accessibilityLabel(store.playbackRequested ? "Pause" : "Play")
        .accessibilityIdentifier("lyrics-toggle")
      Text(musicClockText(seconds)).font(.subheadline.weight(.medium).monospacedDigit())
        .accessibilityIdentifier("lyrics-clock")
      if browsing {
        Button("Follow", systemImage: "waveform", action: resume)
          .font(.subheadline.weight(.semibold)).padding(.horizontal, 6).frame(minHeight: AppSize.target)
          .accessibilityLabel("Follow current line").accessibilityIdentifier("lyrics-follow")
      }
    }.padding(.leading, AppSpacing.detail).padding(.trailing, 18)
      .glassEffect().padding(.bottom, AppSpacing.compact)
      .onChange(of: lyrics.activeLine(at: seconds)?.id, initial: true, highlight)
  }
}
