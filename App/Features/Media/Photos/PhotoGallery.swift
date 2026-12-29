import SwiftUI

struct PhotoGallery: View {
  let session: PhotoSession
  let artwork: MediaArtwork
  let source: PhotoAnchor?
  let close: () -> Void

  private enum Phase { case opening, browsing, closing }
  private struct Request: Equatable {
    let slot: MediaArtwork.Slot?
    let attempt: Int
  }

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var phase = Phase.opening
  @State private var expanded = false
  @State private var chrome = true
  @State private var details: Bool
  @State private var drag: CGSize = .zero
  @State private var full: (slot: MediaArtwork.Slot, photo: UIImage)?
  @State private var failure: MediaArtwork.Slot?
  @State private var attempt = 0
  @State private var page: String?
  @State private var paging = false
  @State private var scrubbing = false

  init(
    session: PhotoSession, artwork: MediaArtwork, source: PhotoAnchor?,
    details: Bool = false, close: @escaping () -> Void
  ) {
    self.session = session
    self.artwork = artwork
    self.source = source
    self.close = close
    _details = State(initialValue: details)
    _page = State(initialValue: session.current)
  }

  private var browser: MediaBrowser { session.browser }
  private var selected: LibraryMedia? { browser.photos.image(session.current) }
  private var still: MediaArtwork.Slot? {
    guard !paging, !scrubbing, phase == .browsing, let selected else { return nil }
    return artwork.slot(for: selected)
  }
  private var pull: CGFloat { details ? 0 : max(0, drag.height) }
  private var information: CGFloat {
    min(1, max(0, (details ? 1 : 0) - drag.height / 210))
  }
  private var motion: Animation {
    reduceMotion ? AppMotion.reduced : AppMotion.photo
  }

  var body: some View {
    ZStack {
      Color.black.opacity(expanded ? max(0, 1 - pull / 300) : 0).ignoresSafeArea()
      GeometryReader { box in
        let size = box.size
        let height = size.height * (1 - 0.54 * information)
        let scale = reduceMotion ? 1 : 1 - min(pull / 1_200, 0.2)
        let offset = !reduceMotion && pull > 0 ? drag : .zero
        pager.frame(width: size.width, height: height)
          .scaleEffect(reduceMotion ? 1 : 1 + information * 0.06)
          .clipped()
          .scaleEffect(scale)
          .offset(offset)
          .opacity(phase == .browsing ? 1 : 0)
          .allowsHitTesting(phase == .browsing)
        if phase != .browsing, let selected,
          let image = full?.slot == artwork.slot(for: selected) ? full?.photo : artwork.thumbnail(for: selected)
        {
          let origin = source.map { box[$0.bounds] }
          let fit = min(size.width / image.size.width, height / image.size.height) * scale
          let target = CGRect(
            x: (size.width - image.size.width * fit) / 2 + offset.width,
            y: (height - image.size.height * fit) / 2 + offset.height,
            width: image.size.width * fit, height: image.size.height * fit)
          let matched = !reduceMotion && (origin?.intersects(CGRect(origin: .zero, size: size)) == true)
          let rect = matched && !expanded ? origin ?? target : target
          Image(uiImage: image).resizable().scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(.rect(cornerRadius: expanded ? 0 : source?.radius ?? 0))
            .position(x: rect.midX, y: rect.midY)
            .opacity(matched || expanded ? 1 : 0)
            .accessibilityHidden(true)
        }
        if information > 0, let selected {
          PhotoDetails(item: selected, space: session.space, hide: { showDetails(false) })
            .frame(height: size.height * 0.54)
            .offset(y: reduceMotion ? size.height * 0.46 : height)
            .opacity(information)
            .transition(.opacity)
        }
      }.ignoresSafeArea()
    }
    .contentShape(.rect)
    .overlay {
      if chrome, let selected {
        controls(selected)
          .opacity(expanded ? max(0, 1 - pull / 72) : 0)
          .allowsHitTesting(phase == .browsing && pull == 0)
          .transition(.opacity)
      }
    }
    .environment(\.colorScheme, .dark)
    .statusBarHidden(!chrome || pull > 0)
    .accessibilityAction(.escape) { details ? showDetails(false) : dismiss() }
    .onAppear {
      withAnimation(motion) { expanded = true } completion: {
        if phase == .opening { phase = .browsing }
      }
    }
    .onChange(of: phase) {
      guard phase == .closing else { return }
      withAnimation(motion) { expanded = false } completion: { close() }
    }
    .onChange(of: selected == nil) { if selected == nil { close() } }
    .task(id: Request(slot: still, attempt: attempt)) {
      guard let item = selected, let slot = still, full?.slot != slot else { return }
      failure = nil
      full = nil
      do {
        let photo = try await artwork.image(for: item, fullSize: true)
        if !Task.isCancelled, still == slot { full = (slot, photo) }
      } catch {
        if !Task.isCancelled, still == slot { failure = slot }
      }
    }
    .task(id: browser.pendingPhotoPage(near: session.current)) {
      if browser.pendingPhotoPage(near: session.current) != nil, browser.phase == .ready {
        await browser.more()
      }
    }
  }

