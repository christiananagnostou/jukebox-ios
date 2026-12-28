import SwiftUI

struct PhotoFilmstrip: View {
  let session: PhotoSession
  let artwork: MediaArtwork
  @Binding var scrubbing: Bool
  @State private var position = ScrollPosition(idType: String.self)
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    let browser = session.browser
    let photos = browser.photos
    let selected = photos.index(of: session.current) ?? 0
    GeometryReader { box in
      let step: CGFloat = 24
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) {
          ForEach(photos.images) { item in
            let index = photos.index(of: item.id) ?? 0
            let active = index == selected
            let shift = CGFloat((index - selected).signum()) * (direction == .rightToLeft ? -10 : 10)
            Color.clear.frame(width: step, height: 48)
              .overlay {
                Button { session.current = item.id } label: {
                  MediaCover(item: item, artwork: artwork, aspect: active ? 1 : 0.69, radius: AppRadius.thumbnail)
                    .frame(width: active ? 38 : 22, height: active ? 38 : 32)
                    .frame(width: active ? 44 : step, height: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .offset(x: shift)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .accessibilityIdentifier("photo-thumb-" + item.id)
              }
          }
          if case .failed = browser.phase, browser.nextOffset != nil {
            Button("Load more photos", systemImage: "arrow.clockwise") {
              Task { await browser.more() }
            }.frame(width: AppSize.target, height: AppSize.target)
          }
        }
        .scrollTargetLayout()
        .padding(.horizontal, max(0, (box.size.width - step) / 2))
      }
      .scrollIndicators(.hidden)
      .scrollTargetBehavior(.viewAligned(limitBehavior: .never, anchor: .center))
      .scrollPosition($position, anchor: .center)
      .onChange(of: position.viewID(type: String.self)) { _, id in
        if scrubbing, let id { session.current = id }
      }
      .onChange(of: session.current, initial: true) {
        if !scrubbing { position.scrollTo(id: session.current, anchor: .center) }
      }
      .onScrollPhaseChange { _, phase in
        if phase == .idle, scrubbing {
          withAnimation(reduceMotion ? nil : AppMotion.feedback) {
            position.scrollTo(id: session.current, anchor: .center)
          }
        }
        scrubbing = phase == .interacting || phase == .decelerating
      }
      .animation(scrubbing || reduceMotion ? nil : AppMotion.feedback, value: session.current)
    }
    .frame(height: AppSize.sheetTarget)
    .onDisappear { scrubbing = false }
  }
}