  private var pager: some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: 0) {
        ForEach(browser.photos.images) { item in
          PhotoPage(
            item: item, artwork: artwork, full: full?.slot == artwork.slot(for: item) ? full?.photo : nil,
            failed: failure == artwork.slot(for: item), retry: { attempt += 1 },
            toggle: {
              if details { showDetails(false) }
              else { withAnimation(AppMotion.feedback) { chrome.toggle() } }
            },
            pull: handlePull
          ).containerRelativeFrame([.horizontal, .vertical])
        }
      }.scrollTargetLayout()
    }
    .scrollIndicators(.hidden)
    .scrollTargetBehavior(.paging)
    .scrollPosition(id: $page, anchor: .center)
    .onChange(of: page) {
      if let page, !scrubbing { session.current = page }
    }
    .onChange(of: session.current) {
      if page != session.current { page = session.current }
    }
    .onScrollPhaseChange { _, phase in paging = phase != .idle }
  }

  private func controls(_ item: LibraryMedia) -> some View {
    VStack(spacing: AppSpacing.compact) {
      Text(item.title).lineLimit(1).font(AppType.section)
        .pageControlLabel()
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, AppSize.sheetTarget + AppSpacing.group).frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
          Button(action: dismiss) {
            PageActionLabel(title: "Close photo", symbol: AppSymbol.back)
          }
          .controlGlass(in: .circle, interactive: true)
          .accessibilityIdentifier("photo-close")
        }
        .padding(.horizontal, AppSpacing.block)
      Spacer()
      if !details {
        VStack(spacing: AppSpacing.compact) {
          if browser.photos.images.count > 1 || browser.nextOffset != nil {
            PhotoFilmstrip(session: session, artwork: artwork, scrubbing: $scrubbing)
          }
          GlassEffectContainer(spacing: AppSpacing.detail) { actions(item) }
        }
        .padding(.bottom, AppSpacing.inset)
        .opacity(max(0, 1 - information * 4))
        .transition(.opacity)
      }
    }
    .padding(.top, AppSpacing.detail)
    .font(AppSymbol.toolbar)
    .labelStyle(.iconOnly)
    .buttonStyle(.plain)
    .foregroundStyle(AppColor.onArtwork)
  }

  private func actions(_ item: LibraryMedia) -> some View {
    HStack(spacing: AppSpacing.compact) {
      Group {
        if let full, full.slot == artwork.slot(for: item) {
          ShareLink(
            item: Image(uiImage: full.photo),
            preview: SharePreview(item.title, image: Image(uiImage: full.photo))
          ) { Label("Share photo", systemImage: AppSymbol.share) }
        } else {
          Button("Share photo", systemImage: AppSymbol.share) {}.disabled(true)
        }
      }
      .frame(width: AppSize.sheetTarget, height: AppSize.sheetTarget)
      .controlGlass(in: .circle, interactive: true)
      HStack(spacing: AppSpacing.compact) {
        MediaFavoriteButton(item: item, space: session.space)
        Button { showDetails(true) } label: {
          Label("Photo information", systemImage: AppSymbol.information)
            .frame(width: AppSize.target, height: AppSize.target).contentShape(.rect)
        }.accessibilityIdentifier("photo-info")
      }.padding(.horizontal, AppSpacing.inset).frame(height: AppSize.sheetTarget)
        .controlGlass(in: .capsule)
    }
  }

  private func showDetails(_ value: Bool) {
    withAnimation(motion) {
      drag = .zero
      chrome = true
      details = value
    }
  }

  private func dismiss() {
    guard phase == .browsing else { return }
    phase = .closing
  }

  private func handlePull(_ offset: CGSize, _ velocity: CGFloat?) {
    guard phase == .browsing else { return }
    guard let velocity else { drag = offset; return }
    switch PhotoPull.resolve(distance: offset.height, velocity: velocity, showingDetails: details) {
    case .dismiss: dismiss()
    case .showDetails: showDetails(true)
    case .hideDetails: showDetails(false)
    case .stay: withAnimation(motion) { drag = .zero }
    }
  }
}
